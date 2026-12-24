import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../profile/presentation/public_profile_page.dart';

/// Muro de comentários social: respostas, curtidas, spoiler por terceiros e perfil.
Future<void> showChapterCommentsSheet(
  BuildContext context, {
  required String capituloId,
  required String capituloTitulo,
  bool allowSpoilers = true,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceCard,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _ChapterCommentsSheet(
      capituloId: capituloId,
      capituloTitulo: capituloTitulo,
      allowSpoilers: allowSpoilers,
    ),
  );
}

class _ChapterCommentsSheet extends StatefulWidget {
  const _ChapterCommentsSheet({
    required this.capituloId,
    required this.capituloTitulo,
    this.allowSpoilers = true,
  });

  final String capituloId;
  final String capituloTitulo;
  final bool allowSpoilers;

  @override
  State<_ChapterCommentsSheet> createState() => _ChapterCommentsSheetState();
}

class _ChapterCommentsSheetState extends State<_ChapterCommentsSheet> {
  final _client = Supabase.instance.client;
  final _textController = TextEditingController();
  late Future<List<Map<String, dynamic>>> _commentsFuture;
  final Set<String> _revealedIds = {};
  Map<String, int> _likeCounts = {};
  Set<String> _likedByMe = {};
  String? _replyToId;
  String? _replyToAuthor;
  bool _hasSpoiler = false;
  bool _sending = false;
  bool _revealedChapter = false;

