import 'package:supabase_flutter/supabase_flutter.dart';

import '../../library/data/library_service.dart';

export '../../library/data/library_service.dart' show Json;

/// Uma conversa da pessoa, privada ou em grupo.
class Conversation {
  const Conversation(this.grupo, {this.lastMessage, this.unread = 0});

  final Json grupo;
  final Json? lastMessage;
  final int unread;

  String get id => grupo['id'] as String;
  bool get isDm => grupo['is_dm'] == true;
  String get name =>
      (isDm ? grupo['_dmPeerName'] : grupo['nome']) as String? ?? 'Conversa';
  String? get avatarUrl => grupo['_dmPeerAvatar'] as String?;

  /// Quem é a outra pessoa, em uma conversa privada.
  String? get peerId => grupo['_dmPeerId'] as String?;

  /// Quando algo aconteceu aqui pela última vez.
  String get activeAt =>
      (lastMessage?['criado_em'] ?? grupo['criado_em']) as String? ?? '';
}

/// Uma saga que a conversa lê ao mesmo tempo.
class SharedReading {
  const SharedReading({
    required this.saga,
    required this.capa,
    required this.proxima,
    required this.progresso,
  });

  final Json saga;
  final String? capa;

  /// Edição para a pessoa abrir agora; nula quando já leu todas.
  final Json? proxima;

  /// Uma linha por pessoa: `usuario_id`, `nome`, `capitulos_concluidos` e
  /// `total_capitulos`.
  final List<Json> progresso;
}

/// Conversas, grupos e pessoas do clube.
class ChatService {
  final _client = Supabase.instance.client;

  String get uid => _client.auth.currentUser?.id ?? '';

  /// As conversas da pessoa, da mais recente para a mais antiga, e os grupos
  /// abertos em que ainda não entrou.
  Future<({List<Conversation> minhas, List<Json> abertos})> load({
    bool withActivity = true,
  }) async {
    final (grupos, participacoes) = await (
      _client
          .from('chat_grupos')
          .select('*, sagas(*, capitulos(drive_file_id))')
          .limit(1, referencedTable: 'sagas.capitulos'),
      _client
          .from('chat_membros')
          .select('grupo_id, ultimo_acesso_em')
          .eq('usuario_id', uid),
    ).wait;
    final acesso = {
      for (final m in participacoes)
        m['grupo_id'] as String: m['ultimo_acesso_em'] as String?,
    };

    final meus = grupos.where((g) => acesso.containsKey(g['id'])).toList();
    final dms = meus.where((g) => g['is_dm'] == true).toList();
    if (dms.isNotEmpty) {
      final pares = await _client
          .from('chat_membros')
          .select('grupo_id, usuario_id, perfis(nome, avatar_url)')
          .inFilter('grupo_id', dms.map((g) => g['id']).toList())
          .neq('usuario_id', uid);
      final porGrupo = {for (final p in pares) p['grupo_id']: p};
      for (final g in dms) {
        final par = porGrupo[g['id']];
        final perfil = par?['perfis'] as Map?;
        g['_dmPeerId'] = par?['usuario_id'];
        g['_dmPeerName'] = perfil?['nome'] ?? 'Membro';
        g['_dmPeerAvatar'] = perfil?['avatar_url'];
      }
    }

    final minhas = await Future.wait([
      for (final g in meus)
        withActivity
            ? _withActivity(g, acesso[g['id']])
            : Future.value(Conversation(g)),
    ]);
    minhas.sort((a, b) => b.activeAt.compareTo(a.activeAt));
    return (
      minhas: minhas,
      abertos: grupos
          .where(
            (g) =>
                !acesso.containsKey(g['id']) &&
                g['privado'] != true &&
                g['is_dm'] != true,
          )
          .toList(),
    );
  }

