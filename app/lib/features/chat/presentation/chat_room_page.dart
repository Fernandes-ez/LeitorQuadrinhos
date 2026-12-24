import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/smart_cover.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../catalog/presentation/saga_detail_page.dart';
import '../../reader/presentation/reader_page.dart';
import '../../profile/presentation/public_profile_page.dart';
import 'chat_groups_page.dart';

/// Sala de chat em grupo estilo WhatsApp com swipe-to-reply e cards de sagas/capítulos.
class ChatRoomPage extends StatefulWidget {
  const ChatRoomPage({
    super.key,
    required this.grupo,
  });

  final Map<String, dynamic> grupo;

  @override
  State<ChatRoomPage> createState() => _ChatRoomPageState();
}

class _ChatRoomPageState extends State<ChatRoomPage> {
  final _client = Supabase.instance.client;
  final _textController = TextEditingController();
  final _scrollController = ScrollController();

  final Map<String, String> _userNames = {};
  final Map<String, Map<String, dynamic>> _sagasCache = {};
  final Map<String, Map<String, dynamic>> _capitulosCache = {};
  final Set<String> _fetchingIds = {};

  Map<String, dynamic>? _replyingTo;
  bool _sending = false;
  bool _isGroupAdmin = false;

  String? _buddySagaId;
  Map<String, dynamic>? _buddySaga;
  List<Map<String, dynamic>> _buddyProgress = const [];