  @override
  void initState() {
    super.initState();
    _revealedChapter = widget.allowSpoilers;
    _commentsFuture = _loadComments();
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadComments() async {
    final rows = await _client
        .from('comentarios')
        .select(
          'id, usuario_id, parent_id, texto, contem_spoiler, criado_em, perfis!comentarios_usuario_id_fkey(nome)',
        )
        .eq('capitulo_id', widget.capituloId)
        .order('criado_em', ascending: true);

    final list = (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final ids = list.map((c) => c['id'] as String).toList();
    if (ids.isNotEmpty) {
      try {
        final likesRows = await _client
            .from('comentarios_curtidas')
            .select('comentario_id, usuario_id')
            .inFilter('comentario_id', ids);
        final counts = <String, int>{};
        final mine = <String>{};
        final me = _client.auth.currentUser?.id;
        for (final r in likesRows as List<dynamic>) {
          final m = r as Map;
          final cid = m['comentario_id'] as String;
          counts[cid] = (counts[cid] ?? 0) + 1;
          if (me != null && m['usuario_id'] == me) mine.add(cid);
        }
        if (mounted) {
          setState(() {
            _likeCounts = counts;
            _likedByMe = mine;
          });
        }
      } catch (_) {}
    }

    return list;
  }

  Future<void> _sendComment() async {
    final text = _textController.text.trim();
    final userId = _client.auth.currentUser?.id;
    if (text.isEmpty || userId == null || _sending) return;

    setState(() => _sending = true);
    try {
      await _client.from('comentarios').insert({
        'usuario_id': userId,
        'capitulo_id': widget.capituloId,
        'parent_id': _replyToId,
        'texto': text,
        'contem_spoiler': _hasSpoiler,
      });
      _textController.clear();
      if (mounted) {
        setState(() {
          _hasSpoiler = false;
          _replyToId = null;
          _replyToAuthor = null;
          _commentsFuture = _loadComments();
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleLike(String commentId) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    final already = _likedByMe.contains(commentId);

    setState(() {
      if (already) {
        _likedByMe.remove(commentId);
        _likeCounts[commentId] = ((_likeCounts[commentId] ?? 1) - 1).clamp(0, 99999);
      } else {
        _likedByMe.add(commentId);
        _likeCounts[commentId] = (_likeCounts[commentId] ?? 0) + 1;
      }
    });

    try {
      if (already) {
        await _client
            .from('comentarios_curtidas')
            .delete()
            .eq('usuario_id', userId)
            .eq('comentario_id', commentId);
      } else {
        await _client.from('comentarios_curtidas').insert({
          'usuario_id': userId,
          'comentario_id': commentId,
        });
      }
    } catch (_) {
      if (mounted) setState(() => _commentsFuture = _loadComments());
    }
  }

  Future<void> _markSpoiler(String commentId, bool spoiler) async {
    await _client.rpc(
      'marcar_comentario_spoiler',
      params: {'p_comentario_id': commentId, 'p_spoiler': spoiler},
    );
    if (mounted) {
      setState(() => _commentsFuture = _loadComments());
    }
  }

  Future<void> _deleteComment(String id) async {
    final ok = await confirmAction(
      context,
      title: 'Excluir comentário?',
      message: 'Ele some para todos e não dá para recuperar.',
      confirmLabel: 'Excluir',
    );
    if (!ok) return;
    await _client.from('comentarios').delete().eq('id', id);
    if (mounted) {
      setState(() => _commentsFuture = _loadComments());
    }
  }

  void _openAuthorProfile(String userId, String authorName) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PublicProfilePage(
          userId: userId,
          initialName: authorName,
        ),
      ),
    );
  }

  void _showCommentOptions(
    Map<String, dynamic> c, {
    required String rootParentId,
    required String authorName,
    required bool isOwn,
    required bool isSpoiler,
  }) {
    final id = c['id'] as String;
    final isLiked = _likedByMe.contains(id);

    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.reply_rounded),
              title: Text('Responder a $authorName'),
              onTap: () {
                Navigator.of(ctx).pop();
                setState(() {
                  _replyToId = rootParentId;
                  _replyToAuthor = authorName;
                });
              },
            ),
            ListTile(
              leading: Icon(
                isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: isLiked ? Theme.of(ctx).colorScheme.primary : null,
              ),
              title: Text(isLiked ? 'Descurtir' : 'Curtir comentário'),
              onTap: () {
                Navigator.of(ctx).pop();
                _toggleLike(id);
              },
            ),
            if (!isSpoiler)
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: const Text('Marcar como spoiler'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _markSpoiler(id, true);
                },
              )
            else if (isOwn)
              ListTile(
                leading: const Icon(Icons.visibility_outlined),
                title: const Text('Remover marcação de spoiler'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _markSpoiler(id, false);
                },
              ),
            if (isOwn)
              ListTile(
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: Theme.of(ctx).colorScheme.error,
                ),
                title: Text(
                  'Excluir comentário',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _deleteComment(id);
                },
              ),
          ],
        ),
      ),
    );
  }

  String _formatDate(String? iso) {
    if (iso == null) return '';
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d/$m $h:$min';
  }

  Widget _buildCommentCard(
    ThemeData theme,
    Map<String, dynamic> c, {
    required String rootParentId,
    required bool isReply,
    required String? currentUserId,
  }) {
    final id = c['id'] as String;
    final userId = c['usuario_id'] as String;
    final author = ((c['perfis'] as Map?)?['nome'] as String?) ?? 'Membro';
    final isSpoiler = (c['contem_spoiler'] as bool?) ?? false;
    final revealed = !isSpoiler || _revealedIds.contains(id);
    final isOwn = userId == currentUserId;
    final likeCount = _likeCounts[id] ?? 0;
    final isLiked = _likedByMe.contains(id);

    return GestureDetector(
      onLongPress: () => _showCommentOptions(
        c,
        rootParentId: rootParentId,
        authorName: author,
        isOwn: isOwn,
        isSpoiler: isSpoiler,
      ),
      child: Container(
        margin: EdgeInsets.only(left: isReply ? 28 : 0, bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isReply ? const Color(0xFF171A23) : AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.borderHairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                InkWell(
                  onTap: () => _openAuthorProfile(userId, author),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          author,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 14,
                          color: theme.colorScheme.primary.withValues(alpha: 0.7),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  _formatDate(c['criado_em'] as String?),
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.textMuted,
                  ),
                ),
                if (isSpoiler) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.error.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'SPOILER',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            GestureDetector(
              onTap: revealed
                  ? null
                  : () => setState(() => _revealedIds.add(id)),
              child: revealed
                  ? Text(
                      (c['texto'] as String?) ?? '',
                      style: const TextStyle(fontSize: 14),
                    )
                  : Stack(
                      alignment: Alignment.center,
                      children: [
                        ImageFiltered(
                          imageFilter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                          child: Text(
                            (c['texto'] as String?) ?? '',
                            style: const TextStyle(fontSize: 14),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.bgInk.withValues(alpha: 0.85),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AppTheme.borderHairline),
                          ),
                          child: const Text(
                            'Spoiler — toque para revelar',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                InkWell(
                  onTap: () => _toggleLike(id),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isLiked
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          size: 16,
                          color: isLiked
                              ? theme.colorScheme.primary
                              : AppTheme.textMuted,
                        ),
                        if (likeCount > 0) ...[
                          const SizedBox(width: 4),
                          Text(
                            '$likeCount',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                InkWell(
                  onTap: () => setState(() {
                    _replyToId = rootParentId;
                    _replyToAuthor = author;
                  }),
                  borderRadius: BorderRadius.circular(8),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Text(
                      'Responder',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                const Text(
                  'Segure p/ opções',
                  style: TextStyle(fontSize: 10, color: AppTheme.textMuted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currentUserId = _client.auth.currentUser?.id;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.78,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
                child: Row(
                  children: [
                    const Icon(Icons.forum_outlined, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Comentários',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            widget.capituloTitulo,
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
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppTheme.borderHairline),
              Expanded(
                child: FutureBuilder<List<Map<String, dynamic>>>(
                  future: _commentsFuture,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return Center(child: Text('Erro: ${snapshot.error}'));
                    }
                    final all = snapshot.data ?? const [];
                    if (all.isEmpty) {
                      return const Center(
                        child: Text(
                          'Nenhum comentário ainda. Seja o primeiro!',
                          style: TextStyle(color: AppTheme.textMuted),
                        ),
                      );
                    }

                    if (!_revealedChapter) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.visibility_off_outlined,
                                  size: 40, color: AppTheme.textMuted),
                              const SizedBox(height: 12),
                              Text(
                                '${all.length} comentário(s) oculto(s) para evitar spoilers.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.titleSmall,
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Você ainda não concluiu este capítulo.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: AppTheme.textMuted),
                              ),
                              const SizedBox(height: 14),
                              OutlinedButton.icon(
                                onPressed: () =>
                                    setState(() => _revealedChapter = true),
                                icon: const Icon(Icons.visibility_outlined),
                                label: const Text('Revelar comentários'),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    final roots =
                        all.where((c) => c['parent_id'] == null).toList();
                    final repliesByParent = <String, List<Map<String, dynamic>>>{};
                    for (final c in all) {
                      final pid = c['parent_id'] as String?;
                      if (pid != null) {
                        repliesByParent.putIfAbsent(pid, () => []).add(c);
                      }
                    }

                    return ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        for (final root in roots) ...[
                          _buildCommentCard(
                            theme,
                            root,
                            rootParentId: root['id'] as String,
                            isReply: false,
                            currentUserId: currentUserId,
                          ),
                          for (final reply
                              in repliesByParent[root['id'] as String] ??
                                  const [])
                            _buildCommentCard(
                              theme,
                              reply,
                              rootParentId: root['id'] as String,
                              isReply: true,
                              currentUserId: currentUserId,
                            ),
                        ],
                      ],
                    );
                  },
                ),
              ),
              const Divider(height: 1, color: AppTheme.borderHairline),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        FilterChip(
                          label: const Text('Contém spoiler'),
                          selected: _hasSpoiler,
                          onSelected: (v) => setState(() => _hasSpoiler = v),
                        ),
                        if (_replyToAuthor != null) ...[
                          const SizedBox(width: 8),
                          InputChip(
                            label: Text('Respondendo a $_replyToAuthor'),
                            onDeleted: () => setState(() {
                              _replyToId = null;
                              _replyToAuthor = null;
                            }),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _textController,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _sendComment(),
                            decoration: InputDecoration(
                              hintText: _replyToAuthor != null
                                  ? 'Responder a $_replyToAuthor...'
                                  : 'Escreva seu comentário...',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          onPressed: _sending ? null : _sendComment,
                          icon: _sending
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.send_rounded),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
