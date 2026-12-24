import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ProgressEntry {
  const ProgressEntry({
    required this.capituloId,
    required this.pagina,
    required this.concluido,
    required this.atualizadoEm,
  });

  factory ProgressEntry.fromJson(Map<String, dynamic> json) => ProgressEntry(
        capituloId: json['capitulo_id'] as String,
        pagina: json['pagina_atual'] as int,
        concluido: json['concluido'] as bool,
        atualizadoEm: DateTime.parse(json['atualizado_em'] as String),
      );

  final String capituloId;
  final int pagina;
  final bool concluido;
  final DateTime atualizadoEm;

  Map<String, dynamic> toJson() => {
        'capitulo_id': capituloId,
        'pagina_atual': pagina,
        'concluido': concluido,
        'atualizado_em': atualizadoEm.toIso8601String(),
      };
}

typedef RemoteProgress = ({int pagina, DateTime? atualizadoEm});

/// Acesso ao progresso salvo no servidor.
abstract class ProgressRemote {
  Future<RemoteProgress?> fetch(String userId, String capituloId);
  Future<void> upload(String userId, ProgressEntry entry);
}

class SupabaseProgressRemote implements ProgressRemote {
  SupabaseProgressRemote(this._client);
  final SupabaseClient _client;

  @override
  Future<RemoteProgress?> fetch(String userId, String capituloId) async {
    final row = await _client
        .from('historico_leitura')
        .select('pagina_atual, atualizado_em')
        .eq('usuario_id', userId)
        .eq('capitulo_id', capituloId)
        .maybeSingle()
        .retry(enabled: false);
    if (row == null) return null;
    return (
      pagina: (row['pagina_atual'] as int?) ?? 1,
      atualizadoEm: DateTime.tryParse('${row['atualizado_em']}'),
    );
  }

  @override
  Future<void> upload(String userId, ProgressEntry entry) async {
    await _client.from('historico_leitura').upsert({
      'usuario_id': userId,
      'capitulo_id': entry.capituloId,
      'pagina_atual': entry.pagina,
      // Omitido quando falso: reler um capítulo concluído não apaga o "Lido".
      if (entry.concluido) 'concluido': true,
      'atualizado_em': entry.atualizadoEm.toIso8601String(),
    });
  }
}

/// Guarda o progresso no aparelho a cada página e o envia ao servidor em
/// intervalos, para não acordar o rádio do celular a cada virada.
class ReadingProgressStore {
  ReadingProgressStore(
    this._remote, {
    this.syncInterval = const Duration(minutes: 3),
    this.timeout = const Duration(seconds: 6),
  });

  final ProgressRemote _remote;
  final Duration syncInterval;
  final Duration timeout;

  String? _userId;
  final Map<String, ProgressEntry> _pending = {};

  /// Pendências de uma execução anterior: outro aparelho pode ter avançado.
  final Set<String> _stale = {};
  final Map<String, (int, bool)> _lastSent = {};
  Timer? _timer;
  Future<void>? _syncing;

  static String _pendingKey(String userId) => 'progress_pending_$userId';
  static String _pageKey(String userId, String capituloId) =>
      'progress_page_${userId}_$capituloId';

  Future<SharedPreferences> _open(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    if (_userId == userId) return prefs;
    _userId = userId;
    _timer?.cancel();
    _timer = null;
    _pending.clear();
    _stale.clear();
    _lastSent.clear();
    try {
      final raw = jsonDecode(prefs.getString(_pendingKey(userId)) ?? '[]');
      for (final item in raw as List<dynamic>) {
        final e = ProgressEntry.fromJson(Map<String, dynamic>.from(item as Map));
        _pending[e.capituloId] = e;
        _stale.add(e.capituloId);
      }
    } catch (_) {
      await prefs.remove(_pendingKey(userId));
    }
    return prefs;
  }

  Future<void> _persist(SharedPreferences prefs, String userId) =>
      prefs.setString(
        _pendingKey(userId),
        jsonEncode(_pending.values.map((e) => e.toJson()).toList()),
      );

  Future<void> record({
    required String userId,
    required String capituloId,
    required int pagina,
    required bool concluido,
  }) async {
    final at = DateTime.now().toUtc();
    final prefs = await _open(userId);
    final previous = _pending[capituloId];
    if (previous == null && _lastSent[capituloId] == (pagina, concluido)) {
      return;
    }
    _pending[capituloId] = ProgressEntry(
      capituloId: capituloId,
      pagina: pagina,
      concluido: concluido || (previous?.concluido ?? false),
      atualizadoEm: at,
    );
    _stale.remove(capituloId);
    _timer ??= Timer(syncInterval, () => sync(userId));
    await prefs.setInt(_pageKey(userId, capituloId), pagina);
    await _persist(prefs, userId);
  }

  /// Envia o que estiver pendente. Nunca lança: sem rede, fica para depois.
  Future<void> sync(String userId) async {
    final running = _syncing;
    if (running != null) await running;
    final future = _sync(userId);
    _syncing = future;
    try {
      await future;
    } finally {
      if (identical(_syncing, future)) _syncing = null;
    }
  }

  Future<void> _sync(String userId) async {
    final prefs = await _open(userId);
    _timer?.cancel();
    _timer = null;
    if (_pending.isEmpty) return;

    for (final entry in _pending.values.toList()) {
      final id = entry.capituloId;
      try {
        if (_stale.contains(id)) {
          final remote = await _remote.fetch(userId, id).timeout(timeout);
          final remoteAt = remote?.atualizadoEm;
          if (remoteAt != null && remoteAt.isAfter(entry.atualizadoEm)) {
            if (identical(_pending[id], entry)) _pending.remove(id);
            _stale.remove(id);
            continue;
          }
        }
        await _remote.upload(userId, entry).timeout(timeout);
        if (_userId != userId) return;
        _stale.remove(id);
        _lastSent[id] = (entry.pagina, entry.concluido);
        if (identical(_pending[id], entry)) _pending.remove(id);
      } on PostgrestException catch (e) {
        // Violação de integridade (ex.: capítulo removido) nunca será aceita.
        if ((e.code ?? '').startsWith('23') &&
            identical(_pending[id], entry)) {
          _pending.remove(id);
        }
      } catch (_) {
        break; // Sem rede: tenta de novo na próxima sincronização.
      }
    }
    if (_userId == userId) await _persist(prefs, userId);
  }

  /// Última página lida, usando o aparelho quando o servidor não responde.
  Future<int> loadPage(String userId, String capituloId) async {
    final prefs = await _open(userId);
    final pending = _pending[capituloId];
    final local = pending?.pagina ?? prefs.getInt(_pageKey(userId, capituloId));
    try {
      final remote = await _remote.fetch(userId, capituloId).timeout(timeout);
      if (remote == null) return local ?? 1;
      final remoteAt = remote.atualizadoEm;
      if (pending != null &&
          (remoteAt == null || !remoteAt.isAfter(pending.atualizadoEm))) {
        return pending.pagina;
      }
      return remote.pagina;
    } catch (_) {
      return local ?? 1;
    }
  }
}
