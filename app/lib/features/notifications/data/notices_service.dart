import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/text_utils.dart';
import '../../library/data/library_service.dart' show Json;

export '../../library/data/library_service.dart' show Json;

enum NoticeKind {
  reply,
  mention,
  comment,
  like,
  follower,
  release,
  weekly,
  signup,
  request,
  answer,
}

/// Um aviso pronto para a tela: "[destaque] [texto]".
class Notice {
  const Notice({
    required this.kind,
    required this.destaque,
    required this.texto,
    required this.criadoEm,
    this.citacao = '',
    this.onde = '',
    this.pessoa,
    this.saga,
    this.capitulo,
    this.postId,
    this.comentarioId,
  });

  final NoticeKind kind;
  final String destaque;
  final String texto;
  final String criadoEm;
  final String citacao;

  /// Complemento da data, como "Crônicas do Norte, edição 2".
  final String onde;

  /// Quem fez, com `id`, `nome` e `avatar_url`.
  final Json? pessoa;
  final Json? saga;
  final Json? capitulo;
  final String? postId;

  /// O comentário do Feed que deu origem ao aviso.
  final String? comentarioId;

  /// Envolve a pessoa, e não o acervo.
  bool get comVoce => kind != NoticeKind.release && kind != NoticeKind.weekly;

  bool isNew(DateTime desde) =>
      DateTime.tryParse(criadoEm)?.isAfter(desde) ?? false;
}

/// Um comentário pode responder a pessoa, mencionar e estar no post dela: fica
/// só o aviso mais direto, nesta ordem.
List<Notice> dropRepeated(List<Notice> avisos) {
  const ordem = [NoticeKind.reply, NoticeKind.mention, NoticeKind.comment];
  final melhor = <String, Notice>{};
  for (final n in avisos) {
    final id = n.comentarioId;
    if (id == null) continue;
    final atual = melhor[id];
    if (atual == null || ordem.indexOf(n.kind) < ordem.indexOf(atual.kind)) {
      melhor[id] = n;
    }
  }
  return [
    for (final n in avisos)
      if (n.comentarioId == null || identical(melhor[n.comentarioId], n)) n,
  ];
}

/// Junta curtidas na mesma coisa em um aviso só, com a data da mais recente.
/// Cada linha traz `alvo`, `pessoa`, `criado_em` e `texto`.
List<Notice> groupLikes(List<Json> curtidas) {
  final porAlvo = <String, List<Json>>{};
  for (final c in curtidas) {
    (porAlvo[c['alvo'] as String] ??= []).add(c);
  }
  return [
    for (final l in porAlvo.values)
      () {
        l.sort(
          (a, b) =>
              (b['criado_em'] as String).compareTo(a['criado_em'] as String),
        );
        final nomes = [
          for (final c in l) ((c['pessoa'] as Json)['nome'] as String),
        ];
        return Notice(
          kind: NoticeKind.like,
          destaque: nomes.length > 2
              ? '${nomes.first} e mais ${nomes.length - 1}'
              : joinNames(nomes),
          texto:
              '${nomes.length == 1 ? 'curtiu' : 'curtiram'} ${l.first['texto']}',
          criadoEm: l.first['criado_em'] as String,
          citacao: (l.first['citacao'] as String?) ?? '',
          pessoa: l.first['pessoa'] as Json,
          saga: l.first['saga'] as Json?,
          capitulo: l.first['capitulo'] as Json?,
          postId: l.first['post_id'] as String?,
        );
      }(),
  ];
}

/// Junta as edições que chegaram no mesmo dia para a mesma saga.
List<Notice> groupReleases(List<Json> edicoes) {
  final grupos = <String, List<Json>>{};
  for (final c in edicoes) {
    if (c['sagas'] is! Map) continue;
    final dia = DateTime.parse(c['criado_em'] as String).toLocal();
    (grupos['${c['saga_id']} ${dia.year}-${dia.month}-${dia.day}'] ??= []).add(
      c,
    );
  }
  return [
    for (final l in grupos.values)
      () {
        l.sort((a, b) => (a['numero'] as num).compareTo(b['numero'] as num));
        final saga = Json.from(l.first['sagas'] as Map);
        final nums = [for (final c in l) 'a ${c['numero']}'];
        final novas = switch (l.length) {
          1 => 'ganhou ${nums.single.replaceFirst('a ', 'a edição ')}',
          < 4 => 'ganhou ${l.length} edições, ${joinNames(nums)}',
          _ =>
            'ganhou ${l.length} edições, da ${l.first['numero']} '
                'à ${l.last['numero']}',
        };
        return Notice(
          kind: NoticeKind.release,
          destaque: (saga['titulo'] as String?) ?? 'Uma saga',
          texto: novas,
          criadoEm: l
              .map((c) => c['criado_em'] as String)
              .reduce((a, b) => a.compareTo(b) > 0 ? a : b),
          onde: 'Você segue esta saga',
          saga: saga,
          capitulo: l.first,
        );
      }(),
  ];
}

