import 'package:flutter/material.dart';

import '../../../shared/widgets/catalog_widgets.dart';
import '../../feed/data/feed_service.dart';
import '../../feed/presentation/post_card.dart';

/// Tudo o que uma pessoa publicou no Feed.
class UserPostsPage extends StatefulWidget {
  const UserPostsPage({super.key, required this.userId, required this.title});

  final String userId;
  final String title;

  @override
  State<UserPostsPage> createState() => _UserPostsPageState();
}

class _UserPostsPageState extends State<UserPostsPage> {
  final _service = FeedService();
  List<FeedPost>? _posts;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final posts = await _service.loadPosts(
        autorId: widget.userId,
        limit: 200,
      );
      if (mounted) setState(() => _posts = posts);
    } catch (_) {
      if (mounted) setState(() => _failed = _posts == null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final posts = _posts;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: posts == null
                ? _failed
                      ? MessageState.error(
                          onRetry: () {
                            setState(() => _failed = false);
                            _load();
                          },
                        )
                      : const Center(child: CircularProgressIndicator())
                : posts.isEmpty
                ? const MessageState(
                    title: 'Nenhum post',
                    message: 'O que for publicado no Feed aparece aqui.',
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                    itemCount: posts.length,
                    itemBuilder: (_, i) => PostCard(
                      key: ValueKey(posts[i].id),
                      post: posts[i],
                      divider: i > 0,
                      onDeleted: () {
                        if (mounted) setState(() => posts.removeAt(i));
                      },
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
