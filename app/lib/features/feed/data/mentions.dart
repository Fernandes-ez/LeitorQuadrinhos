import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/text_utils.dart';
import '../../chat/data/chat_service.dart';
import '../../search/data/catalog_index.dart';

/// Na ordem em que aparecem nas sugestões. O nome vai para o banco.
enum MentionKind { pessoa, editora, personagem, saga, pasta }

/// Alguém ou algo marcado com @ em um post ou comentário.
class Mention {
  const Mention({
    required this.kind,
    required this.id,
    required this.nome,
    this.pasta,
    this.detalhe = '',
    this.row = const {},
  });

  final MentionKind kind;

  /// Nas pastas dentro de uma saga, o id da saga.
  final String id;

  /// Como aparece no texto, depois do @.
  final String nome;
  final String? pasta;

  /// Linha de apoio na sugestão, como "Saga da Marvel".
  final String detalhe;

  /// A pessoa ou a saga, para mostrar a foto ou a capa na sugestão.
  final Json row;

  static Mention? _parse(Object? v) {
    if (v is! Map) return null;
    final kind = MentionKind.values.asNameMap()[v['tipo']];
    final (id, nome, pasta) = (v['id'], v['nome'], v['pasta']);
    if (kind == null || id is! String || nome is! String || nome.isEmpty) {
      return null;
    }
    return Mention(
      kind: kind,
      id: id,
      nome: nome,
      pasta: pasta is String ? pasta : null,
    );
  }

  static List<Mention> parseAll(Object? marcas) => [
    if (marcas is List)
      for (final m in marcas) ?_parse(m),
  ];

  Json toJson() => {'tipo': kind.name, 'id': id, 'nome': nome, 'pasta': ?pasta};

  Mention renamed(String nome) => Mention(
    kind: kind,
    id: id,
    nome: nome,
    pasta: pasta,
    detalhe: detalhe,
    row: row,
  );

  bool sameTarget(Mention o) =>
      kind == o.kind && id == o.id && pasta == o.pasta;
}

typedef MentionPiece = ({String text, Mention? mention});

/// Separa [texto] nos trechos comuns e nos "@nome" de [marcas]. O nome mais
/// longo ganha, para "@Ana Lima" não virar "@Ana".
List<MentionPiece> splitMentions(String texto, List<Mention> marcas) {
  if (marcas.isEmpty) return [(text: texto, mention: null)];
  final nomes = marcas.map((m) => m.nome).toSet().toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  final busca = RegExp(
    '@(${nomes.map(RegExp.escape).join('|')})(?![\\p{L}\\p{N}])',
    unicode: true,
  );
  final pieces = <MentionPiece>[];
  var fim = 0;
  for (final m in busca.allMatches(texto)) {
    if (m.start > fim) {
      pieces.add((text: texto.substring(fim, m.start), mention: null));
    }
    pieces.add((
      text: m[0]!,
      mention: marcas.firstWhere((x) => x.nome == m[1]),
    ));
    fim = m.end;
  }
  if (fim < texto.length) {
    pieces.add((text: texto.substring(fim), mention: null));
  }
  return pieces;
}

/// As marcas que continuam no texto, sem repetir.
List<Mention> usedMentions(String texto, List<Mention> marcas) =>
    {for (final p in splitMentions(texto, marcas)) ?p.mention}.toList();

/// O "@..." que está sendo escrito antes do cursor: onde começa e o que já foi
/// digitado. Nulo quando não há, ou quando ali já existe uma marca pronta.
({int start, String query})? activeMention(
  String texto,
  int cursor,
  List<Mention> marcas,
) {
  if (cursor < 0 || cursor > texto.length) return null;
  final antes = texto.substring(0, cursor);
  final start = antes.lastIndexOf('@');
  if (start < 0) return null;
  // Em "nome@email.com" não há marca.
  if (start > 0 &&
      RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(antes[start - 1])) {
    return null;
  }
  final query = antes.substring(start + 1);
  if (query.length > 60 || query.contains('\n') || query.startsWith(' ')) {
    return null;
  }
  final pronta = splitMentions(texto.substring(start), marcas).first.mention;
  return pronta == null ? (start: start, query: query) : null;
}

/// Tudo o que dá para marcar.
class MentionSource {
  MentionSource(List<Mention> todas)
    : _todas = [for (final m in todas) (m, _normal(m.nome))];

  final List<(Mention, String)> _todas;

  /// "Homem-Aranha" e "homem aranha" se encontram.
  static String _normal(String t) =>
      foldText(t).replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ');

