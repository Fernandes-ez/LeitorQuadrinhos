import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/android_download.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/sheets.dart';
import '../../../shared/widgets/twitter_link.dart';
import '../../admin/presentation/admin_page.dart';
import '../../auth/data/device_service.dart';
import '../../catalog/presentation/saga_picker_page.dart';
import '../../catalog/presentation/saga_review_sheet.dart' show parseReviewPost;
import '../../feed/data/feed_service.dart' show FeedPost, FeedService;
import '../../home/presentation/inicio_page.dart'
    show PageHeader, secondaryButtonStyle;
import '../../search/data/catalog_index.dart';
import '../data/profile_service.dart';
import 'account_page.dart';
import 'edit_profile_sheet.dart';
import 'profile_sections.dart';
import 'user_posts_page.dart';

/// O perfil da própria pessoa.
class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.perfil,
    required this.unreadCount,
    required this.onOpenNotifications,
    this.onCatalogChanged,
    this.onNameChanged,
  });

  final PerfilUsuario perfil;
  final int unreadCount;
  final VoidCallback onOpenNotifications;

  /// Chamado ao voltar do Painel Admin, que pode ter mudado o acervo.
  final VoidCallback? onCatalogChanged;
  final ValueChanged<String>? onNameChanged;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _service = ProfileService();
  MemberProfile? _profile;
  MemberStats? _stats;
  List<FeedPost>? _posts;
  List<Json>? _favoritas;
  String? _avatarUrl;
  bool _failed = false;
  bool _uploading = false;

  String get _id => widget.perfil.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    await Future.wait([_loadProfile(), _loadStats(), _loadPosts()]);
  }

  Future<void> _loadProfile() async {
    try {
      final p = await _service.loadProfile(_id);
      if (!mounted) return;
      setState(() {
        _profile = p;
        _favoritas = p.favoritas;
        _avatarUrl = p.avatarUrl;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _loadStats() async {
    try {
      final s = await _service.loadStats(_id);
      if (mounted) setState(() => _stats = s);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _loadPosts() async {
    try {
      final p = await FeedService().loadPosts(autorId: _id, limit: 1);
      if (mounted) setState(() => _posts = p);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _changePhoto() async {
    final foto = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 512,
      imageQuality: 85,
    );
    if (foto == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final url = await _service.uploadAvatar(await foto.readAsBytes());
      if (!mounted) return;
      setState(() => _avatarUrl = url);
      showMessage(context, 'Foto trocada.');
    } catch (_) {
      if (mounted) {
        showMessage(
          context,
          'Não deu para trocar a foto. Tente de novo ou escolha outra.',
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _editProfile() async {
    final novo = await showEditProfileSheet(
      context,
      nome: _profile!.nome,
      bio: _profile!.bio,
    );
    if (novo == null || !mounted) return;
    widget.onNameChanged?.call(novo.nome);
    showMessage(context, 'Perfil salvo.');
    await _loadProfile();
  }

  Future<void> _editFavorites() async {
    await showAppSheet<void>(
      context,
      builder: (_) => _FavoritesEditor(
        sagas: _favoritas ?? const [],
        onChanged: (l) {
          if (mounted) setState(() => _favoritas = l);
        },
      ),
    );
  }

  Future<void> _openAdmin() async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const AdminPage()));
    CatalogIndex.invalidate();
    widget.onCatalogChanged?.call();
  }

  Future<void> _openPosts() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UserPostsPage(userId: _id, title: 'Seus posts'),
      ),
    );
    if (mounted) await _loadPosts();
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWideLayout(context);
    final stats = _stats;
    final conta = IconButton(
      tooltip: 'Conta e aparelhos',
      icon: const Icon(Icons.settings_outlined),
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AccountPage(perfil: widget.perfil),
        ),
      ),
    );
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _load,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(top: wide ? 28 : 8, bottom: 32),
                children: [
                  if (wide)
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: pageMargin(context),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Perfil',
                              style: Theme.of(context).textTheme.headlineLarge
                                  ?.copyWith(fontSize: 32),
                            ),
                          ),
                          conta,
                        ],
                      ),
                    )
                  else
                    PageHeader(
                      title: 'Perfil',
                      actions: [
                        conta,
                        BellButton(
                          count: widget.unreadCount,
                          onPressed: widget.onOpenNotifications,
                        ),
                      ],
                    ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      pageMargin(context),
                      16,
                      pageMargin(context),
                      0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ProfileHeader(
                          userId: _id,
                          nome: _profile?.nome ?? widget.perfil.nome,
                          avatarUrl: _avatarUrl,
                          profile: _profile,
                          uploading: _uploading,
                          onChangePhoto: _changePhoto,
                        ),
                        const SizedBox(height: 16),
                        OutlinedButton(
                          onPressed: _profile == null ? null : _editProfile,
                          style: secondaryButtonStyle,
                          child: const Text('Editar perfil'),
                        ),
                        if (_failed) ...[
                          const SizedBox(height: 16),
                          _Retry(onRetry: _load),
                        ],
                        const SizedBox(height: 20),
                        StatRow([
                          (
                            stats == null ? '…' : '${stats.lidas}',
                            'edições lidas',
                          ),
                          (stats == null ? '…' : '${stats.paginas}', 'páginas'),
                          (
                            stats == null ? '…' : streakLabel(stats.sequencia),
                            stats?.sequencia == 1 ? 'seguido' : 'seguidos',
                          ),
                        ]),
                        if (_tastes(stats) case final gosto?) ...[
                          const SizedBox(height: 10),
                          Text(
                            gosto,
                            style: const TextStyle(
                              fontSize: 14,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                        if (widget.perfil.isAdmin) ...[
                          const SizedBox(height: 20),
                          _AdminButton(onTap: _openAdmin),
                        ],
                        const SizedBox(height: 16),
                        ..._favorites(),
                        if (stats != null) ...[
                          const SizedBox(height: 16),
                          AchievementsSection(stats),
                        ],
                        const SizedBox(height: 16),
                        ..._lastPost(),
                        if (AndroidDownloadButton.available) ...[
                          const SizedBox(height: 16),
                          const Center(child: AndroidDownloadButton()),
                        ],
                        const SizedBox(height: 16),
                        const Center(child: TwitterLink()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String? _tastes(MemberStats? s) {
    final nomes = [?s?.editoraFavorita, ?s?.personagemFavorito];
    return nomes.isEmpty ? null : 'Você lê mais ${joinNames(nomes)}.';
  }

  List<Widget> _favorites() {
    final favoritas = _favoritas;
    return [
      ProfileSectionTitle(
        'Sagas favoritas',
        action: favoritas == null
            ? null
            : favoritas.isEmpty
            ? 'Escolher'
            : 'Trocar',
        onAction: _editFavorites,
      ),
      const SizedBox(height: 4),
      if (favoritas == null)
        const SizedBox(height: 24)
      else if (favoritas.isEmpty)
        const Text(
          'Escolha até quatro sagas para mostrar no seu perfil.',
          style: TextStyle(fontSize: 15, color: AppTheme.textMuted),
        )
      else
        Align(alignment: Alignment.centerLeft, child: FavoriteSagas(favoritas)),
    ];
  }

  List<Widget> _lastPost() {
    final posts = _posts;
    if (posts == null) return const [];
    final p = posts.firstOrNull;
    return [
      ProfileSectionTitle(
        'Seus posts',
        action: p == null ? null : 'Ver tudo',
        onAction: _openPosts,
      ),
      if (p == null)
        const Text(
          'Você ainda não publicou no Feed.',
          style: TextStyle(fontSize: 15, color: AppTheme.textMuted),
        )
      else
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _openPosts,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                () {
                  final post = parseReviewPost(p.texto);
                  return post.texto.isEmpty
                      ? (p.saga?['titulo'] as String?) ??
                            post.detalhes.join(', ')
                      : post.texto;
                }(),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, height: 1.45),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  relativeTime(p.criadoEm),
                  countLabel(p.likes, 'curtida', 'curtidas'),
                  countLabel(p.comments, 'comentário', 'comentários'),
                ].join(', '),
                style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
              ),
            ],
          ),
        ),
    ];
  }
}

