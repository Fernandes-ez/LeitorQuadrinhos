import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../home/presentation/inicio_page.dart' show secondaryButtonStyle;
import '../../reader/data/comic_reader_service.dart';
import '../../reader/presentation/edge_pull_layer.dart' show editionLabel;
import '../../reader/presentation/reader_page.dart';
import '../data/library_service.dart' show Json;

typedef _Edition = ({Json cap, int bytes});

class _Group {
  _Group(this.saga);

  final Json? saga;
  final List<_Edition> editions = [];

  String get key =>
      saga?['id'] as String? ?? editions.first.cap['id'] as String;
  int get bytes => editions.fold(0, (sum, e) => sum + e.bytes);
}

/// Edições guardadas neste aparelho, agrupadas por saga.
class DownloadsView extends StatefulWidget {
  const DownloadsView({super.key, this.offline = false, this.onExplore});

  /// Sem internet: usa só o que está no aparelho.
  final bool offline;
  final VoidCallback? onExplore;

  @override
  State<DownloadsView> createState() => DownloadsViewState();
}

class DownloadsViewState extends State<DownloadsView> {
  final _service = ComicReaderService();
  List<_Edition>? _editions;
  Set<String>? _lidas;
  bool _failed = false;
  final _abertos = <String>{};

  /// Apagadas da tela, à espera do fim do "Desfazer".
  /// Vale para todas as telas, pois a pessoa pode sair e voltar antes do fim.
  static final _apagando = ValueNotifier<Set<String>>(const {});

  @override
  void initState() {
    super.initState();
    _apagando.addListener(refresh);
    refresh();
  }