  /// Opções para [query]. Vazia, traz só as pessoas.
  List<Mention> search(String query, {int limit = 30}) {
    final q = _normal(query).trimLeft();
    if (q.isEmpty) {
      return [
        for (final (m, _) in _todas)
          if (m.kind == MentionKind.pessoa) m,
      ].take(limit).toList();
    }
    final comeco = <Mention>[];
    final meio = <Mention>[];
    for (final (m, nome) in _todas) {
      if (nome.startsWith(q)) {
        comeco.add(m);
      } else if (nome.contains(' $q')) {
        meio.add(m);
      }
    }
    return [...comeco, ...meio].take(limit).toList();
  }

  /// As marcas do acervo em [index], com as [pastas] de dentro das sagas.
  static List<Mention> fromCatalog(CatalogIndex index, List<Json> pastas) {
    String titulo(Json s) => ((s['titulo'] as String?) ?? '').trim();
    final sagas = {for (final s in index.sagas) s['id'] as String: s};
    final personagens = <String, List<Json>>{};
    for (final s in index.sagas) {
      (personagens[s['personagem_id'] as String? ?? ''] ??= []).add(s);
    }
    final todas = [
      for (final e in index.editoras)
        Mention(
          kind: MentionKind.editora,
          id: e['id'] as String,
          nome: ((e['nome'] as String?) ?? '').trim(),
          detalhe: 'Editora',
        ),
      for (final lista in personagens.values)
        if (lista.first['personagens'] case final Map p)
          // Quando a pasta é a própria saga, basta a saga.
          if (lista.length > 1 ||
              p['drive_folder_id'] != lista.first['drive_folder_id'])
            isSagaCollection(p)
                ? Mention(
                    kind: MentionKind.personagem,
                    id: p['id'] as String,
                    nome: 'Sagas: ${CatalogIndex.editoraOf(lista.first)}',
                    detalhe: 'Todas as sagas e eventos da editora',
                    row: lista.first,
                  )
                : Mention(
                    kind: MentionKind.personagem,
                    id: p['id'] as String,
                    nome: ((p['nome'] as String?) ?? '').trim(),
                    detalhe: _juntar([
                      'Personagem',
                      CatalogIndex.editoraOf(lista.first),
                    ]),
                    row: lista.first,
                  ),
      for (final s in index.sagas)
        Mention(
          kind: MentionKind.saga,
          id: s['id'] as String,
          nome: titulo(s),
          detalhe: _juntar([
            'Saga',
            if (s['personagens'] case final Map p when !isSagaCollection(p))
              (p['nome'] as String?) ?? '',
            CatalogIndex.editoraOf(s),
          ]),
          row: s,
        ),
      for (final f in pastas)
        if (sagas[f['saga_id']] case final s?)
          Mention(
            kind: MentionKind.pasta,
            id: s['id'] as String,
            nome: '${titulo(s)}: ${f['pasta']}',
            pasta: f['pasta'] as String,
            detalhe: 'Pasta desta saga',
            row: s,
          ),
    ];
    return todas.where((m) => m.nome.isNotEmpty).toList();
  }

  static String _juntar(List<String> partes) =>
      partes.where((p) => p.isNotEmpty).toSet().join(', ');

  static List<Mention> fromPeople(List<Json> pessoas) => [
    for (final p in pessoas)
      if (((p['nome'] as String?) ?? '').trim().isNotEmpty)
        Mention(
          kind: MentionKind.pessoa,
          id: p['id'] as String,
          nome: (p['nome'] as String).trim(),
          detalhe: p['_mutual'] == true ? 'Vocês se seguem' : 'Membro do clube',
          row: p,
        ),
  ];

  /// Carrega pessoas e acervo. Se só uma parte vier, fica com ela.
  static Future<MentionSource> load() async {
    Object? erro;
    Future<List<Mention>> parte(Future<List<Mention>> f) =>
        f.catchError((Object e) {
          erro = e;
          return <Mention>[];
        });
    final (pessoas, acervo) = await (
      parte(ChatService().loadPeople().then(fromPeople)),
      parte(() async {
        final (index, pastas) = await (CatalogIndex.load(), _folders()).wait;
        return fromCatalog(index, pastas);
      }()),
    ).wait;
    if (pessoas.isEmpty && acervo.isEmpty && erro != null) throw erro!;
    return MentionSource([...pessoas, ...acervo]);
  }

  static Future<List<Json>> _folders() async {
    try {
      final rows = await Supabase.instance.client.rpc<dynamic>(
        'pastas_das_sagas',
      );
      return [for (final r in rows as List) Json.from(r as Map)];
    } catch (_) {
      // As outras marcas não dependem delas.
      return const [];
    }
  }
}
