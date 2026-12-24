import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'comic_book.dart';

typedef RangeResult = ({Uint8List bytes, int total});

/// Busca os bytes de [start] a [end], inclusive.
typedef RangeFetcher = Future<RangeResult> Function(int start, int end);

/// O arquivo ou o servidor não permite abrir página por página.
class RemoteCbzUnsupported implements Exception {
  const RemoteCbzUnsupported(this.reason);
  final String reason;

  @override
  String toString() => 'Leitura página por página indisponível: $reason';
}

class RemotePage {
  const RemotePage({
    required this.name,
    required this.method,
    required this.compressedSize,
    required this.offset,
    required this.end,
  });

  final String name;
  final int method;
  final int compressedSize;

  /// Início do cabeçalho local e fim (exclusivo) desta entrada no arquivo.
  final int offset;
  final int end;

  int get length => end - offset;
}

/// CBZ lido pela internet: baixa o índice e depois só as páginas pedidas.
///
/// Páginas seguidas são agrupadas em um mesmo pedido, porque cada pedido tem um
/// custo fixo (login, Drive) e acorda o rádio do celular.
class RemoteCbzBook implements ComicBook {
  RemoteCbzBook._(this._pages, this._total, this._fetch, this._onClose);

  static const _headSize = 512 * 1024;
  static const _tailSize = 64 * 1024;
  static const _batchBytes = 2560 * 1024;
  static const _pagesAhead = 3;
  static const _maxConcurrent = 3;
  static const _cacheBytes = 48 * 1024 * 1024;

  final List<RemotePage> _pages;
  final int _total;
  final RangeFetcher _fetch;
  final void Function()? _onClose;

  final LinkedHashMap<int, Uint8List> _cache = LinkedHashMap();
  int _cachedBytes = 0;
  final Map<int, Completer<Uint8List>> _pending = {};
  final Set<int> _requested = {};
  final List<List<int>> _urgent = [];
  final List<List<int>> _ahead = [];
  int _active = 0;
  bool _closed = false;

  /// Lê o começo e o fim do arquivo e monta o índice de páginas.
  ///
  /// [isPage] filtra as imagens e [compare] define a ordem de leitura.
  static Future<RemoteCbzBook> open({
    required RangeFetcher fetch,
    required bool Function(String name) isPage,
    required int Function(String a, String b) compare,
    int? expectedBytes,
    void Function()? onClose,
  }) async {
    // Com o tamanho conhecido, começo e fim vêm em paralelo.
    Future<RangeResult?>? guess;
    if (expectedBytes != null && expectedBytes > _headSize) {
      guess = fetch(math.max(0, expectedBytes - _tailSize), expectedBytes - 1)
          .then<RangeResult?>((r) => r, onError: (_) => null);
    }
    final head = await fetch(0, _headSize - 1);
    final total = head.total;
    if (head.bytes.length < 4 || _u32(head.bytes, 0) != 0x04034b50) {
      throw const RemoteCbzUnsupported('não é um arquivo ZIP');
    }

    Uint8List tail;
    int tailStart;
    if (head.bytes.length >= total) {
      tail = head.bytes;
      tailStart = 0;
    } else {
      tailStart = math.max(0, total - _tailSize);
      final guessed = expectedBytes == total ? await guess : null;
      tail = (guessed ?? await fetch(tailStart, total - 1)).bytes;
    }

    final (:cdOffset, :cdSize) = _findDirectory(tail, tailStart, total);
    final Uint8List directory;
    if (cdOffset >= tailStart) {
      directory = Uint8List.sublistView(
          tail, cdOffset - tailStart, cdOffset - tailStart + cdSize);
    } else {
      directory = (await fetch(cdOffset, cdOffset + cdSize - 1)).bytes;
    }

    final pages = _parseDirectory(directory, cdOffset)
        .where((p) => isPage(p.name))
        .toList()
      ..sort((a, b) => compare(a.name, b.name));

    final book = RemoteCbzBook._(pages, total, fetch, onClose);
    // Aproveita as páginas que já vieram com o começo do arquivo.
    for (var i = 0; i < pages.length; i++) {
      if (pages[i].end > head.bytes.length) continue;
      try {
        book._store(i, _extract(pages[i], head.bytes, 0));
      } catch (_) {
        // Página danificada: o erro aparece só quando ela for aberta.
      }
    }
    return book;
  }