  String get _grupoId => widget.grupo['id'] as String;
  String get _currentUserId => _client.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    _buddySagaId = widget.grupo['buddy_saga_id'] as String?;
    _markReadAndLoad();
  }

  Future<void> _markReadAndLoad() async {
    _markAsRead();
    _loadGroupRole();
    _loadBuddyRead();
  }

  Future<void> _loadBuddyRead() async {
    try {
      final grp = await _client
          .from('chat_grupos')
          .select('buddy_saga_id, sagas(*, capitulos(drive_file_id))')
          .eq('id', _grupoId)
          .maybeSingle();
      if (!mounted) return;
      final sid = grp?['buddy_saga_id'] as String?;
      if (sid == null) {
        setState(() {
          _buddySagaId = null;
          _buddySaga = null;
          _buddyProgress = const [];
        });
        return;
      }
      final prog = await _client.rpc(
        'buddy_read_progresso',
        params: {'p_grupo_id': _grupoId},
      );
      if (!mounted) return;
      setState(() {
        _buddySagaId = sid;
        _buddySaga = grp?['sagas'] is Map
            ? Map<String, dynamic>.from(grp!['sagas'] as Map)
            : null;
        _buddyProgress = (prog as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      });
    } catch (_) {}
  }

  Future<void> _pickBuddySaga() async {
    final sagasRaw = await _client
        .from('sagas')
        .select('id, titulo')
        .order('titulo', ascending: true)
        .limit(200);
    if (!mounted) return;
    final sagas = (sagasRaw as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final picked = await showModalBottomSheet<String?>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Buddy Read • Leitura Conjunta',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
            if (_buddySagaId != null)
              ListTile(
                leading: const Icon(Icons.link_off_rounded),
                title: const Text('Desvincular saga atual'),
                onTap: () => Navigator.pop(ctx, ''),
              ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: sagas.length,
                itemBuilder: (_, i) {
                  final s = sagas[i];
                  return ListTile(
                    leading: const Icon(Icons.menu_book_rounded),
                    title: Text((s['titulo'] as String?) ?? 'Saga'),
                    onTap: () => Navigator.pop(ctx, s['id'] as String),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await _client.rpc('definir_buddy_saga', params: {
      'p_grupo_id': _grupoId,
      'p_saga_id': picked.isEmpty ? null : picked,
    });
    _loadBuddyRead();
  }

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadGroupRole() async {
    if (_currentUserId.isEmpty) return;
    try {
      final row = await _client
          .from('chat_membros')
          .select('papel')
          .eq('grupo_id', _grupoId)
          .eq('usuario_id', _currentUserId)
          .maybeSingle();
      if (mounted && row?['papel'] == 'admin') {
        setState(() => _isGroupAdmin = true);
      }
    } catch (_) {}
  }

  Future<void> _markAsRead() async {
    if (_currentUserId.isEmpty) return;
    try {
      await _client
          .from('chat_membros')
          .update({'ultimo_acesso_em': DateTime.now().toUtc().toIso8601String()})
          .eq('grupo_id', _grupoId)
          .eq('usuario_id', _currentUserId);
    } catch (_) {}
  }

  void _hydrateMetadata(List<Map<String, dynamic>> messages) {
    final missingUsers = <String>{};
    final missingSagas = <String>{};
    final missingCaps = <String>{};

    for (final m in messages) {
      final uid = m['usuario_id'] as String?;
      if (uid != null &&
          !_userNames.containsKey(uid) &&
          !_fetchingIds.contains('u_$uid')) {
        missingUsers.add(uid);
      }
      final sid = m['saga_id'] as String?;
      if (sid != null &&
          !_sagasCache.containsKey(sid) &&
          !_fetchingIds.contains('s_$sid')) {
        missingSagas.add(sid);
      }
      final cid = m['capitulo_id'] as String?;
      if (cid != null &&
          !_capitulosCache.containsKey(cid) &&
          !_fetchingIds.contains('c_$cid')) {
        missingCaps.add(cid);
      }
    }

    if (missingUsers.isEmpty && missingSagas.isEmpty && missingCaps.isEmpty) {
      return;
    }

    for (final id in missingUsers) {
      _fetchingIds.add('u_$id');
    }
    for (final id in missingSagas) {
      _fetchingIds.add('s_$id');
    }
    for (final id in missingCaps) {
      _fetchingIds.add('c_$id');
    }

    Future(() async {
      var changed = false;
      if (missingUsers.isNotEmpty) {
        final rows = await _client
            .from('perfis')
            .select('id, nome')
            .inFilter('id', missingUsers.toList());
        for (final r in rows as List<dynamic>) {
          final map = r as Map;
          _userNames[map['id'] as String] =
              (map['nome'] as String?) ?? 'Membro';
          changed = true;
        }
      }
      if (missingSagas.isNotEmpty) {
        final rows = await _client
            .from('sagas')
            .select('*, capitulos(drive_file_id)')
            .inFilter('id', missingSagas.toList());
        for (final r in rows as List<dynamic>) {
          final map = Map<String, dynamic>.from(r as Map);
          _sagasCache[map['id'] as String] = map;
          changed = true;
        }
      }
      if (missingCaps.isNotEmpty) {
        final rows = await _client
            .from('capitulos')
            .select('*, sagas(*, capitulos(drive_file_id))')
            .inFilter('id', missingCaps.toList());
        for (final r in rows as List<dynamic>) {
          final map = Map<String, dynamic>.from(r as Map);
          _capitulosCache[map['id'] as String] = map;
          changed = true;
        }
      }
      if (changed && mounted) setState(() {});
    });
  }

  Future<void> _sendMessage({
    String? sagaId,
    String? capituloId,
  }) async {
    final text = _textController.text.trim();
    if (text.isEmpty && sagaId == null && capituloId == null) return;
    if (_sending || _currentUserId.isEmpty) return;

    setState(() => _sending = true);
    final replyId = _replyingTo?['id'] as String?;

    try {
      await _client.from('chat_mensagens').insert({
        'grupo_id': _grupoId,
        'usuario_id': _currentUserId,
        'texto': text.isEmpty ? null : text,
        'saga_id': sagaId,
        'capitulo_id': capituloId,
        'reply_to_id': replyId,
      });
      _textController.clear();
      if (mounted) {
        setState(() => _replyingTo = null);
        if (_scrollController.hasClients) _scrollController.jumpTo(0);
      }
      _markAsRead();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao enviar: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _deleteMessage(String msgId) async {
    try {
      await _client.from('chat_mensagens').delete().eq('id', msgId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não foi possível apagar: $e')),
        );
      }
    }
  }

  Future<void> _showShareCatalogSheet() async {
    final searchCtrl = TextEditingController();
    List<Map<String, dynamic>> sagas = const [];
    var loading = true;

    Future<List<Map<String, dynamic>>> fetchSagas(String query) async {
      var q = _client.from('sagas').select('id, titulo, autor, capa_drive_id');
      if (query.trim().isNotEmpty) {
        q = q.ilike('titulo', '%${query.trim()}%');
      }
      final rows = await q.order('titulo', ascending: true).limit(20);
      return (rows as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          if (loading) {
            fetchSagas('').then((list) {
              if (ctx.mounted) {
                setSheetState(() {
                  sagas = list;
                  loading = false;
                });
              }
            });
          }
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.7,
            maxChildSize: 0.9,
            builder: (_, scrollCtrl) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: TextField(
                    controller: searchCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Buscar saga para indicar...',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                    onChanged: (val) async {
                      final list = await fetchSagas(val);
                      if (ctx.mounted) {
                        setSheetState(() => sagas = list);
                      }
                    },
                  ),
                ),
                Expanded(
                  child: loading
                      ? const Center(child: CircularProgressIndicator())
                      : ListView.builder(
                          controller: scrollCtrl,
                          itemCount: sagas.length,
                          itemBuilder: (_, i) {
                            final s = sagas[i];
                            return ListTile(
                              leading: SizedBox(
                                width: 38,
                                height: 54,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: SmartCover(
                                    imageDriveId: s['capa_drive_id'] as String?,
                                  ),
                                ),
                              ),
                              title: Text((s['titulo'] as String?) ?? 'Saga'),
                              subtitle: Text((s['autor'] as String?) ?? ''),
                              trailing: TextButton(
                                onPressed: () {
                                  Navigator.of(ctx).pop();
                                  _sendMessage(sagaId: s['id'] as String);
                                },
                                child: const Text('Enviar'),
                              ),
                              onTap: () async {
                                Navigator.of(ctx).pop();
                                await _pickChapterOrSendSaga(s);
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
    searchCtrl.dispose();
  }

  Future<void> _pickChapterOrSendSaga(Map<String, dynamic> saga) async {
    final rows = await _client
        .from('capitulos')
        .select('id, numero, titulo')
        .eq('saga_id', saga['id'] as String)
        .order('numero', ascending: true);
    final caps = (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.menu_book_rounded),
              title: Text('Indicar a saga "${saga['titulo']}"'),
              onTap: () {
                Navigator.of(ctx).pop();
                _sendMessage(sagaId: saga['id'] as String);
              },
            ),
            if (caps.isNotEmpty) ...[
              const Divider(height: 1),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: caps.length,
                  itemBuilder: (_, i) {
                    final c = caps[i];
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.bookmark_outline_rounded),
                      title: Text(
                        'Capítulo #${c['numero']}'
                        '${(c['titulo'] as String?)?.isNotEmpty == true ? ' • ${c['titulo']}' : ''}',
                      ),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _sendMessage(
                          sagaId: saga['id'] as String,
                          capituloId: c['id'] as String,
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _showMembersSheet() async {
    final rows = await _client
        .from('chat_membros')
        .select('usuario_id, papel, perfis(id, nome)')
        .eq('grupo_id', _grupoId);
    final members = (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Membros (${members.length})',
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _showAddMemberDialog(
                        members
                            .map((m) => m['usuario_id'] as String)
                            .toSet(),
                      );
                    },
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                    label: Text(_isGroupAdmin ? 'Adicionar' : 'Add mútuos'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: members.length,
                  itemBuilder: (_, i) {
                    final m = members[i];
                    final perfil = m['perfis'] as Map<String, dynamic>?;
                    final uid = m['usuario_id'] as String;
                    final nome = (perfil?['nome'] as String?) ?? 'Membro';
                    final isAdmin = m['papel'] == 'admin';
                    return ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        radius: 16,
                        child: Text(
                          nome.isNotEmpty ? nome[0].toUpperCase() : 'M',
                        ),
                      ),
                      title: Text('$nome${isAdmin ? ' (Admin)' : ''}'),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PublicProfilePage(
                              userId: uid,
                              initialName: nome,
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  final ok = await confirmAction(
                    context,
                    title: 'Sair do grupo?',
                    message: 'Você deixa de receber as mensagens deste grupo.',
                    confirmLabel: 'Sair',
                  );
                  if (!ok) return;
                  await _client
                      .from('chat_membros')
                      .delete()
                      .eq('grupo_id', _grupoId)
                      .eq('usuario_id', _currentUserId);
                  if (mounted) Navigator.of(context).pop();
                },
                icon: const Icon(Icons.exit_to_app_rounded),
                label: const Text('Sair do grupo'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAddMemberDialog(Set<String> existingIds) async {
    final results = await Future.wait<dynamic>([
      _client
          .from('perfis')
          .select('id, nome')
          .eq('ativo', true)
          .order('nome', ascending: true),
      ChatGroupsPage.fetchMutualFollowerIds(),
    ]);
    final mutuals = results[1] as Set<String>;
    final candidates = (results[0] as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .where((p) {
          final id = p['id'] as String;
          if (existingIds.contains(id)) return false;
          return _isGroupAdmin || mutuals.contains(id);
        })
        .toList();
    candidates.sort((a, b) {
      final am = mutuals.contains(a['id']) ? 0 : 1;
      final bm = mutuals.contains(b['id']) ? 0 : 1;
      if (am != bm) return am.compareTo(bm);
      return ((a['nome'] as String?) ?? '')
          .compareTo((b['nome'] as String?) ?? '');
    });
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          _isGroupAdmin
              ? 'Adicionar ao grupo'
              : 'Adicionar amigos mútuos',
        ),
        content: candidates.isEmpty
            ? Text(
                _isGroupAdmin
                    ? 'Todos os membros ativos já estão neste grupo.'
                    : 'Nenhum amigo mútuo disponível para adicionar.',
              )
            : SizedBox(
                width: 320,
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: candidates.length,
                  itemBuilder: (_, i) {
                    final p = candidates[i];
                    final isMutual = mutuals.contains(p['id']);
                    return ListTile(
                      title: Text((p['nome'] as String?) ?? 'Membro'),
                      subtitle: isMutual
                          ? const Text(
                              'Seguem mutuamente',
                              style: TextStyle(fontSize: 11),
                            )
                          : null,
                      trailing: const Icon(Icons.add_rounded),
                      onTap: () async {
                        await _client.from('chat_membros').insert({
                          'grupo_id': _grupoId,
                          'usuario_id': p['id'],
                          'papel': 'membro',
                        });
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('${p['nome']} adicionado!'),
                            ),
                          );
                        }
                      },
                    );
                  },
                ),
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  String _formatTime(String? iso) {
    final dt = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String _replySnippet(Map<String, dynamic> msg) {
    final texto = (msg['texto'] as String?) ?? '';
    if (texto.isNotEmpty) return texto;
    final cid = msg['capitulo_id'] as String?;
    if (cid != null) {
      final cap = _capitulosCache[cid];
      return cap != null ? 'Capítulo #${cap['numero']}' : 'Capítulo indicado';
    }
    final sid = msg['saga_id'] as String?;
    if (sid != null) {
      final saga = _sagasCache[sid];
      return (saga?['titulo'] as String?) ?? 'Saga indicada';
    }
    return 'Mensagem';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDm = widget.grupo['is_dm'] == true;
    final dmPeerId = widget.grupo['_dmPeerId'] as String?;
    final dmPeerName = widget.grupo['_dmPeerName'] as String?;
    final nomeGrupo = isDm
        ? (dmPeerName ?? 'Conversa privada')
        : ((widget.grupo['nome'] as String?) ?? 'Grupo');

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: (isDm && dmPeerId != null)
              ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => PublicProfilePage(
                        userId: dmPeerId,
                        initialName: dmPeerName,
                      ),
                    ),
                  )
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(nomeGrupo, overflow: TextOverflow.ellipsis),
              Text(
                isDm
                    ? 'Conversa privada'
                    : (widget.grupo['privado'] == true
                        ? 'Grupo privado'
                        : 'Grupo público'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Leitura Conjunta (Buddy Read)',
            icon: Icon(
              Icons.menu_book_rounded,
              color: _buddySagaId != null ? theme.colorScheme.primary : null,
            ),
            onPressed: _pickBuddySaga,
          ),
          if (!isDm)
            IconButton(
              tooltip: 'Membros do grupo',
              icon: const Icon(Icons.group_outlined),
              onPressed: _showMembersSheet,
            ),
        ],
      ),
      body: Column(
        children: [
          if (_buddySaga != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: const BoxDecoration(
                color: AppTheme.surfaceCard,
                border: Border(
                  bottom: BorderSide(color: AppTheme.borderHairline),
                ),
              ),
              child: InkWell(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SagaDetailPage(saga: _buddySaga!),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.menu_book_rounded,
                            size: 16, color: theme.colorScheme.primary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Buddy Read: ${(_buddySaga!['titulo'] as String?) ?? 'Saga'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded, size: 18),
                      ],
                    ),
                    if (_buddyProgress.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        children: _buddyProgress.map((p) {
                          final done =
                              (p['capitulos_concluidos'] as num?)?.toInt() ?? 0;
                          final total =
                              (p['total_capitulos'] as num?)?.toInt() ?? 0;
                          return Text(
                            '${p['nome']}: $done/$total',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.textMuted,
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _client
                  .from('chat_mensagens')
                  .stream(primaryKey: ['id'])
                  .eq('grupo_id', _grupoId)
                  .order('criado_em', ascending: true),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final messages = snapshot.data ?? const [];
                if (messages.isEmpty) {
                  return const Center(
                    child: Text(
                      'Nenhuma mensagem ainda.\nArraste qualquer mensagem para o lado para responder!',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textMuted),
                    ),
                  );
                }

                _hydrateMetadata(messages);
                final byId = <String, Map<String, dynamic>>{
                  for (final m in messages) m['id'] as String: m,
                };

                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _markAsRead();
                  if (_scrollController.hasClients) {
                    final pos = _scrollController.position;
                    if (pos.pixels > 0 && pos.pixels < 180) {
                      _scrollController.jumpTo(0);
                    }
                  }
                });

                return ListView.builder(
                  controller: _scrollController,
                  // Ancorada embaixo: abre sempre na mensagem mais recente.
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final msg = messages[messages.length - 1 - index];
                    final uid = msg['usuario_id'] as String? ?? '';
                    final isMine = uid == _currentUserId;
                    final senderName = _userNames[uid] ?? 'Membro';
                    final replyId = msg['reply_to_id'] as String?;
                    final quoted = replyId != null ? byId[replyId] : null;
                    final sagaId = msg['saga_id'] as String?;
                    final capId = msg['capitulo_id'] as String?;
                    final saga = sagaId != null ? _sagasCache[sagaId] : null;
                    final cap = capId != null ? _capitulosCache[capId] : null;

                    return _SwipeToReply(
                      key: ValueKey(msg['id']),
                      onReply: () => setState(() => _replyingTo = msg),
                      child: GestureDetector(
                        onLongPress: (isMine || _isGroupAdmin)
                            ? () => showModalBottomSheet<void>(
                                  context: context,
                                  builder: (ctx) => SafeArea(
                                    top: false,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        ListTile(
                                          leading: const Icon(Icons.reply_rounded),
                                          title: const Text('Responder'),
                                          onTap: () {
                                            Navigator.of(ctx).pop();
                                            setState(() => _replyingTo = msg);
                                          },
                                        ),
                                        ListTile(
                                          leading: const Icon(
                                            Icons.delete_outline_rounded,
                                            color: Colors.redAccent,
                                          ),
                                          title: const Text('Apagar mensagem'),
                                          onTap: () {
                                            Navigator.of(ctx).pop();
                                            _deleteMessage(msg['id'] as String);
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                            : null,
                        child: Align(
                          alignment: isMine
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Container(
                            constraints: BoxConstraints(
                              maxWidth: MediaQuery.sizeOf(context).width * 0.78,
                            ),
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isMine
                                  ? theme.colorScheme.primary
                                      .withValues(alpha: 0.18)
                                  : AppTheme.surfaceCard,
                              borderRadius: BorderRadius.only(
                                topLeft: const Radius.circular(14),
                                topRight: const Radius.circular(14),
                                bottomLeft: Radius.circular(isMine ? 14 : 4),
                                bottomRight: Radius.circular(isMine ? 4 : 14),
                              ),
                              border: Border.all(
                                color: isMine
                                    ? theme.colorScheme.primary
                                        .withValues(alpha: 0.35)
                                    : AppTheme.borderHairline,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (!isMine)
                                  GestureDetector(
                                    onTap: () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => PublicProfilePage(
                                          userId: uid,
                                          initialName: senderName,
                                        ),
                                      ),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: Text(
                                        senderName,
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                          color: theme.colorScheme.primary,
                                        ),
                                      ),
                                    ),
                                  ),
                                if (quoted != null)
                                  Container(
                                    width: double.infinity,
                                    margin: const EdgeInsets.only(bottom: 6),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.25),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border(
                                        left: BorderSide(
                                          color: theme.colorScheme.primary,
                                          width: 3,
                                        ),
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _userNames[quoted['usuario_id']] ??
                                              'Membro',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: theme.colorScheme.primary,
                                          ),
                                        ),
                                        Text(
                                          _replySnippet(quoted),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: AppTheme.textMuted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                if (saga != null || cap != null)
                                  _SharedWorkCard(
                                    saga: saga ??
                                        (cap?['sagas'] as Map<String, dynamic>?),
                                    capitulo: cap,
                                    pagina: (msg['pagina'] as num?)?.toInt(),
                                  ),
                                if ((msg['texto'] as String?)?.isNotEmpty ==
                                    true)
                                  Text(
                                    msg['texto'] as String,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                const SizedBox(height: 3),
                                Align(
                                  alignment: Alignment.bottomRight,
                                  child: Text(
                                    _formatTime(msg['criado_em'] as String?),
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: AppTheme.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          if (_replyingTo != null)
            Container(
              padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
              decoration: const BoxDecoration(
                color: AppTheme.surfaceCard,
                border: Border(top: BorderSide(color: AppTheme.borderHairline)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 34,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Respondendo a ${_userNames[_replyingTo!['usuario_id']] ?? 'Membro'}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        Text(
                          _replySnippet(_replyingTo!),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => setState(() => _replyingTo = null),
                  ),
                ],
              ),
            ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              decoration: const BoxDecoration(
                color: AppTheme.bgInk,
                border: Border(top: BorderSide(color: AppTheme.borderHairline)),
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Indicar saga ou capítulo',
                    icon: const Icon(Icons.add_circle_outline_rounded),
                    onPressed: _showShareCatalogSheet,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendMessage(),
                      decoration: const InputDecoration(
                        hintText: 'Mensagem...',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filled(
                    onPressed: _sending ? null : () => _sendMessage(),
                    icon: const Icon(Icons.send_rounded, size: 20),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Wrapper que permite arrastar a mensagem para a direita para responder (estilo WhatsApp).
class _SwipeToReply extends StatefulWidget {
  const _SwipeToReply({
    super.key,
    required this.child,
    required this.onReply,
  });

  final Widget child;
  final VoidCallback onReply;

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  double _dragX = 0;
  bool _triggered = false;
  static const _threshold = 52.0;
  static const _maxDrag = 76.0;

  @override
  Widget build(BuildContext context) {
    final progress = (_dragX / _threshold).clamp(0.0, 1.0);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (details) {
        if (details.delta.dx > 0 || _dragX > 0) {
          final next = (_dragX + details.delta.dx).clamp(0.0, _maxDrag);
          if (!_triggered && next >= _threshold) {
            _triggered = true;
            HapticFeedback.lightImpact();
          }
          setState(() => _dragX = next);
        }
      },
      onHorizontalDragEnd: (_) {
        if (_triggered) {
          widget.onReply();
        }
        setState(() {
          _dragX = 0;
          _triggered = false;
        });
      },
      onHorizontalDragCancel: () {
        setState(() {
          _dragX = 0;
          _triggered = false;
        });
      },
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (_dragX > 4)
            Positioned(
              left: 6,
              child: Opacity(
                opacity: progress,
                child: Transform.scale(
                  scale: 0.6 + (0.4 * progress),
                  child: CircleAvatar(
                    radius: 15,
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.2),
                    child: Icon(
                      Icons.reply_rounded,
                      size: 17,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ),
            ),
          AnimatedContainer(
            duration:
                _dragX == 0 ? const Duration(milliseconds: 180) : Duration.zero,
            curve: Curves.easeOut,
            transform: Matrix4.translationValues(_dragX, 0, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

class _SharedWorkCard extends StatelessWidget {
  const _SharedWorkCard({
    required this.saga,
    this.capitulo,
    this.pagina,
  });

  final Map<String, dynamic>? saga;
  final Map<String, dynamic>? capitulo;
  final int? pagina;

  @override
  Widget build(BuildContext context) {
    if (saga == null) return const SizedBox.shrink();
    final titulo = (saga!['titulo'] as String?) ?? 'Saga';
    final subtitulo = capitulo != null
        ? (pagina != null
            ? 'Capítulo #${capitulo!['numero']} • Pág. $pagina'
            : 'Capítulo #${capitulo!['numero']}')
        : ((saga!['autor'] as String?) ?? 'Abrir saga');

    return InkWell(
      onTap: () {
        if (capitulo != null && pagina != null) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ReaderPage(
                capitulo: capitulo!,
                initialPage: pagina,
              ),
            ),
          );
          return;
        }
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => SagaDetailPage(saga: saga!)),
        );
      },
      borderRadius: BorderRadius.circular(10),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTheme.borderHairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 38,
              height: 54,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SmartCover(
                  imageDriveId: saga!['capa_drive_id'] as String?,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titulo,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitulo,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right_rounded, size: 18),
          ],
        ),
      ),
    );
  }
}