  Future<Conversation> _withActivity(Json g, String? lastSeen) async {
    try {
      var novas = _client
          .from('chat_mensagens')
          .select('id')
          .eq('grupo_id', g['id'] as String)
          .neq('usuario_id', uid);
      if (lastSeen != null) novas = novas.gt('criado_em', lastSeen);
      final (ultimas, naoLidas) = await (
        _client
            .from('chat_mensagens')
            .select(
              'usuario_id, texto, saga_id, capitulo_id, criado_em, '
              'perfis(nome)',
            )
            .eq('grupo_id', g['id'] as String)
            .order('criado_em', ascending: false)
            .limit(1),
        novas.limit(99),
      ).wait;
      return Conversation(
        g,
        lastMessage: ultimas.firstOrNull,
        unread: naoLidas.length,
      );
    } catch (_) {
      // Uma conversa com falha não esconde as outras.
      return Conversation(g);
    }
  }

  /// Membros ativos, com quem se segue mutuamente primeiro. `_mutual` diz se
  /// os dois se seguem.
  Future<List<Json>> loadPeople() async {
    final (perfis, mutuos) = await (
      _client
          .from('perfis')
          .select('id, nome, avatar_url')
          .eq('ativo', true)
          .neq('id', uid)
          .order('nome', ascending: true),
      mutualIds(),
    ).wait;
    final lista = [
      for (final p in perfis) {...p, '_mutual': mutuos.contains(p['id'])},
    ];
    return [
      ...lista.where((p) => p['_mutual'] == true),
      ...lista.where((p) => p['_mutual'] != true),
    ];
  }

  Future<Set<String>> mutualIds() async {
    try {
      final (sigo, meSeguem) = await (
        _client.from('seguidores').select('seguido_id').eq('seguidor_id', uid),
        _client.from('seguidores').select('seguidor_id').eq('seguido_id', uid),
      ).wait;
      return sigo
          .map((r) => r['seguido_id'] as String)
          .toSet()
          .intersection(
            meSeguem.map((r) => r['seguidor_id'] as String).toSet(),
          );
    } catch (_) {
      return const {};
    }
  }

  /// Em quantas conversas há mensagens novas.
  Future<int> countUnread() async {
    if (uid.isEmpty) return 0;
    try {
      final participacoes = await _client
          .from('chat_membros')
          .select('grupo_id, ultimo_acesso_em')
          .eq('usuario_id', uid);
      final novas = await Future.wait([
        for (final m in participacoes)
          () async {
            var q = _client
                .from('chat_mensagens')
                .select('id')
                .eq('grupo_id', m['grupo_id'] as String)
                .neq('usuario_id', uid);
            final visto = m['ultimo_acesso_em'] as String?;
            if (visto != null) q = q.gt('criado_em', visto);
            return (await q.limit(1)).isNotEmpty;
          }(),
      ]);
      return novas.where((n) => n).length;
    } catch (_) {
      return 0;
    }
  }

  /// A conversa privada com [userId], criada na primeira vez.
  Future<Json> openDm(String userId, {String? name, String? avatarUrl}) async {
    final id = await _client.rpc<dynamic>(
      'obter_ou_criar_dm',
      params: {'p_outro_usuario_id': userId},
    ) as String;
    final grupo = await _client
        .from('chat_grupos')
        .select()
        .eq('id', id)
        .single();
    return {
      ...grupo,
      '_dmPeerId': userId,
      '_dmPeerName': name ?? 'Membro',
      '_dmPeerAvatar': avatarUrl,
    };
  }

  Future<void> join(String grupoId) => addMembers(grupoId, [uid]);

  Future<void> addMembers(String grupoId, List<String> ids) =>
      _client.from('chat_membros').insert([
        for (final id in ids)
          {'grupo_id': grupoId, 'usuario_id': id, 'papel': 'membro'},
      ]);

  Future<void> leave(String grupoId) => _client
      .from('chat_membros')
      .delete()
      .eq('grupo_id', grupoId)
      .eq('usuario_id', uid);

