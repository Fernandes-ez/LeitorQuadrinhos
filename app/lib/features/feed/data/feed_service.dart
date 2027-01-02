import 'package:supabase_flutter/supabase_flutter.dart';

import '../../library/data/library_service.dart' show Json;

import 'mentions.dart';

export '../../library/data/library_service.dart' show Json;
export 'mentions.dart' show Mention;

/// Um post do Feed com as reações do clube.
class FeedPost {
  FeedPost(
    this.data, {
    this.likes = 0,
    this.comments = 0,
    this.liked = false,
    this.minhaEdicao,
  });

  /// Troca quando o post é editado.
  Json data;
  int likes;
  int comments;
  bool liked;

  /// Até qual edição da saga citada a pessoa já leu, nos posts com spoiler.
  num? minhaEdicao;

  String get id => data['id'] as String;
  String get autorId => data['usuario_id'] as String;
  Json get _perfil => _map(data['perfis']) ?? const {};
  String get autor => (_perfil['nome'] as String?) ?? 'Membro';
  String? get avatarUrl => _perfil['avatar_url'] as String?;
  bool get autorAdmin => _perfil['is_admin'] == true;
  String get texto => (data['texto'] as String?) ?? '';
  String get tipo => (data['tipo'] as String?) ?? 'post';
  bool get spoiler => data['contem_spoiler'] == true;
  String? get criadoEm => data['criado_em'] as String?;
  bool get editado => data['editado_em'] != null;
  List<Mention> get marcas => Mention.parseAll(data['marcas']);
  Json? get saga => _map(data['sagas']);
  Json? get capitulo => _map(data['capitulos']);
  int? get pagina => (data['pagina'] as num?)?.toInt();

  static Json? _map(Object? v) => v is Map ? Json.from(v) : null;
}

/// Um comentário de um post, com as curtidas e as respostas.
class FeedComment {
  FeedComment(this.data, {this.likes = 0, this.liked = false});

  final Json data;
  int likes;
  bool liked;

  /// Da mais antiga à mais recente. Só os comentários que abrem conversa têm.
  final List<FeedComment> respostas = [];

  String get id => data['id'] as String;
  String get autorId => data['usuario_id'] as String;
  String get autor =>
      ((data['perfis'] as Map?)?['nome'] as String?) ?? 'Membro';
  String? get avatarUrl => (data['perfis'] as Map?)?['avatar_url'] as String?;
  bool get autorAdmin => (data['perfis'] as Map?)?['is_admin'] == true;
  String get texto => (data['texto'] as String?) ?? '';
  String? get criadoEm => data['criado_em'] as String?;
  late final List<Mention> marcas = Mention.parseAll(data['marcas']);
}

/// Monta as conversas de um post a partir das linhas do banco, em ordem de
/// data. [uid] é quem está vendo.
List<FeedComment> buildThreads(List<Json> rows, String uid) {
  final porId = <String, FeedComment>{};
  for (final r in rows) {
    final curtidas = (r['feed_comentarios_curtidas'] as List?) ?? const [];
    porId[r['id'] as String] = FeedComment(
      r,
      likes: curtidas.length,
      liked: curtidas.any((c) => (c as Map)['usuario_id'] == uid),
    );
  }
  final raizes = <FeedComment>[];
  for (final c in porId.values) {
    (porId[c.data['parent_id']]?.respostas ?? raizes).add(c);
  }
  return raizes;
}

class PollOption {
  const PollOption({required this.id, required this.saga, required this.votos});

  final String id;
  final Json saga;
  final int votos;
}

class Poll {
  const Poll({
    required this.id,
    required this.titulo,
    required this.opcoes,
    required this.meuVoto,
  });

  final String id;
  final String titulo;
  final List<PollOption> opcoes;
  final String? meuVoto;

  int get total => opcoes.fold(0, (sum, o) => sum + o.votos);
}

class FeedService {
  final _client = Supabase.instance.client;

  String get uid => _client.auth.currentUser?.id ?? '';

