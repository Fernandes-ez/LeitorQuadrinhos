import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';

/// Muro de comentários por capítulo com desfoque automático para spoilers.
Future<void> showChapterCommentsSheet(
  BuildContext context, {
  required String capituloId,
  required String capituloTitulo,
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
    ),
  );
}

class _ChapterCommentsSheet extends StatefulWidget {
  const _ChapterCommentsSheet({
    required this.capituloId,
    required this.capituloTitulo,
  });

  final String capituloId;
  final String capituloTitulo;

  @override
  State<_ChapterCommentsSheet> createState() => _ChapterCommentsSheetState();
}

class _ChapterCommentsSheetState extends State<_ChapterCommentsSheet> {
  final _client = Supabase.instance.client;
  final _textController = TextEditingController();
  late Future<List<Map<String, dynamic>>> _commentsFuture;
  final Set<String> _revealedIds = {};
  bool _hasSpoiler = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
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
        .select('id, usuario_id, texto, contem_spoiler, criado_em, perfis(nome)')
        .eq('capitulo_id', widget.capituloId)
        .order('criado_em', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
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
        'texto': text,
        'contem_spoiler': _hasSpoiler,
      });
      _textController.clear();
      if (mounted) {
        setState(() {
          _hasSpoiler = false;
          _commentsFuture = _loadComments();
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _deleteComment(String id) async {
    await _client.from('comentarios').delete().eq('id', id);
    if (mounted) {
      setState(() => _commentsFuture = _loadComments());
    }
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
          height: MediaQuery.sizeOf(context).height * 0.72,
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
                    final comments = snapshot.data ?? const [];
                    if (comments.isEmpty) {
                      return const Center(
                        child: Text(
                          'Nenhum comentário ainda. Seja o primeiro!',
                          style: TextStyle(color: AppTheme.textMuted),
                        ),
                      );
                    }

                    return ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: comments.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final c = comments[index];
                        final id = c['id'] as String;
                        final author =
                            ((c['perfis'] as Map?)?['nome'] as String?) ??
                                'Membro';
                        final isSpoiler = (c['contem_spoiler'] as bool?) ?? false;
                        final revealed = !isSpoiler || _revealedIds.contains(id);
                        final isOwn = c['usuario_id'] == currentUserId;

                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppTheme.borderHairline),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    author,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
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
                                        color: theme.colorScheme.error
                                            .withValues(alpha: 0.18),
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
                                  const Spacer(),
                                  if (isOwn)
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                        color: AppTheme.textMuted,
                                      ),
                                      onPressed: () => _deleteComment(id),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              GestureDetector(
                                onTap: revealed
                                    ? null
                                    : () =>
                                        setState(() => _revealedIds.add(id)),
                                child: revealed
                                    ? Text(
                                        (c['texto'] as String?) ?? '',
                                        style: const TextStyle(fontSize: 14),
                                      )
                                    : Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          ImageFiltered(
                                            imageFilter: ImageFilter.blur(
                                              sigmaX: 6,
                                              sigmaY: 6,
                                            ),
                                            child: Text(
                                              (c['texto'] as String?) ?? '',
                                              style:
                                                  const TextStyle(fontSize: 14),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppTheme.bgInk
                                                  .withValues(alpha: 0.85),
                                              borderRadius:
                                                  BorderRadius.circular(20),
                                              border: Border.all(
                                                color: AppTheme.borderHairline,
                                              ),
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
                            ],
                          ),
                        );
                      },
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
                            decoration: const InputDecoration(
                              hintText: 'Escreva seu comentário...',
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
