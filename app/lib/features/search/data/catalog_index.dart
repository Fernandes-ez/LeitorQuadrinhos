import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/text_utils.dart';
import '../../library/data/library_service.dart';
import '../../reader/presentation/edge_pull_layer.dart' show editionTitle;

/// Catálogo inteiro em memória: a busca responde a cada letra e ignora acentos.
class CatalogIndex {
  CatalogIndex({required List<Json> sagas, required List<Json> editoras})
    : sagas = [...sagas]
        ..sort(
          (a, b) =>
              foldText(_text(a, 'titulo'))
                  .compareTo(foldText(_text(b, 'titulo'))),
        ) {
    final porEditora = <String, int>{};
    final porPersonagem = <String, Json>{};
    final tags = <String, int>{};
    for (final s in this.sagas) {
      _tipos[s['id'] as String] = tipoOf(s);
      for (final t in (s['tags'] as List<dynamic>?) ?? const []) {
        final tag = '$t'.trim();
        if (tag.isNotEmpty) tags[tag] = (tags[tag] ?? 0) + 1;
      }
      final p = s['personagens'];
      if (p is! Map) continue;
      final editoraId = p['editora_id'] as String?;
      if (editoraId != null) {
        porEditora[editoraId] = (porEditora[editoraId] ?? 0) + 1;
      }
      final personagem = porPersonagem.putIfAbsent(
        p['id'] as String,
        () => {...Json.from(p), 'sagas': <Json>[]},
      );
      (personagem['sagas'] as List<Json>).add(s);
    }
    this.editoras = [
      for (final e in editoras)
        if ((porEditora[e['id']] ?? 0) > 0)
          {...e, 'total': porEditora[e['id']]},
    ];
    personagens =
        porPersonagem.values.where((p) => !isSagaCollection(p)).toList();
    assuntos =
        (tags.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
            .take(12)
            .map((e) => e.key)
            .toList();
  }

  /// Em ordem alfabética.
  final List<Json> sagas;
  late final List<Json> editoras;
  late final List<Json> personagens;

  /// As tags mais usadas.
  late final List<String> assuntos;
  final _tipos = <String, String>{};

  static CatalogIndex? _cached;
  static String? _cachedFor;

  /// Faz a próxima busca ler o catálogo de novo.
  static void invalidate() => _cached = null;

  static Future<CatalogIndex> load({bool refresh = false}) async {
    final client = Supabase.instance.client;
    final uid = client.auth.currentUser?.id;
    final cached = _cached;
    if (!refresh && cached != null && _cachedFor == uid) return cached;
    final (sagas, editoras) = await (
      LibraryService.fetchAll(
        (from, to) => client
            .from('sagas')
            .select(
              '*, capitulos(drive_file_id, numero), '
              'personagens!inner(id, nome, icone_drive_id, drive_folder_id, '
              'editora_id, editoras!inner(id, nome, tipo))',
            )
            .order('id')
            .order('numero', referencedTable: 'capitulos', ascending: true)
            .limit(1, referencedTable: 'capitulos')
            .range(from, to),
      ),
      client
          .from('editoras')
          .select()
          .order('ordem_exibicao', ascending: true)
          .order('nome', ascending: true),
    ).wait;
    _cachedFor = uid;
    return _cached = CatalogIndex(sagas: sagas, editoras: editoras);
  }

  static String _text(Json row, String key) => (row[key] as String?) ?? '';

  static String tipoOf(Json saga) =>
      ((saga['personagens'] as Map?)?['editoras'] as Map?)?['tipo']
          as String? ??
      'hq';

  static String editoraOf(Json saga) =>
      ((saga['personagens'] as Map?)?['editoras'] as Map?)?['nome']
          as String? ??
      '';

  String? tipoById(String sagaId) => _tipos[sagaId];

  List<Json> sagasDe(String? tipo) =>
      tipo == null ? sagas : sagas.where((s) => tipoOf(s) == tipo).toList();

  List<Json> editorasDe(String? tipo) => editoras
      .where((e) => tipo == null || ((e['tipo'] as String?) ?? 'hq') == tipo)
      .toList();

  /// Resultados por título, autor, editora e assunto. Os que começam com o
  /// texto vêm primeiro.
  CatalogMatches search(String query, {String? tipo}) {
    final words = foldText(query.trim()).split(RegExp(r'\s+'));
    bool has(String text) {
      final folded = foldText(text);
      return words.every(folded.contains);
    }

    List<Json> starting(List<Json> rows, String key) {
      final first = words.join(' ');
      bool starts(Json r) => foldText(_text(r, key)).startsWith(first);
      return [...rows.where(starts), ...rows.whereNot(starts)];
    }

    return (
      sagas: starting(
        sagasDe(tipo)
            .where(
              (s) => has(
                [
                  _text(s, 'titulo'),
                  _text(s, 'autor'),
                  editoraOf(s),
                  ...((s['tags'] as List<dynamic>?) ?? const []),
                ].join(' '),
              ),
            )
            .toList(),
        'titulo',
      ),
      personagens: starting(
        personagens
            .where(
              (p) =>
                  has(_text(p, 'nome')) &&
                  (tipo == null ||
                      tipoOf((p['sagas'] as List<Json>).first) == tipo),
            )
            .toList(),
        'nome',
      ),
      editoras: editorasDe(tipo).where((e) => has(_text(e, 'nome'))).toList(),
    );
  }

  /// Edições com título próprio que contém [query].
  Future<List<Json>> searchEditions(String query, {String? tipo}) async {
    final folded = foldText(query.trim());
    if (folded.length < 2) return const [];
    final rows = await Supabase.instance.client
        .from('capitulos')
        .select('*, sagas(*)')
        .ilike('titulo', editionPattern(folded))
        .order('titulo')
        .limit(200);
    return rows
        .where(
          (c) =>
              c['sagas'] is Map &&
              foldText(editionTitle(c) ?? '').contains(folded) &&
              (tipo == null || tipoById(c['saga_id'] as String) == tipo),
        )
        .toList();
  }
}

typedef CatalogMatches = ({
  List<Json> sagas,
  List<Json> personagens,
  List<Json> editoras,
});

/// Filtro do banco que aceita qualquer acento: as letras que podem ter um
/// viram curinga, e o resultado é conferido depois no aparelho.
String editionPattern(String folded) =>
    '%${folded.replaceAll(RegExp(r'[^a-z0-9 ]|[aeioucn]'), '_')}%';

extension on List<Json> {
  Iterable<Json> whereNot(bool Function(Json) test) => where((e) => !test(e));
}
