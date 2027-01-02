import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/sheets.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../../shared/widgets/work_card.dart';
import '../../catalog/presentation/saga_review_sheet.dart';
import '../../home/presentation/inicio_page.dart' show secondaryButtonStyle;
import '../../profile/presentation/profile_sections.dart' show adminMark;
import '../../profile/presentation/public_profile_page.dart';
import '../../reader/presentation/edge_pull_layer.dart' show editionLabel;
import '../data/feed_service.dart';
import 'compose_page.dart';
import 'mention_text.dart';
import 'post_page.dart';

/// Um post: quem escreveu, o texto, a saga citada e as reações.
class PostCard extends StatefulWidget {
  const PostCard({
    super.key,
    required this.post,
    this.onDeleted,
    this.onOpenComments,
    this.revealed = false,
    this.divider = true,
  });

  final FeedPost post;
  final VoidCallback? onDeleted;

  /// Toque nos comentários; nulo abre a página do post.
  final VoidCallback? onOpenComments;

  /// Começa com o spoiler à mostra.
  final bool revealed;
  final bool divider;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  final _service = FeedService();
  late bool _revealed = widget.revealed;

  FeedPost get _post => widget.post;

  Future<void> _toggleLike() async {
    final liked = !_post.liked;
    void set(bool v) {
      _post.liked = v;
      _post.likes += v ? 1 : -1;
    }

    setState(() => set(liked));
    try {
      await _service.setLiked(_post.id, liked: liked);
    } catch (_) {
      if (!mounted) return;
      setState(() => set(!liked));
      showMessage(context, 'Não deu para salvar a curtida. Tente de novo.');
    }
  }

  Future<void> _edit() async {
    final salvou = await Navigator.of(
      context,
    ).push(MaterialPageRoute<bool>(builder: (_) => ComposePage(post: _post)));
    if (salvou != true || !mounted) return;
    setState(() => _revealed = true);
    showMessage(context, 'Post atualizado.');
  }

  Future<void> _delete() async {
    final ok = await confirmAction(
      context,
      title: 'Apagar o post?',
      message: 'O post e os comentários dele saem do Feed para todos.',
      confirmLabel: 'Apagar',
    );
    if (!ok) return;
    try {
      await _service.deletePost(_post.id);
      widget.onDeleted?.call();
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Não deu para apagar. Tente de novo.');
      }
    }
  }

  Future<void> _openComments() async {
    if (widget.onOpenComments case final open?) return open();
    final apagado = await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => PostPage(post: _post, revealed: _revealed),
      ),
    );
    if (apagado == true) {
      widget.onDeleted?.call();
    } else if (mounted) {
      setState(() {});
    }
  }

  void _openAuthor() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          PublicProfilePage(userId: _post.autorId, initialName: _post.autor),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final meu = _post.autorId == _service.uid;
    return Container(
      padding: EdgeInsets.only(top: widget.divider ? 16 : 0),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: widget.divider
          ? const BoxDecoration(
              border: Border(top: BorderSide(color: AppTheme.borderHairline)),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _openAuthor,
                  child: Row(
                    children: [
                      UserAvatar(name: _post.autor, avatarUrl: _post.avatarUrl),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text.rich(
                              TextSpan(
                                text: meu ? 'Você' : _post.autor,
                                children: [
                                  if (_post.autorAdmin) adminMark(context),
                                ],
                              ),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              [
                                if (_post.tipo == 'resenha') 'Opinião',
                                relativeTime(_post.criadoEm),
                                if (_post.editado) 'editado',
                              ].join(', '),
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (meu && widget.onDeleted != null)
                IconButton(
                  tooltip: 'Opções do post',
                  icon: const Icon(Icons.more_vert_rounded, size: 20),
                  color: AppTheme.textMuted,
                  onPressed: () => showActionSheet(
                    context,
                    title: 'Seu post',
                    actions: [
                      (
                        icon: Icons.edit_outlined,
                        label: 'Editar post',
                        detail: null,
                        onTap: _edit,
                      ),
                      (
                        icon: Icons.delete_outline_rounded,
                        label: 'Apagar post',
                        detail: null,
                        onTap: _delete,
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (_post.spoiler && !_revealed) _cover() else ..._content(),
          Row(
            children: [
              LikeButton(
                count: _post.likes,
                liked: _post.liked,
                label: 'Curtir o post de ${_post.autor}',
                onTap: _toggleLike,
              ),
              const SizedBox(width: 16),
              CountButton(
                icon: Icons.chat_bubble_outline_rounded,
                count: _post.comments,
                label: 'Comentários do post de ${_post.autor}',
                onTap: _openComments,
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _content() {
    final (:texto, :detalhes) = _post.tipo == 'resenha'
        ? parseReviewPost(_post.texto)
        : (texto: _post.texto, detalhes: const <String>[]);
    return [
      if (texto.isNotEmpty)
        MentionText(
          texto,
          marcas: _post.marcas,
          style: const TextStyle(fontSize: 16, height: 1.45),
        ),
      if (detalhes.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
          detalhes.join(', '),
          style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
        ),
      ],
      if (_post.saga case final saga?) ...[
        const SizedBox(height: 12),
        WorkCard(saga: saga, capitulo: _post.capitulo, pagina: _post.pagina),
      ],
    ];
  }

  /// O spoiler esconde o texto e também a saga.
  Widget _cover() {
    final saga = _post.saga;
    final cap = _post.capitulo;
    final onde = [
      ?saga?['titulo'] as String?,
      if (cap != null) editionLabel(cap).toLowerCase(),
    ].join(', ');
    final minha = _post.minhaEdicao;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            onde.isEmpty ? 'Tem spoiler' : 'Tem spoiler de $onde',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          if (saga != null) ...[
            const SizedBox(height: 4),
            Text(
              minha == null
                  ? 'Você ainda não começou esta saga.'
                  : 'Você está na edição $minha.',
              style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
            ),
          ],
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => setState(() => _revealed = true),
            style: secondaryButtonStyle,
            child: const Text('Mostrar mesmo assim'),
          ),
        ],
      ),
    );
  }
}
