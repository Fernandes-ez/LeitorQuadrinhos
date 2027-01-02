import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/message_field.dart';
import '../../../shared/widgets/sheets.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../profile/presentation/profile_sections.dart' show adminMark;
import '../../profile/presentation/public_profile_page.dart';
import '../data/feed_service.dart';
import '../data/mentions.dart' show MentionKind;
import 'mention_field.dart';
import 'mention_text.dart';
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
  final _texto = MentionController();
  final _foco = FocusNode();
  late FeedPost? _post = widget.post;
  List<FeedComment>? _comments;

  /// O comentário que está sendo respondido.
  FeedComment? _respondendo;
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
        _post!.comments = rows.fold(0, (n, c) => n + 1 + c.respostas.length);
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
      await _service.addComment(
        _post!.id,
        texto,
        marcas: _texto.marcas,
        respostaA: _respondendo?.id,
      );
      _texto.clear();
      _respondendo = null;
      await _load();
    } catch (_) {
      if (mounted) showMessage(context, 'Não deu para enviar. Tente de novo.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Tira o nome que a resposta anterior pôs sozinha, se só houver ele.
  void _dropAutoName() {
    final nome = _respondendo?.autor.trim();
    if (nome != null && _texto.text.trim() == '@$nome') _texto.clear();
  }

  void _reply(FeedComment c, {required bool dentro}) {
    _dropAutoName();
    setState(() => _respondendo = c);
    // Dentro da conversa, o nome mostra a quem se respondeu.
    if (dentro && c.autorId != _service.uid) {
      _texto.prepend(
        Mention(kind: MentionKind.pessoa, id: c.autorId, nome: c.autor.trim()),
      );
    }
    _foco.requestFocus();
  }

  Future<void> _toggleLike(FeedComment c) async {
    final liked = !c.liked;
    void set(bool v) {
      c.liked = v;
      c.likes += v ? 1 : -1;
    }

    setState(() => set(liked));
    try {
      await _service.setCommentLiked(c.id, liked: liked);
    } catch (_) {
      if (!mounted) return;
      setState(() => set(!liked));
      showMessage(context, 'Não deu para salvar a curtida. Tente de novo.');
    }
  }

  Future<void> _deleteComment(FeedComment c) async {
    final ok = await confirmAction(
      context,
      title: 'Apagar o comentário?',
      message: c.respostas.isEmpty
          ? 'Ele sai do post para todos.'
          : 'Ele e as respostas saem do post para todos.',
      confirmLabel: 'Apagar',
    );
    if (!ok) return;
    try {
      await _service.deleteComment(c.id);
      if (_respondendo?.id == c.id) _respondendo = null;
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
                      MentionSuggestions(controller: _texto),
                      if (_respondendo case final c?) _replyBar(c),
                      MessageField(
                        controller: _texto,
                        focusNode: _foco,
                        leading: IconButton(
                          tooltip: 'Marcar alguém ou uma saga',
                          icon: const Icon(Icons.alternate_email_rounded),
                          color: AppTheme.textMuted,
                          onPressed: () {
                            _foco.requestFocus();
                            _texto.startMention();
                          },
                        ),
                        hint: _respondendo == null
                            ? 'Escreva um comentário'
                            : 'Escreva uma resposta',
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
    return [
      for (final c in comments) ...[
        _comment(c),
        for (final r in c.respostas)
          Padding(
            padding: const EdgeInsets.only(left: 48),
            child: _comment(r, dentro: true),
          ),
      ],
    ];
  }

  Widget _replyBar(FeedComment c) => Container(
    color: AppTheme.surfaceCard,
    padding: const EdgeInsets.only(left: 20, right: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            c.autorId == _service.uid
                ? 'Respondendo ao seu comentário'
                : 'Respondendo a ${c.autor}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
          ),
        ),
        IconButton(
          tooltip: 'Cancelar a resposta',
          icon: const Icon(Icons.close_rounded, size: 20),
          onPressed: () {
            _dropAutoName();
            setState(() => _respondendo = null);
          },
        ),
      ],
    ),
  );

  /// [dentro] de uma conversa, o comentário é uma resposta.
  Widget _comment(FeedComment c, {bool dentro = false}) {
    final meu = c.autorId == _service.uid;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            customBorder: const CircleBorder(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    PublicProfilePage(userId: c.autorId, initialName: c.autor),
              ),
            ),
            child: UserAvatar(
              name: c.autor,
              avatarUrl: c.avatarUrl,
              radius: dentro ? 14 : 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    text: meu ? 'Você' : c.autor,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                    children: [
                      if (c.autorAdmin) adminMark(context, size: 15),
                      TextSpan(
                        text: '  ${relativeTime(c.criadoEm)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w400,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                MentionText(
                  c.texto,
                  marcas: c.marcas,
                  style: const TextStyle(fontSize: 15, height: 1.45),
                ),
                Row(
                  children: [
                    LikeButton(
                      count: c.likes,
                      liked: c.liked,
                      label: 'Curtir o comentário de ${c.autor}',
                      onTap: () => _toggleLike(c),
                    ),
                    const SizedBox(width: 12),
                    TextButton(
                      onPressed: () => _reply(c, dentro: dentro),
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.textMuted,
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: const Text('Responder'),
                    ),
                  ],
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