  @override
  void dispose() {
    _apagando.removeListener(refresh);
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      await _load();
    } catch (_) {
      if (mounted) setState(() => _failed = _editions == null);
    }
  }

  Future<void> _load() async {
    final entries = await _service.listOfflineComics();
    final infos = <String, Json>{};
    for (final e in entries) {
      final info = await _service.offlineInfo(e.capituloId);
      // Baixado por uma versão antiga, sem dados guardados: ainda dá para ler.
      infos[e.capituloId] =
          info ??
          {'id': e.capituloId, 'titulo': 'Edição baixada', 'drive_file_id': ''};
    }
    if (!mounted) return;
    void show() {
      _failed = false;
      _editions = [
        for (final e in entries)
          (cap: infos[e.capituloId]!, bytes: e.sizeBytes),
      ];
    }

    setState(show);
    if (widget.offline || entries.isEmpty) return;

    try {
      final client = Supabase.instance.client;
      final ids = infos.keys.toList();
      final caps = await client
          .from('capitulos')
          .select('*, sagas(*)')
          .inFilter('id', ids)
          .retry(enabled: false)
          .timeout(const Duration(seconds: 8));
      for (final c in caps) {
        infos[c['id'] as String] = c;
        await _service.rememberOffline(c);
      }
      final lidas = await client
          .from('historico_leitura')
          .select('capitulo_id')
          .eq('usuario_id', client.auth.currentUser?.id ?? '')
          .eq('concluido', true)
          .inFilter('capitulo_id', ids)
          .timeout(const Duration(seconds: 8));
      if (!mounted) return;
      setState(() {
        show();
        _lidas = lidas.map((r) => r['capitulo_id'] as String).toSet();
      });
    } catch (_) {
      // Sem internet: segue com os dados guardados no aparelho.
    }
  }

  List<_Group> _groups() {
    final groups = <String, _Group>{};
    for (final e in _editions!) {
      final id = e.cap['id'] as String;
      if (_apagando.value.contains(id)) continue;
      final saga = e.cap['sagas'];
      final sagaId = e.cap['saga_id'] as String?;
      groups
          .putIfAbsent(
            saga is Map && sagaId != null ? sagaId : id,
            () => _Group(
              saga is Map && sagaId != null
                  ? {...Json.from(saga), 'id': sagaId}
                  : null,
            ),
          )
          .editions
          .add(e);
    }
    num numero(_Edition e) => (e.cap['numero'] as num?) ?? 0;
    for (final g in groups.values) {
      g.editions.sort((a, b) => numero(a).compareTo(numero(b)));
    }
    return groups.values.toList();
  }

  String _size(int bytes) {
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) {
      return '${(mb / 1024).toStringAsFixed(1).replaceAll('.', ',')} GB';
    }
    return mb >= 1 ? '${mb.round()} MB' : 'menos de 1 MB';
  }

  Future<void> _read(Json cap) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => ReaderPage(capitulo: cap)));
    await refresh();
  }

  void _toggle(_Group g) => setState(() {
    if (!_abertos.remove(g.key)) _abertos.add(g.key);
  });

  void _readGroup(_Group g) {
    if (g.editions.length == 1) {
      _read(g.editions.single.cap);
      return;
    }
    final lidas = _lidas;
    if (lidas == null) {
      // Sem rede não dá para saber a próxima: a pessoa escolhe.
      setState(() => _abertos.add(g.key));
      return;
    }
    final proxima = g.editions
        .where((e) => !lidas.contains(e.cap['id']))
        .firstOrNull;
    _read((proxima ?? g.editions.first).cap);
  }

  void _delete(List<_Edition> editions) {
    final ids = editions.map((e) => e.cap['id'] as String).toList();
    setState(() => _apagando.value = {..._apagando.value, ...ids});
    final messenger = ScaffoldMessenger.of(context)..clearSnackBars();
    final bar = messenger.showSnackBar(
      SnackBar(
        content: Text(
          ids.length == 1
              ? 'Edição apagada deste aparelho.'
              : '${ids.length} edições apagadas deste aparelho.',
        ),
        persist: false,
        action: SnackBarAction(label: 'Desfazer', onPressed: () {}),
      ),
    );
    unawaited(
      bar.closed.then((reason) async {
        if (reason != SnackBarClosedReason.action) {
          for (final id in ids) {
            await _service.deleteOfflineComic(id);
          }
        }
        _apagando.value = _apagando.value.difference(ids.toSet());
      }),
    );
  }

  Future<void> _clearAll() async {
    final ok = await confirmAction(
      context,
      title: 'Apagar todos os downloads?',
      message:
          'As edições saem deste aparelho. Seu progresso de leitura '
          'continua salvo.',
      confirmLabel: 'Apagar tudo',
    );
    if (!ok) return;
    await _service.clearAllOfflineComics();
    await refresh();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return MessageState.error(onRetry: refresh);
    if (_editions == null) {
      return const Padding(
        padding: EdgeInsets.all(48),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final groups = _groups();
    if (groups.isEmpty) {
      return MessageState(
        icon: Icons.download_rounded,
        title: 'Nada baixado neste aparelho',
        message: kIsWeb
            ? 'Baixar para ler sem internet funciona no aplicativo para '
                  'Android.'
            : widget.offline
            ? 'Quando a internet voltar, baixe algumas edições para ler '
                  'em qualquer lugar.'
            : 'Baixe uma edição para ler sem internet, no ônibus ou no '
                  'avião.',
        action: kIsWeb || widget.onExplore == null
            ? null
            : 'Escolher o que baixar',
        onAction: widget.onExplore,
      );
    }

    final total = groups.fold(0, (sum, g) => sum + g.bytes);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: pageMargin(context)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_size(total)} neste aparelho',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontSize: 20),
                ),
              ),
              TextButton(
                onPressed: _clearAll,
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.textMuted,
                  minimumSize: const Size(48, 48),
                ),
                child: const Text('Apagar tudo'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final g in groups) _group(g),
        ],
      ),
    );
  }

  Widget _group(_Group g) {
    final varias = g.editions.length > 1;
    final primeira = g.editions.first.cap;
    final titulo =
        (g.saga?['titulo'] as String?) ??
        editionLabel(primeira, withTitle: true);
    final aberto = varias && _abertos.contains(g.key);
    final detalhe = [
      if (varias)
        '${g.editions.length} edições'
      else if (g.saga != null)
        editionLabel(primeira),
      _size(g.bytes),
    ].join(', ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: varias ? () => _toggle(g) : () => _read(primeira),
                  child: Row(
                    children: [
                      SagaCover(
                        saga: g.saga ?? const {},
                        width: 60,
                        radius: 8,
                        chapterFileId: primeira['drive_file_id'] as String?,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              titulo,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                height: 1.3,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              detalhe,
                              style: const TextStyle(
                                fontSize: 14,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (varias)
                        Icon(
                          aberto
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          color: AppTheme.textMuted,
                          semanticLabel: aberto
                              ? 'Esconder edições'
                              : 'Mostrar edições',
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Apagar $titulo deste aparelho',
                icon: const Icon(Icons.delete_outline_rounded),
                color: AppTheme.textMuted,
                onPressed: () => _delete(g.editions),
              ),
              OutlinedButton(
                onPressed: () => _readGroup(g),
                style: secondaryButtonStyle,
                child: const Text('Ler'),
              ),
            ],
          ),
          if (aberto)
            for (final e in g.editions)
              ListTile(
                contentPadding: const EdgeInsets.only(left: 74),
                minTileHeight: 52,
                title: Text(
                  editionLabel(e.cap, withTitle: true),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    _size(e.bytes),
                    if (_lidas?.contains(e.cap['id']) ?? false) 'lida',
                  ].join(', '),
                  style: const TextStyle(color: AppTheme.textMuted),
                ),
                onTap: () => _read(e.cap),
                trailing: IconButton(
                  tooltip: 'Apagar ${editionLabel(e.cap)} deste aparelho',
                  icon: const Icon(Icons.delete_outline_rounded),
                  color: AppTheme.textMuted,
                  onPressed: () => _delete([e]),
                ),
              ),
        ],
      ),
    );
  }
}