  static const _select =
      '*, perfis!feed_posts_usuario_id_fkey(nome, avatar_url, is_admin), '
      'sagas(*, capitulos(drive_file_id)), capitulos(*)';

  /// Os posts mais recentes do clube, de quem a pessoa segue ou de [autorId].
  Future<List<FeedPost>> loadPosts({
    bool soQuemSigo = false,
    String? autorId,
    int limit = 60,
  }) async {
    var query = _client.from('feed_posts').select(_select);
    if (autorId != null) {
      query = query.eq('usuario_id', autorId);
    } else if (soQuemSigo) {
      final sigo = await _client
          .from('seguidores')
          .select('seguido_id')
          .eq('seguidor_id', uid);
      query = query.inFilter('usuario_id', [
        for (final r in sigo) r['seguido_id'],
        uid,
      ]);
    }
    return _withReactions(
      await query.order('criado_em', ascending: false).limit(limit),
    );
  }

  Future<FeedPost?> loadPost(String id) async {
    final rows = await _client.from('feed_posts').select(_select).eq('id', id);
    return (await _withReactions(rows)).firstOrNull;
  }

  Future<List<FeedPost>> _withReactions(List<Json> rows) async {
    if (rows.isEmpty) return const [];
    final ids = rows.map((p) => p['id']).toList();
    final (curtidas, comentarios, edicoes) = await (
      _client
          .from('feed_curtidas')
          .select('post_id, usuario_id')
          .inFilter('post_id', ids),
      _client
          .from('feed_comentarios')
          .select('post_id')
          .inFilter('post_id', ids),
      _myEditions([
        for (final p in rows)
          if (p['contem_spoiler'] == true && p['saga_id'] != null)
            p['saga_id'] as String,
      ]),
    ).wait;
    return [
      for (final p in rows)
        FeedPost(
          p,
          likes: curtidas.where((c) => c['post_id'] == p['id']).length,
          comments: comentarios.where((c) => c['post_id'] == p['id']).length,
          liked: curtidas.any(
            (c) => c['post_id'] == p['id'] && c['usuario_id'] == uid,
          ),
          minhaEdicao: edicoes[p['saga_id']],
        ),
    ];
  }

  Future<Map<String, num>> _myEditions(List<String> sagaIds) async {
    if (sagaIds.isEmpty) return const {};
    try {
      final rows = await _client
          .from('historico_leitura')
          .select('capitulos!inner(saga_id, numero)')
          .eq('usuario_id', uid)
          .inFilter('capitulos.saga_id', sagaIds.toSet().toList());
      final maior = <String, num>{};
      for (final r in rows) {
        final cap = r['capitulos'] as Map;
        final sagaId = cap['saga_id'] as String;
        final numero = cap['numero'] as num;
        if (numero > (maior[sagaId] ?? -1)) maior[sagaId] = numero;
      }
      return maior;
    } catch (_) {
      // Só complementa o aviso de spoiler.
      return const {};
    }
  }

  Future<void> setLiked(String postId, {required bool liked}) => liked
      ? _client.from('feed_curtidas').insert({
          'usuario_id': uid,
          'post_id': postId,
        })
      : _client
            .from('feed_curtidas')
            .delete()
            .eq('usuario_id', uid)
            .eq('post_id', postId);

  /// As conversas do post, da mais antiga à mais recente.
  Future<List<FeedComment>> loadComments(String postId) async => buildThreads(
    await _client
        .from('feed_comentarios')
        .select(
          'id, usuario_id, parent_id, texto, marcas, criado_em, '
          'perfis!feed_comentarios_usuario_id_fkey(nome, avatar_url, is_admin), '
          'feed_comentarios_curtidas(usuario_id)',
        )
        .eq('post_id', postId)
        .order('criado_em', ascending: true),
    uid,
  );

