import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/message_field.dart';
import '../../../shared/widgets/sheets.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../profile/presentation/public_profile_page.dart';
import '../data/feed_service.dart';
import 'post_card.dart';

/// Um post com os comentários. Devolve `true` quando o post foi apagado.
class PostPage extends StatefulWidget {
  const PostPage({
    super.key,
    required FeedPost this.post,
    this.revealed = false,
  }) : postId = null;

  /// Abre um post do qual só se conhece o id, como em um aviso.
  const PostPage.byId(String this.postId, {super.key})
    : post = null,
      revealed = false;

  final FeedPost? post;
  final String? postId;
  final bool revealed;

  @override
  State<PostPage> createState() => _PostPageState();
}

class _PostPageState extends State<PostPage> {
  final _service = FeedService();
  final _texto = TextEditingController();
  final _foco = FocusNode();
  late FeedPost? _post = widget.post;
  List<Json>? _comments;
  bool _failed = false;
  bool _missing = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _texto.dispose();
    _foco.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      _post ??= await _service.loadPost(widget.postId!);
      if (_post == null) {
        if (mounted) setState(() => _missing = true);
        return;
      }
      final rows = await _service.loadComments(_post!.id);
      if (!mounted) return;
      setState(() {
        _comments = rows;
        _post!.comments = rows.length;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = _comments == null);
    }
  }

  Future<void> _send() async {
    final texto = _texto.text.trim();
    if (texto.isEmpty || _sending || _post == null) return;
    setState(() => _sending = true);
    try {
      await _service.addComment(_post!.id, texto);
      _texto.clear();
      await _load();
    } catch (_) {
      if (mounted) showMessage(context, 'Não deu para enviar. Tente de novo.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _deleteComment(Json c) async {
    final ok = await confirmAction(
      context,
      title: 'Apagar o comentário?',
      message: 'Ele sai do post para todos.',
      confirmLabel: 'Apagar',
    );
    if (!ok) return;
    try {
      await _service.deleteComment(c['id'] as String);
      await _load();
    } catch (_) {
      if (mounted) showMessage(context, 'Não deu para apagar. Tente de novo.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final post = _post;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          post == null
              ? 'Post'
              : post.autorId == _service.uid
              ? 'Seu post'
              : 'Post de ${post.autor}',
        ),
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: _missing
                ? const MessageState(
                    title: 'Este post não existe mais',
                    message: 'Quem escreveu pode ter apagado.',
                  )
                : post == null
                ? _failed
                      ? MessageState.error(onRetry: _load)
                      : const Center(child: CircularProgressIndicator())
                : Column(
                    children: [
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                          children: [
                            PostCard(
                              post: post,
                              divider: false,
                              revealed: widget.revealed,
                              onOpenComments: _foco.requestFocus,
                              onDeleted: () => Navigator.pop(context, true),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Comentários',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 14),
                            ..._commentList(),
                          ],
                        ),
                      ),
                      MessageField(
                        controller: _texto,
                        focusNode: _foco,
                        hint: 'Escreva um comentário',
                        sending: _sending,
                        onSend: _send,
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  List<Widget> _commentList() {
    final comments = _comments;
    if (_failed) {
      return [
        const Text(
          'Não deu para carregar os comentários.',
          style: TextStyle(color: AppTheme.textMuted),
        ),
        TextButton(onPressed: _load, child: const Text('Tentar de novo')),
      ];
    }
    if (comments == null) {
      return const [Center(child: CircularProgressIndicator())];
    }
    if (comments.isEmpty) {
      return const [
        Text(
          'Ninguém comentou ainda.',
          style: TextStyle(fontSize: 15, color: AppTheme.textMuted),
        ),
      ];
    }
    return [for (final c in comments) _comment(c)];
  }

  Widget _comment(Json c) {
    final perfil = c['perfis'] as Map?;
    final nome = (perfil?['nome'] as String?) ?? 'Membro';
    final autorId = c['usuario_id'] as String;
    final meu = autorId == _service.uid;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            customBorder: const CircleBorder(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    PublicProfilePage(userId: autorId, initialName: nome),
              ),
            ),
            child: UserAvatar(
              name: nome,
              avatarUrl: perfil?['avatar_url'] as String?,
              radius: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    text: meu ? 'Você' : nome,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                    children: [
                      TextSpan(
                        text: '  ${relativeTime(c['criado_em'] as String?)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w400,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  (c['texto'] as String?) ?? '',
                  style: const TextStyle(fontSize: 15, height: 1.45),
                ),
              ],
            ),
          ),
          if (meu)
            IconButton(
              tooltip: 'Apagar seu comentário',
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              color: AppTheme.textMuted,
              onPressed: () => _deleteComment(c),
            ),
        ],
      ),
    );
  }
}
