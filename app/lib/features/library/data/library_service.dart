import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../reader/data/comic_reader_service.dart';

typedef Json = Map<String, dynamic>;

/// Onde a pessoa está em uma saga.
class SagaProgress {
  const SagaProgress({
    required this.saga,
    required this.atual,
    required this.pagina,
    required this.lidas,
    required this.total,
    required this.atualizadoEm,
  });

  final Json saga;

  /// Edição para abrir agora; nula quando todas foram lidas.
  final Json? atual;

  /// Página salva em [atual]; nula quando a edição ainda não foi aberta.
  final int? pagina;
  final int lidas;
  final int total;
  final DateTime atualizadoEm;

  String get id => saga['id'] as String;
  bool get concluida => atual == null;
}

/// Junta o histórico, do mais recente ao mais antigo, com as edições de cada
/// saga e resolve o que ler em seguida.
@visibleForTesting
List<SagaProgress> buildProgress(List<Json> historico, List<Json> capitulos) {
  final edicoes = <String, List<Json>>{};
  for (final c in capitulos) {
    (edicoes[c['saga_id'] as String] ??= []).add(c);
  }
  for (final l in edicoes.values) {
    l.sort((a, b) => (a['numero'] as num).compareTo(b['numero'] as num));
  }

  final ultimo = <String, Json>{};
  final lidas = <String, Set<String>>{};
  for (final h in historico) {
    final cap = h['capitulos'];
    if (cap is! Map || cap['sagas'] is! Map) continue;
    final sagaId = cap['saga_id'] as String;
    ultimo.putIfAbsent(sagaId, () => h);
    final ids = lidas[sagaId] ??= {};
    if (h['concluido'] == true) ids.add(cap['id'] as String);
  }

  return [
    for (final MapEntry(key: sagaId, value: h) in ultimo.entries)
      _progressOf(h, edicoes[sagaId] ?? const [], lidas[sagaId]!),
  ];
}

SagaProgress _progressOf(Json h, List<Json> edicoes, Set<String> lidas) {
  final cap = Json.from(h['capitulos'] as Map);
  final saga = Json.from(cap['sagas'] as Map);
  Json? atual;
  int? pagina;
  if (h['concluido'] != true) {
    atual = cap;
    pagina = (h['pagina_atual'] as num?)?.toInt() ?? 1;
  } else {
    final abertas = edicoes.where((c) => !lidas.contains(c['id'])).toList();
    final numero = cap['numero'] as num;
    atual =
        abertas.where((c) => (c['numero'] as num) > numero).firstOrNull ??
        abertas.firstOrNull;
    if (atual != null) atual = {...atual, 'sagas': saga};
  }
  return SagaProgress(
    saga: saga,
    atual: atual,
    pagina: pagina,
    lidas: lidas.length,
    total: edicoes.isEmpty ? lidas.length : edicoes.length,
    atualizadoEm:
        DateTime.tryParse((h['atualizado_em'] as String?) ?? '')?.toUtc() ??
        DateTime.utc(1970),
  );
}

/// Leituras em andamento, avaliações e novidades da pessoa.
class LibraryService {
  final _client = Supabase.instance.client;

  /// O servidor devolve no máximo este número de linhas por consulta.
  static const _pageSize = 1000;

  String? get _uid => _client.auth.currentUser?.id;

  static List<Json> _rows(dynamic rows) =>
      (rows as List<dynamic>).map((e) => Json.from(e as Map)).toList();

  static Future<List<Json>> fetchAll(
    Future<dynamic> Function(int from, int to) page,
  ) async {
    final all = <Json>[];
    while (true) {
      final rows = _rows(await page(all.length, all.length + _pageSize - 1));
      all.addAll(rows);
      if (rows.length < _pageSize) return all;
    }
  }

  /// Progresso por saga, da leitura mais recente para a mais antiga.
  ///
  /// Com [recentes], olha só as últimas edições abertas, o bastante para o
  /// início.
  Future<List<SagaProgress>> loadProgress({bool recentes = false}) async {
    final uid = _uid;
    if (uid == null) return const [];
    await ComicReaderService.syncProgress();
    PostgrestTransformBuilder<PostgrestList> consulta() => _client
        .from('historico_leitura')
        .select(
          'pagina_atual, concluido, atualizado_em, '
          'capitulos(*, sagas(*))',
        )
        .eq('usuario_id', uid)
        .order('atualizado_em', ascending: false)
        .order('capitulo_id');
    var historico = recentes
        ? _rows(await consulta().limit(200))
        : await fetchAll((from, to) => consulta().range(from, to));

    var ids = _sagaIds(historico);
    if (recentes && ids.length > 12) ids = ids.take(12).toList();
    if (recentes && ids.isNotEmpty) {
      // As edições lidas há mais tempo também contam para achar a próxima.
      historico = [
        ...historico.where(
          (h) => ids.contains((h['capitulos'] as Map?)?['saga_id']),
        ),
        if (historico.length == 200)
          ..._rows(
            await _client
                .from('historico_leitura')
                .select(
                  'pagina_atual, concluido, atualizado_em, '
                  'capitulos!inner(*, sagas(*))',
                )
                .eq('usuario_id', uid)
                .eq('concluido', true)
                .inFilter('capitulos.saga_id', ids)
                .order('atualizado_em', ascending: false),
          ),
      ];
    }
    return buildProgress(historico, await loadChapters(ids));
  }