  @override
  int get pageCount => _pages.length;

  @override
  bool get isRemote => true;

  @override
  Uint8List? getCachedPage(int index) {
    final cached = _cache.remove(index);
    if (cached != null) _cache[index] = cached;
    return cached;
  }

  @override
  Future<Uint8List> getPage(int index) {
    final cached = getCachedPage(index);
    if (cached != null) {
      prewarmAround(index);
      return Future.value(cached);
    }
    if (_closed) {
      return Future.error(StateError('O capítulo já foi fechado.'));
    }
    final pending = _pending[index];
    if (pending != null) {
      // Já estava na fila de adiantamento: passa na frente.
      final job = _ahead.where((j) => j.contains(index)).firstOrNull;
      if (job != null) {
        _ahead.remove(job);
        _urgent.add(job);
      }
      return pending.future;
    }

    final completer = Completer<Uint8List>();
    completer.future.ignore();
    _pending[index] = completer;
    // Pedidos do mesmo instante (página dupla, grade) saem juntos.
    if (_requested.isEmpty) scheduleMicrotask(_flushRequested);
    _requested.add(index);
    return completer.future;
  }

  void _flushRequested() {
    final wanted = _requested.toList()..sort();
    _requested.clear();
    if (_closed || wanted.isEmpty) return;
    final jobs = _group(wanted);
    // O mais recente é atendido primeiro; dentro do lote, em ordem.
    _urgent.addAll(jobs.reversed);
    prewarmAround(wanted.last);
    _pump();
  }

  @override
  void prewarmAround(int currentIndex) {
    if (_closed) return;
    bool missing(int i) =>
        i >= 0 &&
        i < _pages.length &&
        !_cache.containsKey(i) &&
        !_pending.containsKey(i);

    final jobs = <List<int>>[];
    for (var i = currentIndex + 1; i <= currentIndex + _pagesAhead; i++) {
      if (!missing(i)) continue;
      // Falta uma página próxima: busca o lote inteiro a partir dela.
      final batch = [i];
      while (missing(batch.last + 1) && _fits(batch, batch.last + 1)) {
        batch.add(batch.last + 1);
      }
      jobs.add(batch);
      break;
    }
    if (missing(currentIndex - 1)) jobs.add([currentIndex - 1]);

    for (final job in jobs) {
      for (final i in job) {
        final completer = Completer<Uint8List>();
        completer.future.ignore();
        _pending[i] = completer;
      }
      _ahead.add(job);
    }
    _pump();
  }

  bool _fits(List<int> batch, int next) {
    final last = _pages[batch.last];
    final page = _pages[next];
    return page.offset >= last.end &&
        page.offset - last.end <= 64 * 1024 &&
        page.end - _pages[batch.first].offset <= _batchBytes;
  }

  List<List<int>> _group(List<int> sorted) {
    final groups = <List<int>>[];
    for (final i in sorted) {
      if (groups.isNotEmpty &&
          groups.last.last == i - 1 &&
          _fits(groups.last, i)) {
        groups.last.add(i);
      } else {
        groups.add([i]);
      }
    }
    return groups;
  }

  void _pump() {
    while (!_closed && _active < _maxConcurrent) {
      final List<int> job;
      if (_urgent.isNotEmpty) {
        job = _urgent.removeLast();
      } else if (_ahead.isNotEmpty) {
        job = _ahead.removeAt(0);
      } else {
        return;
      }
      _active++;
      unawaited(_run(job).whenComplete(() {
        _active--;
        _pump();
      }));
    }
  }

  Future<void> _run(List<int> job) async {
    final start = _pages[job.first].offset;
    try {
      final result = await _fetch(start, _pages[job.last].end - 1);
      if (_closed) throw StateError('O capítulo já foi fechado.');
      if (result.total != _total) {
        throw Exception('O arquivo mudou no Drive. Abra o capítulo de novo.');
      }
      for (final i in job) {
        try {
          final bytes = _extract(_pages[i], result.bytes, start);
          _store(i, bytes);
          _pending.remove(i)?.complete(bytes);
        } catch (e, s) {
          // Uma página danificada não derruba as outras do lote.
          _pending.remove(i)?.completeError(e, s);
        }
      }
    } catch (e, s) {
      for (final i in job) {
        _pending.remove(i)?.completeError(e, s);
      }
    }
  }