  /// Comenta em [postId] ou responde ao comentário [respostaA].
  Future<void> addComment(
    String postId,
    String texto, {
    List<Mention> marcas = const [],
    String? respostaA,
  }) => _client.from('feed_comentarios').insert({
    'post_id': postId,
    'usuario_id': uid,
    'texto': texto,
    'marcas': [for (final m in marcas) m.toJson()],
    'resposta_a': respostaA,
  });

  Future<void> setCommentLiked(String id, {required bool liked}) => liked
      ? _client.from('feed_comentarios_curtidas').insert({
          'usuario_id': uid,
          'comentario_id': id,
        })
      : _client
            .from('feed_comentarios_curtidas')
            .delete()
            .eq('usuario_id', uid)
            .eq('comentario_id', id);

  Future<void> deleteComment(String id) =>
      _client.from('feed_comentarios').delete().eq('id', id);

  Future<void> publish({
    required String texto,
    String? sagaId,
    String? capituloId,
    bool spoiler = false,
    List<Mention> marcas = const [],
  }) => _client.from('feed_posts').insert({
    'usuario_id': uid,
    'tipo': 'post',
    'texto': texto,
    'saga_id': sagaId,
    'capitulo_id': capituloId,
    'contem_spoiler': spoiler,
    'marcas': [for (final m in marcas) m.toJson()],
  });

  /// Grava a edição de [post] e o atualiza com o que ficou no banco.
  Future<void> updatePost(
    FeedPost post, {
    required String texto,
    required String? sagaId,
    required String? capituloId,
    required bool spoiler,
    required List<Mention> marcas,
  }) async {
    final row = await _client
        .from('feed_posts')
        .update({
          'texto': texto,
          'saga_id': sagaId,
          'capitulo_id': capituloId,
          'contem_spoiler': spoiler,
          'marcas': [for (final m in marcas) m.toJson()],
        })
        .eq('id', post.id)
        .select(_select)
        .single();
    post.minhaEdicao = spoiler && sagaId != null
        ? (await _myEditions([sagaId]))[sagaId]
        : null;
    post.data = row;
  }

  Future<void> deletePost(String id) =>
      _client.from('feed_posts').delete().eq('id', id);

  Future<Poll?> loadPoll() async {
    final poll = await _client
        .from('enquetes_semana')
        .select(
          'id, titulo, enquetes_opcoes(id, '
          'sagas(*, capitulos(drive_file_id)))',
        )
        .eq('ativa', true)
        .order('criado_em', ascending: false)
        .limit(1)
        .maybeSingle();
    if (poll == null) return null;
    final votos = await _client
        .from('enquetes_votos')
        .select('opcao_id, usuario_id')
        .eq('enquete_id', poll['id'] as String);
    final opcoes = [
      for (final o in (poll['enquetes_opcoes'] as List<dynamic>?) ?? const [])
        if ((o as Map)['sagas'] is Map)
          PollOption(
            id: o['id'] as String,
            saga: Json.from(o['sagas'] as Map),
            votos: votos.where((v) => v['opcao_id'] == o['id']).length,
          ),
    ];
    if (opcoes.isEmpty) return null;
    return Poll(
      id: poll['id'] as String,
      titulo: (poll['titulo'] as String?) ?? 'O que lemos na próxima semana?',
      opcoes: opcoes,
      meuVoto:
          votos.where((v) => v['usuario_id'] == uid).firstOrNull?['opcao_id']
              as String?,
    );
  }

  /// Vota em [opcaoId]; nulo tira o voto.
  Future<void> vote(String enqueteId, String? opcaoId) => opcaoId == null
      ? _client
            .from('enquetes_votos')
            .delete()
            .eq('enquete_id', enqueteId)
            .eq('usuario_id', uid)
      : _client.from('enquetes_votos').upsert({
          'enquete_id': enqueteId,
          'usuario_id': uid,
          'opcao_id': opcaoId,
        }, onConflict: 'enquete_id,usuario_id');

  Future<List<Json>> loadRanking() async {
    final rows = await _client.rpc<dynamic>('ranking_mensal_clube');
    return (rows as List<dynamic>).map((e) => Json.from(e as Map)).toList();
  }
}