class _Retry extends StatelessWidget {
  const _Retry({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Expanded(
        child: Text(
          'Não deu para carregar tudo. Confira a internet.',
          style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
        ),
      ),
      const SizedBox(width: 12),
      OutlinedButton(
        onPressed: onRetry,
        style: secondaryButtonStyle,
        child: const Text('Tentar de novo'),
      ),
    ],
  );
}

class _AdminButton extends StatelessWidget {
  const _AdminButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: AppTheme.surfaceCard,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      minTileHeight: 60,
      leading: const Icon(Icons.shield_outlined),
      title: const Text(
        'Painel Admin',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      trailing: const Icon(
        Icons.chevron_right_rounded,
        color: AppTheme.textMuted,
      ),
      onTap: onTap,
    ),
  );
}

/// Trocar as favoritas. Cada mudança é salva na hora.
class _FavoritesEditor extends StatefulWidget {
  const _FavoritesEditor({required this.sagas, required this.onChanged});

  final List<Json> sagas;
  final ValueChanged<List<Json>> onChanged;

  @override
  State<_FavoritesEditor> createState() => _FavoritesEditorState();
}

class _FavoritesEditorState extends State<_FavoritesEditor> {
  late List<Json> _sagas = widget.sagas;
  bool _failed = false;

  Future<void> _save(List<Json> novas) async {
    final antes = _sagas;
    setState(() {
      _sagas = novas;
      _failed = false;
    });
    widget.onChanged(novas);
    try {
      await ProfileService().saveFavorites(novas);
    } catch (_) {
      widget.onChanged(antes);
      if (mounted) {
        setState(() {
          _sagas = antes;
          _failed = true;
        });
      }
    }
  }

  Future<void> _add() async {
    final saga = await pickSaga(context, title: 'Escolher uma favorita');
    if (saga == null || !mounted) return;
    if (_sagas.any((s) => s['id'] == saga['id'])) return;
    await _save([..._sagas, saga]);
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Sagas favoritas', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 4),
      const Text(
        'Até quatro, na ordem em que aparecem no perfil.',
        style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
      ),
      const SizedBox(height: 8),
      for (final s in _sagas)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              SagaCover(saga: s, width: 40, radius: 6),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  (s['titulo'] as String?) ?? 'Saga',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Tirar ${s['titulo']}',
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => _save([
                  for (final x in _sagas)
                    if (x['id'] != s['id']) x,
                ]),
              ),
            ],
          ),
        ),
      if (_failed)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('Não deu para salvar. Tente de novo.'),
        ),
      const SizedBox(height: 8),
      if (_sagas.length < 4)
        OutlinedButton.icon(
          onPressed: _add,
          style: secondaryButtonStyle,
          icon: const Icon(Icons.search_rounded, size: 18),
          label: const Text('Escolher saga'),
        ),
    ],
  );
}