  void _store(int index, Uint8List bytes) {
    final old = _cache.remove(index);
    if (old != null) _cachedBytes -= old.length;
    _cache[index] = bytes;
    _cachedBytes += bytes.length;
    // Mantém ao menos algumas páginas, mesmo que sejam muito grandes.
    while (_cachedBytes > _cacheBytes && _cache.length > _pagesAhead + 2) {
      _cachedBytes -= _cache.remove(_cache.keys.first)!.length;
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _onClose?.call();
    _cache.clear();
    _urgent.clear();
    _ahead.clear();
    for (final c in _pending.values.toList()) {
      if (!c.isCompleted) {
        c.completeError(StateError('O capítulo já foi fechado.'));
      }
    }
    _pending.clear();
  }

  static int _u16(Uint8List b, int at) => b[at] | (b[at + 1] << 8);
  static int _u32(Uint8List b, int at) =>
      _u16(b, at) + _u16(b, at + 2) * 0x10000;

  static ({int cdOffset, int cdSize}) _findDirectory(
    Uint8List tail,
    int tailStart,
    int total,
  ) {
    for (var i = tail.length - 22; i >= 0; i--) {
      if (_u32(tail, i) != 0x06054b50) continue;
      final cdSize = _u32(tail, i + 12);
      final cdOffset = _u32(tail, i + 16);
      if (cdOffset == 0xffffffff || _u16(tail, i + 10) == 0xffff) {
        throw const RemoteCbzUnsupported('ZIP64');
      }
      if (cdSize < 46 || cdOffset + cdSize > tailStart + i) continue;
      return (cdOffset: cdOffset, cdSize: cdSize);
    }
    throw const RemoteCbzUnsupported('índice não encontrado');
  }

  static List<RemotePage> _parseDirectory(Uint8List cd, int cdOffset) {
    final raw = <({String name, int method, int size, int offset})>[];
    var at = 0;
    while (at + 46 <= cd.length && _u32(cd, at) == 0x02014b50) {
      final nameLength = _u16(cd, at + 28);
      final next = at + 46 + nameLength + _u16(cd, at + 30) + _u16(cd, at + 32);
      if (next > cd.length) break;
      final flags = _u16(cd, at + 8);
      final method = _u16(cd, at + 10);
      final name = utf8.decode(
        Uint8List.sublistView(cd, at + 46, at + 46 + nameLength),
        allowMalformed: true,
      );
      if (flags & 1 != 0) throw const RemoteCbzUnsupported('ZIP com senha');
      if (method != 0 && method != 8) {
        throw RemoteCbzUnsupported('compressão $method');
      }
      raw.add((
        name: name,
        method: method,
        size: _u32(cd, at + 20),
        offset: _u32(cd, at + 42),
      ));
      at = next;
    }
    // O fim de cada entrada é o começo da próxima no arquivo. O cabeçalho local
    // pode ter tamanho diferente do que o índice informa.
    final offsets = raw.map((e) => e.offset).toSet().toList()..sort();
    return [
      for (final e in raw)
        if (e.size > 0)
          RemotePage(
            name: e.name,
            method: e.method,
            compressedSize: e.size,
            offset: e.offset,
            end: switch (offsets.indexOf(e.offset) + 1) {
              final i when i < offsets.length => offsets[i],
              _ => cdOffset,
            },
          ),
    ];
  }

  static Uint8List _extract(RemotePage page, Uint8List bytes, int base) {
    final at = page.offset - base;
    if (at + 30 > bytes.length || _u32(bytes, at) != 0x04034b50) {
      throw FormatException('Página danificada: ${page.name}');
    }
    final start = at + 30 + _u16(bytes, at + 26) + _u16(bytes, at + 28);
    final end = start + page.compressedSize;
    if (end > bytes.length) {
      throw FormatException('Página incompleta: ${page.name}');
    }
    return page.method == 0
        ? bytes.sublist(start, end)
        : ZLibDecoder().decodeBytes(
            Uint8List.sublistView(bytes, start, end),
            raw: true,
          );
  }
}
