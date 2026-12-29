import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/sheets.dart';
import '../../catalog/presentation/saga_review_sheet.dart' show ratingLabel;
import '../../chat/presentation/chat_groups_page.dart';
import '../../home/presentation/inicio_page.dart' show secondaryButtonStyle;
import '../data/profile_service.dart';
import 'profile_sections.dart';
import 'user_posts_page.dart';

/// O perfil de um membro, como o clube vê.
class PublicProfilePage extends StatefulWidget {
  const PublicProfilePage({super.key, required this.userId, this.initialName});

  final String userId;
  final String? initialName;

  @override
  State<PublicProfilePage> createState() => _PublicProfilePageState();
}

class _PublicProfilePageState extends State<PublicProfilePage> {
  final _service = ProfileService();
  MemberProfile? _profile;
  MemberStats? _stats;
  Affinity? _affinity;
  List<Json> _opinions = const [];
  bool _failed = false;
  bool _allOpinions = false;
  bool? _sigo;
  bool _saving = false;

  bool get _isOwn => _service.uid == widget.userId;
  String get _nome => _profile?.nome ?? widget.initialName ?? 'Membro';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // O que falha fora do perfil em si só deixa de aparecer.
    Future<void> tenta(Future<void> Function() parte) async {
      try {
        await parte();
      } catch (_) {}
    }

    try {
      final profile = _service.loadProfile(widget.userId);
      profile.ignore();
      await Future.wait([
        () async {
          final p = await profile;
          if (!mounted) return;
          setState(() {
            _profile = p;
            _sigo = p.sigo;
            _failed = false;
          });
        }(),
        tenta(() async {
          final s = await _service.loadStats(widget.userId);
          if (mounted) setState(() => _stats = s);
        }),
        tenta(() async {
          final o = await _service.loadOpinions(widget.userId);
          if (mounted) setState(() => _opinions = o);
        }),
        if (!_isOwn)
          tenta(() async {
            final a = await _service.loadAffinity(widget.userId);
            if (mounted) setState(() => _affinity = a);
          }),
      ]);
    } catch (_) {
      if (mounted) setState(() => _failed = _profile == null);
    }
  }

  Future<void> _toggleFollow() async {
    final seguir = !(_sigo ?? false);
    setState(() {
      _sigo = seguir;
      _saving = true;
    });
    try {
      await _service.setFollowing(widget.userId, follow: seguir);
      final p = await _service.loadProfile(widget.userId);
      if (mounted) setState(() => _profile = p);
    } catch (_) {
      if (!mounted) return;
      setState(() => _sigo = !seguir);
      showMessage(context, 'Não deu para salvar. Tente de novo.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        top: false,
        child: profile == null
            ? Center(
                child: _failed
                    ? MessageState.error(
                        onRetry: () {
                          setState(() => _failed = false);
                          _load();
                        },
                      )
                    : const CircularProgressIndicator(),
              )
            : RefreshIndicator(
                onRefresh: _load,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                      children: _content(profile),
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  List<Widget> _content(MemberProfile profile) {
    final stats = _stats;
    final mostradas = _allOpinions ? _opinions : _opinions.take(3);
    return [
      ProfileHeader(
        userId: widget.userId,
        nome: profile.nome,
        avatarUrl: profile.avatarUrl,
        profile: profile,
      ),
      if (!_isOwn) ...[
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: _followButton()),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => ChatGroupsPage.openDmWith(
                  context,
                  userId: widget.userId,
                  userName: profile.nome,
                  avatarUrl: profile.avatarUrl,
                ),
                style: secondaryButtonStyle.copyWith(
                  minimumSize: const WidgetStatePropertyAll(Size(56, 52)),
                ),
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                label: const Text('Conversar'),
              ),
            ),
          ],
        ),
      ],
      if (_affinity case final a?) ...[
        const SizedBox(height: 22),
        _AffinityCard(a),
      ],
      const SizedBox(height: 22),
      StatRow([
        (stats == null ? '…' : '${stats.lidas}', 'edições lidas'),
        (stats == null ? '…' : '${stats.opinioes}', 'opiniões'),
        (
          stats == null ? '…' : streakLabel(stats.sequencia),
          stats?.sequencia == 1 ? 'seguido' : 'seguidos',
        ),
      ]),
      if (profile.favoritas.isNotEmpty) ...[
        const SizedBox(height: 16),
        const ProfileSectionTitle('Sagas favoritas'),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: FavoriteSagas(profile.favoritas),
        ),
      ],
      if (stats != null) ...[
        const SizedBox(height: 16),
        AchievementsSection(stats),
      ],
      if (_opinions.isNotEmpty) ...[
        const SizedBox(height: 16),
        ProfileSectionTitle(
          _isOwn ? 'Suas opiniões' : 'Opiniões de ${_firstName(profile.nome)}',
          action: _opinions.length > 3 && !_allOpinions
              ? 'Ver as ${_opinions.length}'
              : null,
          onAction: () => setState(() => _allOpinions = true),
        ),
        for (final o in mostradas)
          if (o['sagas'] is Map) _opinion(o),
      ],
      const SizedBox(height: 16),
      OutlinedButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => UserPostsPage(
              userId: widget.userId,
              title: _isOwn ? 'Seus posts' : 'Posts de ${_firstName(_nome)}',
            ),
          ),
        ),
        style: secondaryButtonStyle,
        child: const Text('Ver os posts no Feed'),
      ),
    ];
  }

  static String _firstName(String nome) => nome.trim().split(' ').first;

  Widget _followButton() {
    final sigo = _sigo ?? false;
    const size = Size(56, 52);
    final onPressed = _saving ? null : _toggleFollow;
    return sigo
        ? OutlinedButton(
            onPressed: onPressed,
            style: secondaryButtonStyle.copyWith(
              minimumSize: const WidgetStatePropertyAll(size),
            ),
            child: const Text('Seguindo'),
          )
        : FilledButton(
            onPressed: onPressed,
            style: FilledButton.styleFrom(minimumSize: size),
            child: const Text('Seguir'),
          );
  }

  Widget _opinion(Json o) {
    final saga = Json.from(o['sagas'] as Map);
    final resenha = ((o['resenha'] as String?) ?? '').trim();
    final nota = ratingLabel((o['nota'] as num?)?.toInt()) ?? '';
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => openSaga(context, saga),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SagaCover(saga: saga, width: 48, radius: 7),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (saga['titulo'] as String?) ?? 'Saga',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    resenha.isEmpty ? nota : '$nota: “$resenha”',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.4,
                      color: AppTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AffinityCard extends StatelessWidget {
  const _AffinityCard(this.affinity);

  final Affinity affinity;

  @override
  Widget build(BuildContext context) {
    final sagas = affinity.sagas;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '${affinity.porcento}%',
                style: Theme.of(context).textTheme.headlineLarge
                    ?.copyWith(fontSize: 38),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      affinity.titulo,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${countLabel(affinity.emComum, 'saga avaliada', 'sagas avaliadas')} por vocês dois',
                      style: const TextStyle(
                        fontSize: 14,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (sagas.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Text(
              'Vocês dois gostaram de',
              style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              children: [
                for (final s in sagas)
                  Semantics(
                    button: true,
                    label: s['titulo'] as String?,
                    child: InkWell(
                      onTap: () => openSaga(context, s),
                      child: SagaCover(saga: s, width: 56, radius: 8),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