  Future<Json> createGroup({
    required String nome,
    required String descricao,
    required bool privado,
  }) => _client
      .from('chat_grupos')
      .insert({
        'nome': nome,
        'descricao': descricao.isEmpty ? null : descricao,
        'privado': privado,
        'criado_por': uid,
      })
      .select()
      .single();

  Future<List<Json>> loadMembers(String grupoId) => _client
      .from('chat_membros')
      .select('usuario_id, papel, ultimo_acesso_em, perfis(nome, avatar_url)')
      .eq('grupo_id', grupoId);

  Future<void> markRead(String grupoId) => _client
      .from('chat_membros')
      .update({'ultimo_acesso_em': DateTime.now().toUtc().toIso8601String()})
      .eq('grupo_id', grupoId)
      .eq('usuario_id', uid);

  Future<Json> send(
    String grupoId, {
    String? texto,
    String? sagaId,
    String? capituloId,
    String? replyToId,
  }) => _client
      .from('chat_mensagens')
      .insert({
        'grupo_id': grupoId,
        'usuario_id': uid,
        'texto': texto,
        'saga_id': sagaId,
        'capitulo_id': capituloId,
        'reply_to_id': replyToId,
      })
      .select()
      .single();

  Future<void> deleteMessage(String id) =>
      _client.from('chat_mensagens').delete().eq('id', id);

  /// As [limit] mensagens mais recentes, da mais nova para a mais antiga, ao
  /// vivo.
  Stream<List<Json>> watch(String grupoId, {required int limit}) => _client
      .from('chat_mensagens')
      .stream(primaryKey: ['id'])
      .eq('grupo_id', grupoId)
      .order('criado_em', ascending: false)
      .limit(limit);

  /// A saga da leitura conjunta, a edição em que a pessoa está e até onde cada
  /// um foi. Nulo quando não há leitura conjunta.
  Future<SharedReading?> loadSharedReading(String grupoId) async {
    final grupo = await _client
        .from('chat_grupos')
        .select('buddy_saga_id, sagas(*)')
        .eq('id', grupoId)
        .maybeSingle();
    if (grupo?['sagas'] is! Map) return null;
    final saga = Json.from(grupo!['sagas'] as Map);
    final sagaId = saga['id'] as String;
    final (progresso, edicoes, historico) = await (
      _client.rpc<dynamic>(
        'buddy_read_progresso',
        params: {'p_grupo_id': grupoId},
      ),
      LibraryService().loadChapters([sagaId]),
      _client
          .from('historico_leitura')
          .select(
            'pagina_atual, concluido, atualizado_em, '
            'capitulos!inner(*, sagas(*))',
          )
          .eq('usuario_id', uid)
          .eq('capitulos.saga_id', sagaId),
    ).wait;
    edicoes.sort((a, b) => (a['numero'] as num).compareTo(b['numero'] as num));
    final meu = buildProgress(historico, edicoes).firstOrNull;
    final proxima = meu == null ? edicoes.firstOrNull : meu.atual;
    return SharedReading(
      saga: saga,
      capa: edicoes.firstOrNull?['drive_file_id'] as String?,
      proxima: proxima == null ? null : {...proxima, 'sagas': saga},
      progresso: [
        for (final p in progresso as List<dynamic>) Json.from(p as Map),
      ],
    );
  }

  Future<void> setSharedReading(String grupoId, String? sagaId) =>
      _client.rpc<void>(
        'definir_buddy_saga',
        params: {'p_grupo_id': grupoId, 'p_saga_id': sagaId},
      );

  Future<void> shareWork(
    String grupoId, {
    required String sagaId,
    String? capituloId,
  }) => _client.from('chat_mensagens').insert({
    'grupo_id': grupoId,
    'usuario_id': uid,
    'saga_id': sagaId,
    'capitulo_id': capituloId,
  });
}