  static List<String> _sagaIds(List<Json> historico) => historico
      .map((h) => (h['capitulos'] as Map?)?['saga_id'] as String?)
      .whereType<String>()
      .toSet()
      .toList();

  /// Edições das sagas, sem ordem definida entre elas.
  Future<List<Json>> loadChapters(List<String> sagaIds) async {
    final all = <Json>[];
    for (var i = 0; i < sagaIds.length; i += 80) {
      final lote = sagaIds.skip(i).take(80).toList();
      all.addAll(
        await fetchAll(
          (from, to) => _client
              .from('capitulos')
              .select(
                'id, saga_id, numero, titulo, drive_file_id, tamanho_bytes',
              )
              .inFilter('saga_id', lote)
              .order('id')
              .range(from, to),
        ),
      );
    }
    return all;
  }

  /// Sagas marcadas com Quero ler, Amei ou Curti, da mais recente à mais antiga.
  Future<List<Json>> loadRatings() async {
    final uid = _uid;
    if (uid == null) return const [];
    return fetchAll(
      (from, to) => _client
          .from('avaliacoes')
          .select(
            'nota, favorito, atualizado_em, '
            'sagas(*, capitulos(drive_file_id, numero))',
          )
          .eq('usuario_id', uid)
          .order('atualizado_em', ascending: false)
          .order('saga_id')
          .range(from, to),
    );
  }

  /// A edição nova mais recente de cada saga seguida, nos últimos 30 dias.
  Future<List<Json>> loadNewEditions() async {
    final uid = _uid;
    if (uid == null) return const [];
    final seguidas = _rows(
      await _client
          .from('sagas_seguidas')
          .select('saga_id')
          .eq('usuario_id', uid),
    ).map((r) => r['saga_id'] as String).toList();
    if (seguidas.isEmpty) return const [];
    final desde = DateTime.now().toUtc().subtract(const Duration(days: 30));
    final novas = _rows(
      await _client
          .from('capitulos')
          .select('*, sagas(*)')
          .inFilter('saga_id', seguidas)
          .gt('criado_em', desde.toIso8601String())
          .order('criado_em', ascending: false)
          .limit(100),
    );
    if (novas.isEmpty) return const [];
    final lidas = _rows(
      await _client
          .from('historico_leitura')
          .select('capitulo_id')
          .eq('usuario_id', uid)
          .eq('concluido', true)
          .inFilter('capitulo_id', novas.map((c) => c['id']).toList()),
    ).map((r) => r['capitulo_id']).toSet();
    final porSaga = <String, Json>{};
    for (final c in novas) {
      if (lidas.contains(c['id']) || c['sagas'] is! Map) continue;
      porSaga.putIfAbsent(c['saga_id'] as String, () => c);
    }
    return porSaga.values.toList();
  }

  /// Leitura da semana, com o progresso do clube e a próxima edição da pessoa.
  Future<Json?> loadWeeklyPick() async {
    final pick = await _client
        .from('clube_leitura_semana')
        .select('*, sagas(*, capitulos(drive_file_id))')
        .eq('ativo', true)
        .order('criado_em', ascending: false)
        .limit(1)
        .maybeSingle();
    if (pick == null || pick['sagas'] is! Map) return null;
    final sagaId = pick['saga_id'] as String;
    final (progresso, edicoes, lidas) = await (
      _client.rpc<dynamic>(
        'progresso_leitura_semana',
        params: {'p_saga_id': sagaId},
      ),
      loadChapters([sagaId]),
      _client
          .from('historico_leitura')
          .select('capitulo_id, capitulos!inner(saga_id)')
          .eq('usuario_id', _uid ?? '')
          .eq('concluido', true)
          .eq('capitulos.saga_id', sagaId),
    ).wait;
    final ids = lidas.map((r) => r['capitulo_id']).toSet();
    edicoes.sort((a, b) => (a['numero'] as num).compareTo(b['numero'] as num));
    final proxima = edicoes.where((c) => !ids.contains(c['id'])).firstOrNull;
    return {
      ...pick,
      'progresso_membros': _rows(progresso),
      'proxima': proxima == null ? null : {...proxima, 'sagas': pick['sagas']},
    };
  }

