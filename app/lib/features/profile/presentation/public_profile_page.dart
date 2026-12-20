import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/chapter_cover.dart';
import '../../../shared/widgets/smart_cover.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../catalog/presentation/saga_detail_page.dart';
import '../../chat/presentation/chat_groups_page.dart';
import '../../reader/presentation/reader_page.dart';
import 'club_badges_section.dart';
import 'top_sagas_section.dart';
import 'user_posts_section.dart';

/// Perfil público de um membro: seguir, recém-lidos, lista de gostei e recomendações.
class PublicProfilePage extends StatefulWidget {
  const PublicProfilePage({
    super.key,
    required this.userId,
    this.initialName,
  });

  final String userId;
  final String? initialName;

  @override
  State<PublicProfilePage> createState() => _PublicProfilePageState();
}

class _PublicProfilePageState extends State<PublicProfilePage> {
  final _client = Supabase.instance.client;
  late Future<_PublicProfileData> _future;
  bool _togglingFollow = false;

  bool get _isOwn => _client.auth.currentUser?.id == widget.userId;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<Map<String, dynamic>?> _loadAffinity() async {
    if (_isOwn) return null;
    try {
      final rows = await _client.rpc(
        'afinidade_usuario',
        params: {'p_target_id': widget.userId},
      );
      if (rows is List && rows.isNotEmpty) {
        return Map<String, dynamic>.from(rows.first as Map);
      }
    } catch (_) {}
    return null;
  }

