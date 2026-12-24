import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/smart_cover.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../catalog/presentation/saga_detail_page.dart';
import '../../reader/presentation/reader_page.dart';

/// Lista as publicações de um membro no Feed (reutilizada no Perfil e Perfil Público).
class UserPostsSection extends StatefulWidget {
  const UserPostsSection({
    super.key,
    required this.userId,
    this.canDelete = false,
  });

  final String userId;
  final bool canDelete;

  @override
  State<UserPostsSection> createState() => _UserPostsSectionState();
}

class _UserPostsSectionState extends State<UserPostsSection> {
  final _client = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _loadPosts();
  }

  @override
  void didUpdateWidget(covariant UserPostsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _future = _loadPosts();
    }
  }

  Future<List<Map<String, dynamic>>> _loadPosts() async {
    final rows = await _client
        .from('feed_posts')
        .select('*, sagas(*, capitulos(drive_file_id)), capitulos(*)')
        .eq('usuario_id', widget.userId)
        .order('criado_em', ascending: false)
        .limit(30);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  String _formatDate(String? iso) {
    final dt = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Text(
            'Erro ao carregar posts: ${snapshot.error}',
            style: TextStyle(color: theme.colorScheme.error),
          );
        }
        final posts = snapshot.data ?? const [];
        if (posts.isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                'Nenhuma publicação no Feed ainda.',
                style: TextStyle(color: AppTheme.textMuted),
              ),
            ),
          );
        }

        return Column(
          children: posts.map((p) {
            final texto = (p['texto'] as String?) ?? '';
            final saga = p['sagas'] is Map
                ? Map<String, dynamic>.from(p['sagas'] as Map)
                : null;
            final cap = p['capitulos'] is Map
                ? Map<String, dynamic>.from(p['capitulos'] as Map)
                : null;
            final pagina = (p['pagina'] as num?)?.toInt();
            final tipo = (p['tipo'] as String?) ?? 'post';
            final tipoLabel = switch (tipo) {
              'momento' => 'Momento',
              'resenha' => 'Resenha',
              _ => 'Post',
            };

            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '$tipoLabel • ${_formatDate(p['criado_em'] as String?)}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.textMuted,
                          ),
                        ),
                        const Spacer(),
                        if (widget.canDelete)
                          IconButton(
                            tooltip: 'Excluir post',
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: AppTheme.textMuted,
                            ),
                            onPressed: () async {
                              final ok = await confirmAction(
                                context,
                                title: 'Excluir post?',
                                message: 'O post e os comentários dele saem do '
                                    'Feed para todos.',
                                confirmLabel: 'Excluir',
                              );
                              if (!ok) return;
                              await _client
                                  .from('feed_posts')
                                  .delete()
                                  .eq('id', p['id']);
                              if (mounted) {
                                setState(() => _future = _loadPosts());
                              }
                            },
                          ),
                      ],
                    ),
                    if (texto.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(texto),
                    ],
                    if (saga != null || cap != null) ...[
                      const SizedBox(height: 8),
                      InkWell(
                        onTap: () {
                          if (cap != null && pagina != null) {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => ReaderPage(
                                  capitulo: cap,
                                  initialPage: pagina,
                                ),
                              ),
                            );
                          } else if (saga != null) {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => SagaDetailPage(saga: saga),
                              ),
                            );
                          }
                        },
                        child: Row(
                          children: [
                            SizedBox(
                              width: 34,
                              height: 48,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: SmartCover(
                                  imageDriveId: saga?['capa_drive_id'] as String?,
                                  fallbackChapterFileId:
                                      cap?['drive_file_id'] as String?,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '${(saga?['titulo'] as String?) ?? 'Saga'}${cap != null ? ' • Cap. ${cap['numero']}' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}