/// O que aconteceu com a pessoa e com as sagas que ela segue.
class NoticesService {
  final _client = Supabase.instance.client;

  String get _uid => _client.auth.currentUser?.id ?? '';

  static const _lastSeenKey = 'notifications_last_seen_at';

  /// Quando os avisos foram vistos pela última vez neste aparelho.
  static Future<DateTime> lastSeen() async {
    final prefs = await SharedPreferences.getInstance();
    return DateTime.tryParse(prefs.getString(_lastSeenKey) ?? '')?.toUtc() ??
        DateTime.now().toUtc().subtract(const Duration(days: 7));
  }

  static Future<void> markSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _lastSeenKey,
      DateTime.now().toUtc().toIso8601String(),
    );
  }

  Future<int> countNew() async {
    if (_uid.isEmpty) return 0;
    try {
      return (await load(desde: await lastSeen())).length;
    } catch (_) {
      return 0;
    }
  }

  /// Avisos do mais recente ao mais antigo, a partir de [desde] ou dos últimos
  /// 30 dias. Uma parte que falha não esconde as outras.
  Future<List<Notice>> load({DateTime? desde}) async {
    if (_uid.isEmpty) return const [];
    final inicio = (desde ?? DateTime.now().subtract(const Duration(days: 30)))
        .toUtc()
        .toIso8601String();
    Object? erro;
    var falhas = 0;
    final partes = [
      _followers(inicio),
      _onPosts(inicio),
      _onPostComments(inicio),
      _mentions(inicio),
      _onComments(inicio),
      _onReviews(inicio),
      _releases(inicio),
      _weekly(inicio),
      _signups(inicio),
      _requests(inicio),
      _answers(inicio),
    ];
    final listas = await Future.wait([
      for (final p in partes)
        p.catchError((Object e) {
          erro = e;
          falhas++;
          return <Notice>[];
        }),
    ]);
    if (falhas == partes.length) throw erro!;
    return dropRepeated(listas.expand((l) => l).toList())
      ..sort((a, b) => b.criadoEm.compareTo(a.criadoEm));
  }

  static Json _pessoa(Json row, String idKey) {
    final p = row['perfis'] as Map?;
    return {
      'id': row[idKey],
      'nome': p?['nome'] ?? 'Alguém do clube',
      'avatar_url': p?['avatar_url'],
    };
  }

  static String _edicao(Json cap) => [
    ?(cap['sagas'] as Map?)?['titulo'] as String?,
    if (cap['numero'] != null) 'edição ${cap['numero']}',
  ].join(', ');

  Future<List<Notice>> _followers(String desde) async {
    final rows = await _client
        .from('seguidores')
        .select(
          'seguidor_id, criado_em, '
          'perfis!seguidores_seguidor_id_fkey(nome, avatar_url)',
        )
        .eq('seguido_id', _uid)
        .gt('criado_em', desde)
        .order('criado_em', ascending: false)
        .limit(30);
    return [
      for (final r in rows)
        Notice(
          kind: NoticeKind.follower,
          destaque: _pessoa(r, 'seguidor_id')['nome'] as String,
          texto: 'começou a seguir você',
          criadoEm: r['criado_em'] as String,
          pessoa: _pessoa(r, 'seguidor_id'),
        ),
    ];
  }

  Future<List<Notice>> _onPosts(String desde) async {
    const campos =
        'usuario_id, criado_em, perfis(nome, avatar_url), '
        'feed_posts!inner(id, usuario_id, tipo)';
    final (curtidas, comentarios) = await (
      _client
          .from('feed_curtidas')
          .select(campos)
          .eq('feed_posts.usuario_id', _uid)
          .neq('usuario_id', _uid)
          .gt('criado_em', desde)
          .order('criado_em', ascending: false)
          .limit(100),
      _client
          .from('feed_comentarios')
          .select('id, texto, $campos')
          .eq('feed_posts.usuario_id', _uid)
          .neq('usuario_id', _uid)
          .gt('criado_em', desde)
          .order('criado_em', ascending: false)
          .limit(50),
    ).wait;
    String postId(Json r) => (r['feed_posts'] as Map)['id'] as String;
    return [
      ...groupLikes([
        for (final c in curtidas)
          {
            'alvo': postId(c),
            'post_id': postId(c),
            'pessoa': _pessoa(c, 'usuario_id'),
            'criado_em': c['criado_em'],
            'texto': (c['feed_posts'] as Map)['tipo'] == 'resenha'
                ? 'sua opinião no Feed'
                : 'seu post',
          },
      ]),
      for (final c in comentarios)
        Notice(
          kind: NoticeKind.comment,
          destaque: _pessoa(c, 'usuario_id')['nome'] as String,
          texto: 'comentou no seu post',
          citacao: (c['texto'] as String?) ?? '',
          criadoEm: c['criado_em'] as String,
          pessoa: _pessoa(c, 'usuario_id'),
          postId: postId(c),
          comentarioId: c['id'] as String,
        ),
    ];
  }

  /// Respostas e curtidas nos comentários da pessoa no Feed.
  Future<List<Notice>> _onPostComments(String desde) async {
    final meus = await _client
        .from('feed_comentarios')
        .select('id, post_id')
        .eq('usuario_id', _uid)
        .order('criado_em', ascending: false)
        .limit(100);
    if (meus.isEmpty) return const [];
    final posts = {
      for (final c in meus) c['id'] as String: c['post_id'] as String,
    };
    final ids = posts.keys.toList();
    final (respostas, curtidas) = await (
      _client
          .from('feed_comentarios')
          .select(
            'id, post_id, usuario_id, texto, criado_em, '
            'perfis!feed_comentarios_usuario_id_fkey(nome, avatar_url), '
            'feed_posts(contem_spoiler)',
          )
          .inFilter('resposta_a', ids)
          .neq('usuario_id', _uid)
          .gt('criado_em', desde)
          .order('criado_em', ascending: false)
          .limit(50),
      _client
          .from('feed_comentarios_curtidas')
          .select(
            'usuario_id, comentario_id, criado_em, perfis(nome, avatar_url)',
          )
          .inFilter('comentario_id', ids)
          .neq('usuario_id', _uid)
          .gt('criado_em', desde)
          .order('criado_em', ascending: false)
          .limit(100),
    ).wait;
    return [
      for (final r in respostas)
        Notice(
          kind: NoticeKind.reply,
          destaque: _pessoa(r, 'usuario_id')['nome'] as String,
          texto: 'respondeu seu comentário',
          citacao: _semSpoiler(r, r['feed_posts'] as Map?),
          criadoEm: r['criado_em'] as String,
          pessoa: _pessoa(r, 'usuario_id'),
          postId: r['post_id'] as String,
          comentarioId: r['id'] as String,
        ),
      ...groupLikes([
        for (final c in curtidas)
          {
            'alvo': c['comentario_id'],
            'post_id': posts[c['comentario_id']],
            'pessoa': _pessoa(c, 'usuario_id'),
            'criado_em': c['criado_em'],
            'texto': 'seu comentário no Feed',
          },
      ]),
    ];
  }

  /// O texto, ou nada quando o post tem spoiler.
  static String _semSpoiler(Json row, Map<dynamic, dynamic>? post) =>
      post?['contem_spoiler'] == true ? '' : (row['texto'] as String?) ?? '';

  /// Posts e comentários que marcaram a pessoa.
  Future<List<Notice>> _mentions(String desde) async {
    final eu = jsonEncode([
      {'tipo': 'pessoa', 'id': _uid},
    ]);
    final (posts, comentarios) = await (
      _client
          .from('feed_posts')
          .select(
            'id, usuario_id, texto, contem_spoiler, criado_em, '
            'perfis!feed_posts_usuario_id_fkey(nome, avatar_url)',
          )
          .contains('marcas', eu)
          .neq('usuario_id', _uid)
          .gt('criado_em', desde)
          .order('criado_em', ascending: false)
          .limit(50),
      _client
          .from('feed_comentarios')
          .select(
            'id, post_id, usuario_id, texto, criado_em, '
            'perfis!feed_comentarios_usuario_id_fkey(nome, avatar_url), '
            'feed_posts(contem_spoiler)',
          )
          .contains('marcas', eu)
          .neq('usuario_id', _uid)
          .gt('criado_em', desde)
          .order('criado_em', ascending: false)
          .limit(50),
    ).wait;
    return [
      for (final p in posts)
        Notice(
          kind: NoticeKind.mention,
          destaque: _pessoa(p, 'usuario_id')['nome'] as String,
          texto: 'mencionou você em um post',
          citacao: _semSpoiler(p, p),
          criadoEm: p['criado_em'] as String,
          pessoa: _pessoa(p, 'usuario_id'),
          postId: p['id'] as String,
        ),
      for (final c in comentarios)
        Notice(
          kind: NoticeKind.mention,
          destaque: _pessoa(c, 'usuario_id')['nome'] as String,
          texto: 'mencionou você em um comentário',
          citacao: _semSpoiler(c, c['feed_posts'] as Map?),
          criadoEm: c['criado_em'] as String,
          pessoa: _pessoa(c, 'usuario_id'),
          postId: c['post_id'] as String,
          comentarioId: c['id'] as String,
        ),
    ];
  }

  Future<List<Notice>> _onComments(String desde) async {
    final meus = await _client
        .from('comentarios')
        .select('id, texto, capitulos(id, numero, titulo, sagas(titulo))')
        .eq('usuario_id', _uid)
        .order('criado_em', ascending: false)
        .limit(100);
    if (meus.isEmpty) return const [];
    final porId = {for (final c in meus) c['id'] as String: c};
    Json capitulo(String id) =>
        Json.from((porId[id]!['capitulos'] as Map?) ?? const {});
    final ids = porId.keys.toList();
    final (respostas, curtidas) = await (
      _client
          .from('comentarios')
          .select(
            'usuario_id, parent_id, texto, contem_spoiler, criado_em, '
            'perfis!comentarios_usuario_id_fkey(nome, avatar_url)',
          )
          .inFilter('parent_id', ids)
          .neq('usuario_id', _uid)
          .gt('criado_em', desde)
          .order('criado_em', ascending: false)
          .limit(50),
      _client
          .from('comentarios_curtidas')
          .select(
            'usuario_id, comentario_id, criado_em, perfis(nome, avatar_url)',
          )
          .inFilter('comentario_id', ids)
          .neq('usuario_id', _uid)
          .gt('criado_em', desde)
          .order('criado_em', ascending: false)
          .limit(100),
    ).wait;
    return [
      for (final r in respostas)
        Notice(
          kind: NoticeKind.reply,
          destaque: _pessoa(r, 'usuario_id')['nome'] as String,
          texto: 'respondeu seu comentário',
          citacao: r['contem_spoiler'] == true
              ? ''
              : (r['texto'] as String?) ?? '',
          onde: _edicao(capitulo(r['parent_id'] as String)),
          criadoEm: r['criado_em'] as String,
          pessoa: _pessoa(r, 'usuario_id'),
          capitulo: capitulo(r['parent_id'] as String),
        ),
      ...groupLikes([
        for (final c in curtidas)
          {
            'alvo': c['comentario_id'],
            'pessoa': _pessoa(c, 'usuario_id'),
            'criado_em': c['criado_em'],
            'texto': [
              'seu comentário',
              _edicao(capitulo(c['comentario_id'] as String)),
            ].where((t) => t.isNotEmpty).join(' em '),
            'capitulo': capitulo(c['comentario_id'] as String),
          },
      ]),
    ];
  }

  Future<List<Notice>> _onReviews(String desde) async {
    final rows = await _client
        .from('avaliacoes_curtidas')
        .select(
          'usuario_id, saga_id, criado_em, perfis(nome, avatar_url), sagas(*)',
        )
        .eq('avaliacao_usuario_id', _uid)
        .neq('usuario_id', _uid)
        .gt('criado_em', desde)
        .order('criado_em', ascending: false)
        .limit(100);
    return groupLikes([
      for (final r in rows)
        {
          'alvo': r['saga_id'],
          'pessoa': _pessoa(r, 'usuario_id'),
          'criado_em': r['criado_em'],
          'texto':
              'sua opinião sobre ${(r['sagas'] as Map?)?['titulo'] ?? 'uma saga'}',
          'saga': r['sagas'] is Map ? Json.from(r['sagas'] as Map) : null,
        },
    ]);
  }

  /// Edições novas das sagas seguidas que a pessoa ainda não leu.
  Future<List<Notice>> _releases(String desde) async {
    final seguidas = await _client
        .from('sagas_seguidas')
        .select('saga_id')
        .eq('usuario_id', _uid);
    if (seguidas.isEmpty) return const [];
    final novas = await _client
        .from('capitulos')
        .select('id, saga_id, numero, drive_file_id, criado_em, sagas(*)')
        .inFilter('saga_id', [for (final s in seguidas) s['saga_id']])
        .gt('criado_em', desde)
        .order('criado_em', ascending: false)
        .limit(100);
    if (novas.isEmpty) return const [];
    final lidas = await _client
        .from('historico_leitura')
        .select('capitulo_id')
        .eq('usuario_id', _uid)
        .eq('concluido', true)
        .inFilter('capitulo_id', [for (final c in novas) c['id']]);
    final ids = lidas.map((r) => r['capitulo_id']).toSet();
    return groupReleases(novas.where((c) => !ids.contains(c['id'])).toList());
  }

  Future<List<Notice>> _weekly(String desde) async {
    final row = await _client
        .from('clube_leitura_semana')
        .select('criado_em, sagas(*, capitulos(drive_file_id))')
        .eq('ativo', true)
        .gt('criado_em', desde)
        .order('criado_em', ascending: false)
        .limit(1)
        .maybeSingle();
    if (row == null || row['sagas'] is! Map) return const [];
    final saga = Json.from(row['sagas'] as Map);
    return [
      Notice(
        kind: NoticeKind.weekly,
        destaque: (saga['titulo'] as String?) ?? 'Uma saga',
        texto: 'é a nova leitura da semana do clube',
        criadoEm: row['criado_em'] as String,
        saga: saga,
      ),
    ];
  }

  /// Pedidos de cadastro à espera. O banco só mostra os dos outros a quem é
  /// administrador.
  Future<List<Notice>> _signups(String desde) async {
    final rows = await _client
        .from('solicitacoes_cadastro')
        .select('id, nome, mensagem, criado_em')
        .eq('status', 'pendente')
        .neq('id', _uid)
        .gt('criado_em', desde)
        .order('criado_em', ascending: false)
        .limit(50);
    return [
      for (final r in rows)
        Notice(
          kind: NoticeKind.signup,
          destaque: r['nome'] as String,
          texto: 'pediu para entrar no clube',
          citacao: (r['mensagem'] as String?) ?? '',
          criadoEm: r['criado_em'] as String,
          pessoa: {'id': r['id'], 'nome': r['nome']},
        ),
    ];
  }

  /// Edições que os membros pediram. Só o administrador vê as dos outros.
  Future<List<Notice>> _requests(String desde) async {
    final rows = await _client
        .from('pedidos_acervo')
        .select(
          'usuario_id, tipo, titulo, criado_em, '
          'perfis!pedidos_acervo_usuario_id_fkey(nome, avatar_url)',
        )
        .eq('status', 'aberto')
        .neq('usuario_id', _uid)
        .gt('criado_em', desde)
        .order('criado_em', ascending: false)
        .limit(50);
    return [
      for (final r in rows)
        Notice(
          kind: NoticeKind.request,
          destaque: _pessoa(r, 'usuario_id')['nome'] as String,
          texto: r['tipo'] == 'envio'
              ? 'enviou uma edição para você aprovar'
              : 'pediu uma edição para o acervo',
          citacao: r['titulo'] as String,
          criadoEm: r['criado_em'] as String,
          pessoa: _pessoa(r, 'usuario_id'),
        ),
    ];
  }

  /// Respostas da administração ao que a pessoa pediu.
  Future<List<Notice>> _answers(String desde) async {
    final rows = await _client
        .from('pedidos_acervo')
        .select(
          'tipo, titulo, status, respondido_em, respondido_por, '
          'perfis!pedidos_acervo_respondido_por_fkey(nome, avatar_url)',
        )
        .eq('usuario_id', _uid)
        .neq('status', 'aberto')
        .gt('respondido_em', desde)
        .order('respondido_em', ascending: false)
        .limit(50);
    return [
      for (final r in rows)
        Notice(
          kind: NoticeKind.answer,
          destaque: r['titulo'] as String,
          texto: switch (r['status']) {
            'aprovado' => 'teve o envio aprovado e vai entrar no acervo',
            'adicionado' =>
              r['tipo'] == 'envio'
                  ? 'já está no acervo, graças ao seu envio'
                  : 'já está no acervo, como você pediu',
            _ => 'não vai entrar no acervo por enquanto',
          },
          criadoEm: r['respondido_em'] as String,
          pessoa: _pessoa(r, 'respondido_por'),
        ),
    ];
  }

  Future<Set<String>> following() async {
    final rows = await _client
        .from('seguidores')
        .select('seguido_id')
        .eq('seguidor_id', _uid);
    return rows.map((r) => r['seguido_id'] as String).toSet();
  }

  Future<void> setFollowing(String userId, {required bool follow}) => follow
      ? _client.from('seguidores').upsert({
          'seguidor_id': _uid,
          'seguido_id': userId,
        })
      : _client
            .from('seguidores')
            .delete()
            .eq('seguidor_id', _uid)
            .eq('seguido_id', userId);
}