  Future<_PublicProfileData> _load() async {
    final currentUserId = _client.auth.currentUser?.id;

    final results = await Future.wait<dynamic>([
      _client
          .from('perfis')
          .select('id, nome, is_admin, avatar_url')
          .eq('id', widget.userId)
          .maybeSingle(),
      _client
          .from('seguidores')
          .select('seguidor_id')
          .eq('seguido_id', widget.userId),
      _client
          .from('seguidores')
          .select('seguido_id')
          .eq('seguidor_id', widget.userId),
      _client
          .from('historico_leitura')
          .select(
            'pagina_atual, concluido, atualizado_em, capitulos(*, sagas(titulo))',
          )
          .eq('usuario_id', widget.userId)
          .order('atualizado_em', ascending: false)
          .limit(12),
      _client
          .from('avaliacoes')
          .select('nota, sagas(*, capitulos(drive_file_id))')
          .eq('usuario_id', widget.userId)
          .inFilter('nota', [1, 2])
          .order('atualizado_em', ascending: false)
          .limit(15),
    ]);

    List<Map<String, dynamic>> recs = const [];
    try {
      final rpcRes = await _client.rpc(
        'recomendar_sagas',
        params: {'p_usuario_id': widget.userId, 'p_limite': 10},
      );
      recs = (rpcRes as List<dynamic>).map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        m['id'] = m['saga_id'];
        return m;
      }).toList();
    } catch (_) {}

    final perfil = results[0] as Map?;
    final followers = (results[1] as List<dynamic>)
        .map((e) => (e as Map)['seguidor_id'] as String)
        .toList();
    final following = (results[2] as List<dynamic>)
        .map((e) => (e as Map)['seguido_id'] as String)
        .toList();
    final recentReads = (results[3] as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final liked = (results[4] as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    return _PublicProfileData(
      nome: (perfil?['nome'] as String?) ?? widget.initialName ?? 'Membro',
      avatarUrl: perfil?['avatar_url'] as String?,
      isAdmin: (perfil?['is_admin'] as bool?) ?? false,
      followersCount: followers.length,
      followingCount: following.length,
      isFollowing: currentUserId != null && followers.contains(currentUserId),
      recentReads: recentReads,
      likedSagas: liked,
      recommendedSagas: recs,
    );
  }

  Future<void> _toggleFollow(bool currentlyFollowing) async {
    final currentUserId = _client.auth.currentUser?.id;
    if (currentUserId == null || _isOwn || _togglingFollow) return;

    setState(() => _togglingFollow = true);
    try {
      if (currentlyFollowing) {
        await _client
            .from('seguidores')
            .delete()
            .eq('seguidor_id', currentUserId)
            .eq('seguido_id', widget.userId);
      } else {
        await _client.from('seguidores').insert({
          'seguidor_id': currentUserId,
          'seguido_id': widget.userId,
        });
      }
      if (mounted) {
        setState(() => _future = _load());
      }
    } finally {
      if (mounted) setState(() => _togglingFollow = false);
    }
  }

  String? _firstChapterFileId(Map<String, dynamic> saga) {
    final caps = (saga['capitulos'] as List<dynamic>?) ?? const [];
    if (caps.isEmpty) return null;
    return (caps.first as Map)['drive_file_id'] as String?;
  }

  Future<void> _openFollowSheet(String nome, int initialTab) async {
    await showFollowListSheet(
      context,
      userId: widget.userId,
      userName: nome,
      initialTab: initialTab,
    );
    if (mounted) setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(widget.initialName ?? 'Perfil')),
      body: SafeArea(
        top: false,
        child: FutureBuilder<_PublicProfileData>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done &&
                !snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Text('Erro: ${snapshot.error}'));
            }
            final data = snapshot.data!;

            return RefreshIndicator(
              onRefresh: () async => setState(() => _future = _load()),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          UserAvatar(
                            name: data.nome,
                            avatarUrl: data.avatarUrl,
                            radius: 28,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  data.nome,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 4,
                                  children: [
                                    InkWell(
                                      onTap: () => _openFollowSheet(data.nome, 0),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 2,
                                          horizontal: 2,
                                        ),
                                        child: Text(
                                          '${data.followersCount} seguidores',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: theme.colorScheme.primary,
                                          ),
                                        ),
                                      ),
                                    ),
                                    InkWell(
                                      onTap: () => _openFollowSheet(data.nome, 1),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 2,
                                          horizontal: 2,
                                        ),
                                        child: Text(
                                          '${data.followingCount} seguindo',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: theme.colorScheme.primary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (!_isOwn) ...[
                            IconButton.outlined(
                              tooltip: 'Enviar mensagem privada',
                              icon: const Icon(
                                Icons.chat_bubble_outline_rounded,
                                size: 20,
                              ),
                              onPressed: () => ChatGroupsPage.openDmWith(
                                context,
                                userId: widget.userId,
                                userName: data.nome,
                              ),
                            ),
                            const SizedBox(width: 6),
                            data.isFollowing
                                ? OutlinedButton(
                                    onPressed: _togglingFollow
                                        ? null
                                        : () => _toggleFollow(true),
                                    child: const Text('Seguindo'),
                                  )
                                : FilledButton(
                                    onPressed: _togglingFollow
                                        ? null
                                        : () => _toggleFollow(false),
                                    child: const Text('Seguir'),
                                  ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (!_isOwn)
                    FutureBuilder<Map<String, dynamic>?>(
                      future: _loadAffinity(),
                      builder: (_, snap) {
                        final aff = snap.data;
                        if (aff == null) return const SizedBox.shrink();
                        final common = (aff['em_comum'] as num?)?.toInt() ?? 0;
                        if (common == 0) return const SizedBox.shrink();
                        final pct =
                            (aff['afinidade_pct'] as num?)?.toInt() ?? 0;
                        final titles =
                            ((aff['sagas_em_comum'] as List<dynamic>?) ??
                                    const [])
                                .map((e) => e.toString())
                                .take(3)
                                .toList();
                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceCard,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: theme.colorScheme.primary
                                  .withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.favorite_rounded,
                                  color: theme.colorScheme.primary, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '$pct% de afinidade • $common saga(s) em comum',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                                    if (titles.isNotEmpty)
                                      Text(
                                        'Vocês curtiram: ${titles.join(', ')}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.textMuted,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  TopSagasSection(userId: widget.userId),
                  const SizedBox(height: 12),
                  ClubBadgesSection(userId: widget.userId),
                  const SizedBox(height: 22),
                  Text(
                    'Publicações no Feed',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  UserPostsSection(userId: widget.userId, canDelete: _isOwn),
                  const SizedBox(height: 22),
                  Text(
                    'Recém-lidos',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (data.recentReads.isEmpty)
                    const Text(
                      'Nenhuma leitura registrada ainda.',
                      style: TextStyle(color: AppTheme.textMuted),
                    )
                  else
                    SizedBox(
                      height: 196,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: data.recentReads.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (_, idx) {
                          final item = data.recentReads[idx];
                          final capRaw = item['capitulos'];
                          if (capRaw is! Map) return const SizedBox.shrink();
                          final cap = Map<String, dynamic>.from(capRaw);
                          final fileId =
                              (cap['drive_file_id'] as String?) ?? '';
                          return SizedBox(
                            width: 126,
                            child: Card(
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => ReaderPage(capitulo: cap),
                                  ),
                                ),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    ChapterCover(
                                      driveFileId: fileId,
                                      numero: cap['numero'],
                                    ),
                                    const DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          stops: [0.45, 1.0],
                                          colors: [
                                            Colors.transparent,
                                            Color(0xEA0A0B0E),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      left: 8,
                                      right: 8,
                                      bottom: 8,
                                      child: Text(
                                        (cap['titulo'] as String?) ??
                                            'Capítulo',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 22),
                  Text(
                    'Lista de Gostei',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (data.likedSagas.isEmpty)
                    const Text(
                      'Nenhuma saga avaliada positivamente ainda.',
                      style: TextStyle(color: AppTheme.textMuted),
                    )
                  else
                    _buildSagaHorizontalList(
                      data.likedSagas
                          .map((e) =>
                              Map<String, dynamic>.from(e['sagas'] as Map))
                          .toList(),
                    ),
                  if (data.recommendedSagas.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Text(
                      'Recomendações para este perfil',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _buildSagaHorizontalList(data.recommendedSagas),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSagaHorizontalList(List<Map<String, dynamic>> sagas) {
    return SizedBox(
      height: 196,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: sagas.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, idx) {
          final saga = sagas[idx];
          return SizedBox(
            width: 126,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SagaDetailPage(saga: saga),
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    SmartCover(
                      imageDriveId: saga['capa_drive_id'] as String?,
                      fallbackChapterFileId: _firstChapterFileId(saga),
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: [0.45, 1.0],
                          colors: [
                            Colors.transparent,
                            Color(0xEA0A0B0E),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 8,
                      right: 8,
                      bottom: 8,
                      child: Text(
                        (saga['titulo'] as String?) ?? 'Saga',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PublicProfileData {
  const _PublicProfileData({
    required this.nome,
    this.avatarUrl,
    required this.isAdmin,
    required this.followersCount,
    required this.followingCount,
    required this.isFollowing,
    required this.recentReads,
    required this.likedSagas,
    required this.recommendedSagas,
  });

  final String nome;
  final String? avatarUrl;
  final bool isAdmin;
  final int followersCount;
  final int followingCount;
  final bool isFollowing;
  final List<Map<String, dynamic>> recentReads;
  final List<Map<String, dynamic>> likedSagas;
  final List<Map<String, dynamic>> recommendedSagas;
}

/// Abre um bottom sheet com abas de Seguidores e Seguindo de [userId].
Future<void> showFollowListSheet(
  BuildContext context, {
  required String userId,
  required String userName,
  int initialTab = 0,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.65,
      maxChildSize: 0.9,
      builder: (_, scrollCtrl) => DefaultTabController(
        length: 2,
        initialIndex: initialTab.clamp(0, 1),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(
                userName,
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
            ),
            const TabBar(
              tabs: [
                Tab(text: 'Seguidores'),
                Tab(text: 'Seguindo'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _FollowListTab(
                    userId: userId,
                    showFollowers: true,
                    scrollController: scrollCtrl,
                  ),
                  _FollowListTab(
                    userId: userId,
                    showFollowers: false,
                    scrollController: scrollCtrl,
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

class _FollowListTab extends StatefulWidget {
  const _FollowListTab({
    required this.userId,
    required this.showFollowers,
    required this.scrollController,
  });

  final String userId;
  final bool showFollowers;
  final ScrollController scrollController;

  @override
  State<_FollowListTab> createState() => _FollowListTabState();
}

class _FollowListTabState extends State<_FollowListTab> {
  final _client = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final rows = widget.showFollowers
        ? await _client
            .from('seguidores')
            .select('seguidor_id, perfis!seguidores_seguidor_id_fkey(id, nome)')
            .eq('seguido_id', widget.userId)
            .order('criado_em', ascending: false)
        : await _client
            .from('seguidores')
            .select('seguido_id, perfis!seguidores_seguido_id_fkey(id, nome)')
            .eq('seguidor_id', widget.userId)
            .order('criado_em', ascending: false);

    return (rows as List<dynamic>).map((raw) {
      final m = raw as Map;
      final perfil = m['perfis'] as Map?;
      final id = (perfil?['id'] as String?) ??
          (m[widget.showFollowers ? 'seguidor_id' : 'seguido_id'] as String);
      final nome = (perfil?['nome'] as String?) ?? 'Membro';
      return {'id': id, 'nome': nome};
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final myId = _client.auth.currentUser?.id;

    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final users = snapshot.data ?? const [];
        if (users.isEmpty) {
          return Center(
            child: Text(
              widget.showFollowers
                  ? 'Nenhum seguidor ainda.'
                  : 'Não está seguindo ninguém ainda.',
              style: const TextStyle(color: AppTheme.textMuted),
            ),
          );
        }
        return ListView.builder(
          controller: widget.scrollController,
          itemCount: users.length,
          itemBuilder: (_, i) {
            final u = users[i];
            final uid = u['id'] as String;
            final nome = u['nome'] as String;
            return ListTile(
              leading: CircleAvatar(
                child: Text(nome.isNotEmpty ? nome[0].toUpperCase() : 'M'),
              ),
              title: Text(nome),
              trailing: uid != myId
                  ? IconButton(
                      tooltip: 'Enviar mensagem privada',
                      icon: const Icon(Icons.chat_bubble_outline_rounded),
                      onPressed: () {
                        Navigator.of(context).pop();
                        ChatGroupsPage.openDmWith(
                          context,
                          userId: uid,
                          userName: nome,
                        );
                      },
                    )
                  : null,
              onTap: () {
                Navigator.of(context).pop();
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
        );
      },
    );
  }
}
