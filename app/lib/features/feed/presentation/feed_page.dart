import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/smart_cover.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../catalog/presentation/saga_detail_page.dart';
import '../../profile/presentation/public_profile_page.dart';
import '../../reader/presentation/reader_page.dart';

/// Feed social do clube: posts, momentos do leitor, enquete da semana e ranking mensal.
class FeedPage extends StatefulWidget {
  const FeedPage({super.key});

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage> {
  final _client = Supabase.instance.client;
  bool _onlyFollowing = false;
  late Future<List<Map<String, dynamic>>> _postsFuture;
  late Future<Map<String, dynamic>?> _pollFuture;
  late Future<List<Map<String, dynamic>>> _membersFuture;

  Map<String, int> _likeCounts = {};
  Map<String, int> _commentCounts = {};
  Set<String> _likedByMe = {};
  final Set<String> _revealedSpoilers = {};

  String get _uid => _client.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _postsFuture = _loadPosts();
    _pollFuture = _loadPoll();
    _membersFuture = _loadMembers();
  }

  Future<List<Map<String, dynamic>>> _loadMembers() async {
    try {
      final rows = await _client
          .from('perfis')
          .select('id, nome, avatar_url')
          .order('nome')
          .limit(15);
      return (rows as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> _loadPosts() async {
    Set<String>? followingIds;
    if (_onlyFollowing && _uid.isNotEmpty) {
      final fRows = await _client
          .from('seguidores')
          .select('seguido_id')
          .eq('seguidor_id', _uid);
      followingIds = (fRows as List<dynamic>)
          .map((r) => r['seguido_id'] as String)
          .toSet()
        ..add(_uid);
    }

    final rows = await _client
        .from('feed_posts')
        .select(
          '*, perfis!feed_posts_usuario_id_fkey(nome, avatar_url), sagas(*, capitulos(drive_file_id)), capitulos(*)',
        )
        .order('criado_em', ascending: false)
        .limit(60);

    var list = (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (followingIds != null) {
      list = list.where((p) => followingIds!.contains(p['usuario_id'])).toList();
    }

    final postIds = list.map((p) => p['id'] as String).toList();
    if (postIds.isNotEmpty) {
      final likes = await _client
          .from('feed_curtidas')
          .select('post_id, usuario_id')
          .inFilter('post_id', postIds);
      final comments = await _client
          .from('feed_comentarios')
          .select('post_id')
          .inFilter('post_id', postIds);

      final lc = <String, int>{};
      final lbm = <String>{};
      for (final l in likes as List<dynamic>) {
        final pid = l['post_id'] as String;
        lc[pid] = (lc[pid] ?? 0) + 1;
        if (l['usuario_id'] == _uid) lbm.add(pid);
      }

      final cc = <String, int>{};
      for (final c in comments as List<dynamic>) {
        final pid = c['post_id'] as String;
        cc[pid] = (cc[pid] ?? 0) + 1;
      }

      _likeCounts = lc;
      _likedByMe = lbm;
      _commentCounts = cc;
    }

    return list;
  }

  Future<Map<String, dynamic>?> _loadPoll() async {
    try {
      final poll = await _client
          .from('enquetes_semana')
          .select('id, titulo, enquetes_opcoes(id, saga_id, sagas(id, titulo, capa_drive_id))')
          .eq('ativa', true)
          .order('criado_em', ascending: false)
          .limit(1)
          .maybeSingle();
      if (poll == null) return null;

      final votes = await _client
          .from('enquetes_votos')
          .select('opcao_id, usuario_id')
          .eq('enquete_id', poll['id']);

      final counts = <String, int>{};
      String? myVote;
      var total = 0;
      for (final v in votes as List<dynamic>) {
        final oid = v['opcao_id'] as String;
        counts[oid] = (counts[oid] ?? 0) + 1;
        total++;
        if (v['usuario_id'] == _uid) myVote = oid;
      }
      return {
        ...Map<String, dynamic>.from(poll),
        'counts': counts,
        'total': total,
        'myVote': myVote,
      };
    } catch (_) {
      return null;
    }
  }

  Future<void> _votePoll(String enqueteId, String opcaoId) async {
    if (_uid.isEmpty) return;
    await _client.from('enquetes_votos').upsert(
      {
        'enquete_id': enqueteId,
        'usuario_id': _uid,
        'opcao_id': opcaoId,
      },
      onConflict: 'enquete_id,usuario_id',
    );
    if (mounted) setState(() => _pollFuture = _loadPoll());
  }

  Future<void> _toggleLike(String postId) async {
    if (_uid.isEmpty) return;
    final liked = _likedByMe.contains(postId);
    setState(() {
      if (liked) {
        _likedByMe.remove(postId);
        _likeCounts[postId] = ((_likeCounts[postId] ?? 1) - 1).clamp(0, 99999);
      } else {
        _likedByMe.add(postId);
        _likeCounts[postId] = (_likeCounts[postId] ?? 0) + 1;
      }
    });
    if (liked) {
      await _client
          .from('feed_curtidas')
          .delete()
          .eq('usuario_id', _uid)
          .eq('post_id', postId);
    } else {
      await _client
          .from('feed_curtidas')
          .insert({'usuario_id': _uid, 'post_id': postId});
    }
  }

  Future<void> _showPostComments(String postId) async {
    final ctrl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.6,
              child: Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.all(14),
                    child: Text(
                      'Comentários do post',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                  ),
                  Expanded(
                    child: FutureBuilder<List<dynamic>>(
                      future: _client
                          .from('feed_comentarios')
                          .select('id, texto, criado_em, perfis(nome)')
                          .eq('post_id', postId)
                          .order('criado_em', ascending: true),
                      builder: (_, snap) {
                        final list = snap.data ?? const [];
                        if (list.isEmpty) {
                          return const Center(
                            child: Text('Nenhum comentário ainda.'),
                          );
                        }
                        return ListView.builder(
                          itemCount: list.length,
                          itemBuilder: (_, i) {
                            final c = list[i] as Map;
                            final nome =
                                ((c['perfis'] as Map?)?['nome'] as String?) ??
                                    'Membro';
                            return ListTile(
                              dense: true,
                              title: Text(nome,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold)),
                              subtitle: Text((c['texto'] as String?) ?? ''),
                            );
                          },
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: ctrl,
                            decoration: const InputDecoration(
                              hintText: 'Escreva um comentário...',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          icon: const Icon(Icons.send_rounded),
                          onPressed: () async {
                            final t = ctrl.text.trim();
                            if (t.isEmpty || _uid.isEmpty) return;
                            await _client.from('feed_comentarios').insert({
                              'post_id': postId,
                              'usuario_id': _uid,
                              'texto': t,
                            });
                            ctrl.clear();
                            setSheetState(() {});
                            if (mounted) {
                              setState(() {
                                _commentCounts[postId] =
                                    (_commentCounts[postId] ?? 0) + 1;
                              });
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showComposer() async {
    final sagasRaw = await _client
        .from('sagas')
        .select('id, titulo')
        .order('titulo', ascending: true)
        .limit(200);
    if (!mounted) return;
    final sagas = (sagasRaw as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final textCtrl = TextEditingController();
    String? selectedSagaId;
    var isSpoiler = false;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Publicar no Feed'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: textCtrl,
                  maxLines: 3,
                  maxLength: 280,
                  decoration: const InputDecoration(
                    hintText: 'O que você está lendo ou achando?',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String?>(
                  initialValue: selectedSagaId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Marcar saga (opcional)',
                  ),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Nenhuma')),
                    ...sagas.map(
                      (s) => DropdownMenuItem(
                        value: s['id'] as String,
                        child: Text(
                          (s['titulo'] as String?) ?? 'Saga',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (v) => setDialogState(() => selectedSagaId = v),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: isSpoiler,
                  title: const Text('Contém spoiler'),
                  onChanged: (v) =>
                      setDialogState(() => isSpoiler = v ?? false),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Publicar'),
            ),
          ],
        ),
      ),
    );

    if (ok != true || textCtrl.text.trim().isEmpty || _uid.isEmpty) return;
    try {
      await _client.from('feed_posts').insert({
        'usuario_id': _uid,
        'tipo': 'post',
        'texto': textCtrl.text.trim(),
        'saga_id': selectedSagaId,
        'contem_spoiler': isSpoiler,
      });
      if (mounted) {
        setState(_reload);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Publicado no Feed!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao publicar: $e')),
        );
      }
    }
  }

  String _formatRelative(String? iso) {
    final dt = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'agora';
    if (diff.inMinutes < 60) return 'há ${diff.inMinutes}m';
    if (diff.inHours < 24) return 'há ${diff.inHours}h';
    if (diff.inDays < 7) return 'há ${diff.inDays}d';
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}';
  }

  Future<void> _deletePost(String postId) async {
    final ok = await confirmAction(
      context,
      title: 'Excluir post?',
      message: 'O post e os comentários dele saem do Feed para todos.',
      confirmLabel: 'Excluir',
    );
    if (!ok) return;
    await _client.from('feed_posts').delete().eq('id', postId);
    if (mounted) setState(_reload);
  }

  Future<void> _showMonthlyRanking() async {
    final rows = await _client.rpc('ranking_mensal_clube');
    if (!mounted) return;
    final list = (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Row(
                children: [
                  Icon(Icons.leaderboard_rounded),
                  SizedBox(width: 8),
                  Text(
                    'Ranking do Mês',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Nenhuma leitura registrada este mês ainda.'),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final r = list[i];
                      final medal = switch (i) {
                        0 => '🥇',
                        1 => '🥈',
                        2 => '🥉',
                        _ => '${i + 1}º',
                      };
                      return ListTile(
                        leading: Text(medal, style: const TextStyle(fontSize: 18)),
                        title: Text((r['nome'] as String?) ?? 'Membro'),
                        trailing: Text(
                          '${r['capitulos_mes']} cap. • ${r['resenhas_mes']} res.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMuted,
                          ),
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => PublicProfilePage(
                                userId: r['usuario_id'] as String,
                                initialName: (r['nome'] as String?) ?? 'Membro',
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Feed do Clube'),
        actions: [
          IconButton(
            tooltip: 'Ranking do mês',
            icon: const Icon(Icons.leaderboard_rounded),
            onPressed: _showMonthlyRanking,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showComposer,
        icon: const Icon(Icons.edit_rounded),
        label: const Text('Publicar'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: RefreshIndicator(
            onRefresh: () async => setState(_reload),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
          children: [
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _membersFuture,
              builder: (_, snap) {
                final members = snap.data ?? const [];
                if (members.isEmpty) return const SizedBox.shrink();
                return SizedBox(
                  height: 84,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(bottom: 10),
                    itemCount: members.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (_, i) {
                      final m = members[i];
                      final mid = m['id'] as String;
                      final nome = (m['nome'] as String?) ?? 'Membro';
                      return GestureDetector(
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PublicProfilePage(
                              userId: mid,
                              initialName: nome,
                            ),
                          ),
                        ),
                        child: SizedBox(
                          width: 60,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(2),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: theme.colorScheme.primary
                                        .withValues(alpha: 0.75),
                                    width: 1.8,
                                  ),
                                ),
                                child: UserAvatar(
                                  name: nome,
                                  avatarUrl: m['avatar_url'] as String?,
                                  radius: 22,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                nome,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
            Row(
              children: [
                ChoiceChip(
                  label: const Text('Clube todo'),
                  selected: !_onlyFollowing,
                  onSelected: (_) => setState(() {
                    _onlyFollowing = false;
                    _postsFuture = _loadPosts();
                  }),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Seguindo'),
                  selected: _onlyFollowing,
                  onSelected: (_) => setState(() {
                    _onlyFollowing = true;
                    _postsFuture = _loadPosts();
                  }),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FutureBuilder<Map<String, dynamic>?>(
              future: _pollFuture,
              builder: (_, snap) {
                final poll = snap.data;
                if (poll == null) return const SizedBox.shrink();
                final opcoes =
                    (poll['enquetes_opcoes'] as List<dynamic>?) ?? const [];
                if (opcoes.isEmpty) return const SizedBox.shrink();
                final counts = poll['counts'] as Map<String, int>;
                final total = poll['total'] as int;
                final myVote = poll['myVote'] as String?;

                return Card(
                  margin: const EdgeInsets.only(bottom: 16),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.poll_rounded,
                                size: 18, color: theme.colorScheme.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                (poll['titulo'] as String?) ??
                                    'Votação da Semana',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            Text(
                              '$total voto(s)',
                              style: const TextStyle(
                                  fontSize: 11, color: AppTheme.textMuted),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ...opcoes.map((raw) {
                          final op = raw as Map;
                          final oid = op['id'] as String;
                          final saga = op['sagas'] as Map?;
                          final v = counts[oid] ?? 0;
                          final pct = total > 0 ? v / total : 0.0;
                          final selected = myVote == oid;

                          return InkWell(
                            onTap: () => _votePoll(poll['id'] as String, oid),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: selected
                                      ? theme.colorScheme.primary
                                      : AppTheme.borderHairline,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          (saga?['titulo'] as String?) ?? 'Saga',
                                          style: TextStyle(
                                            fontWeight: selected
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                          ),
                                        ),
                                      ),
                                      Text('${(pct * 100).round()}%'),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: pct,
                                      minHeight: 5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                );
              },
            ),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _postsFuture,
              builder: (_, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snap.hasError) {
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        'Erro ao carregar o Feed: ${snap.error}',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  );
                }
                final posts = snap.data ?? const [];
                if (posts.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.all(32),
                    child: Center(
                      child: Column(
                        children: [
                          Text(
                            _onlyFollowing
                                ? 'Você ainda não segue ninguém com posts recentes.'
                                : 'Nenhuma publicação ainda. Seja o primeiro a postar!',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: AppTheme.textMuted),
                          ),
                          if (_onlyFollowing) ...[
                            const SizedBox(height: 12),
                            OutlinedButton(
                              onPressed: () => setState(() {
                                _onlyFollowing = false;
                                _postsFuture = _loadPosts();
                              }),
                              child: const Text('Ver clube todo'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }

                return Column(
                  children: posts.map((p) {
                    final pid = p['id'] as String;
                    final uid = p['usuario_id'] as String;
                    final nome =
                        ((p['perfis'] as Map?)?['nome'] as String?) ?? 'Membro';
                    final texto = (p['texto'] as String?) ?? '';
                    final saga = p['sagas'] is Map
                        ? Map<String, dynamic>.from(p['sagas'] as Map)
                        : null;
                    final cap = p['capitulos'] is Map
                        ? Map<String, dynamic>.from(p['capitulos'] as Map)
                        : null;
                    final pagina = (p['pagina'] as num?)?.toInt();
                    final isSpoiler = p['contem_spoiler'] == true &&
                        !_revealedSpoilers.contains(pid);
                    final liked = _likedByMe.contains(pid);
                    final likes = _likeCounts[pid] ?? 0;
                    final comments = _commentCounts[pid] ?? 0;
                    final tipo = (p['tipo'] as String?) ?? 'post';
                    final tipoLabel = switch (tipo) {
                      'momento' => 'Momento',
                      'resenha' => 'Resenha',
                      _ => 'Post',
                    };

                    return GestureDetector(
                      onDoubleTap: () {
                        if (!liked) _toggleLike(pid);
                      },
                      child: Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  UserAvatar(
                                    name: nome,
                                    avatarUrl: (p['perfis'] as Map?)?['avatar_url']
                                        as String?,
                                    radius: 16,
                                  ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      InkWell(
                                        onTap: () => Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => PublicProfilePage(
                                              userId: uid,
                                              initialName: nome,
                                            ),
                                          ),
                                        ),
                                        child: Text(
                                          nome,
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: theme.colorScheme.primary,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        '$tipoLabel • ${_formatRelative(p['criado_em'] as String?)}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (p['contem_spoiler'] == true) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.error
                                          .withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      'SPOILER',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: theme.colorScheme.error,
                                      ),
                                    ),
                                  ),
                                ],
                                if (uid == _uid)
                                  IconButton(
                                    tooltip: 'Excluir post',
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 18,
                                      color: AppTheme.textMuted,
                                    ),
                                    onPressed: () => _deletePost(pid),
                                  ),
                              ],
                            ),
                            if (texto.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              if (isSpoiler)
                                InkWell(
                                  onTap: () => setState(
                                      () => _revealedSpoilers.add(pid)),
                                  child: Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: Colors.black26,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Text(
                                      'Toque para revelar spoiler...',
                                      style: TextStyle(
                                        color: AppTheme.textMuted,
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                  ),
                                )
                              else
                                Text(texto),
                            ],
                            if (saga != null || cap != null) ...[
                              const SizedBox(height: 10),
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
                                        builder: (_) =>
                                            SagaDetailPage(saga: saga),
                                      ),
                                    );
                                  }
                                },
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: AppTheme.surfaceElevated,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                        color: AppTheme.borderHairline),
                                  ),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 40,
                                        height: 58,
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          child: SmartCover(
                                            imageDriveId: saga?['capa_drive_id']
                                                as String?,
                                            fallbackChapterFileId:
                                                cap?['drive_file_id']
                                                    as String?,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              (saga?['titulo'] as String?) ??
                                                  'Saga',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13,
                                              ),
                                            ),
                                            if (cap != null)
                                              Text(
                                                pagina != null
                                                    ? 'Capítulo #${cap['numero']} • Pág. $pagina'
                                                    : 'Capítulo #${cap['numero']}',
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color: AppTheme.textMuted,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      const Icon(Icons.chevron_right_rounded),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                TextButton.icon(
                                  onPressed: () => _toggleLike(pid),
                                  icon: Icon(
                                    liked
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                    size: 18,
                                    color: liked
                                        ? theme.colorScheme.primary
                                        : null,
                                  ),
                                  label: Text('$likes'),
                                ),
                                TextButton.icon(
                                  onPressed: () => _showPostComments(pid),
                                  icon: const Icon(
                                      Icons.chat_bubble_outline_rounded,
                                      size: 18),
                                  label: Text('$comments'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                  }).toList(),
                );
              },
            ),
          ],
        ),
      ),
        ),
      ),
    );
  }
}