  Future<List<Json>> loadRecommendations() async {
    final rows = _rows(
      await _client.rpc<dynamic>('recomendar_sagas', params: {'p_limite': 12}),
    );
    return [
      for (final r in rows) {...r, 'id': r['saga_id']},
    ];
  }

  /// Três sagas com capa de cada tipo, para ilustrar o atalho do acervo.
  Future<Map<String, List<Json>>> loadExploreCovers() async {
    Future<List<Json>> of(String tipo) async => _rows(
      await _client
          .from('sagas')
          .select('*, personagens!inner(editoras!inner(tipo))')
          .eq('personagens.editoras.tipo', tipo)
          .not('capa_drive_id', 'is', null)
          .order('criado_em', ascending: false)
          .limit(3),
    );
    final (hq, manga) = await (of('hq'), of('manga')).wait;
    return {'hq': hq, 'manga': manga};
  }

  /// Guias de leitura e listas temáticas que têm algo para ler.
  Future<List<Json>> loadThemedLists() async {
    final rows = _rows(
      await _client
          .from('listas_tematicas')
          .select(
            '*, listas_sagas(sagas(*, capitulos(drive_file_id))), '
            'listas_capitulos(count)',
          )
          .order('ordem', ascending: true)
          .order('criado_em', ascending: false),
    );
    return rows
        .where((l) => sagasOfList(l).isNotEmpty || guideCount(l) > 0)
        .toList();
  }

  static List<Json> sagasOfList(Json lista) =>
      ((lista['listas_sagas'] as List<dynamic>?) ?? const [])
          .map((l) => (l as Map)['sagas'])
          .whereType<Map>()
          .map(Json.from)
          .toList();

  static int guideCount(Json lista) {
    if (lista['is_ordem_leitura'] != true) return 0;
    final c = (lista['listas_capitulos'] as List<dynamic>?) ?? const [];
    return c.isEmpty ? 0 : ((c.first as Map)['count'] as num?)?.toInt() ?? 0;
  }

  /// Resumo dos atalhos da Biblioteca.
  Future<({int lidasNoAno, int meta, int listas, int momentos})>
  loadShortcuts() async {
    final uid = _uid ?? '';
    final ano = DateTime(DateTime.now().year).toUtc().toIso8601String();
    final (perfil, lidas, listas, momentos) = await (
      _client
          .from('perfis')
          .select('meta_anual_capitulos')
          .eq('id', uid)
          .maybeSingle(),
      _client
          .from('historico_leitura')
          .count()
          .eq('usuario_id', uid)
          .eq('concluido', true)
          .gte('atualizado_em', ano),
      _client.from('listas_tematicas').count().eq('is_ordem_leitura', false),
      _client.from('marcadores_leitura').count().eq('usuario_id', uid),
    ).wait;
    return (
      lidasNoAno: lidas,
      meta: (perfil?['meta_anual_capitulos'] as num?)?.toInt() ?? 0,
      listas: listas,
      momentos: momentos,
    );
  }

  Future<void> markAsRead(SagaProgress p) async {
    await ComicReaderService().saveProgress(
      capituloId: p.atual!['id'] as String,
      paginaAtual: p.pagina ?? 1,
      totalPaginas: 0,
      concluido: true,
    );
    await ComicReaderService.syncProgress();
  }

  // Sagas tiradas de "Continuar lendo" voltam quando a pessoa as lê de novo.
  String get _hiddenKey => 'continuar_ocultas_$_uid';

  Future<Map<String, String>> loadHidden() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      return Map<String, String>.from(
        jsonDecode(prefs.getString(_hiddenKey) ?? '{}') as Map,
      );
    } catch (_) {
      return {};
    }
  }

  Future<void> setHidden(SagaProgress p, {required bool hidden}) async {
    final all = await loadHidden();
    if (hidden) {
      all[p.id] = p.atualizadoEm.toIso8601String();
    } else {
      all.remove(p.id);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_hiddenKey, jsonEncode(all));
  }

  static bool isHidden(SagaProgress p, Map<String, String> hidden) {
    final desde = DateTime.tryParse(hidden[p.id] ?? '');
    return desde != null && !p.atualizadoEm.isAfter(desde);
  }
}
