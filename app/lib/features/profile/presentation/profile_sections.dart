import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/sheets.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../data/profile_service.dart';
import 'public_profile_page.dart';

/// Foto, nome, quem segue quem e a bio.
class ProfileHeader extends StatelessWidget {
  const ProfileHeader({
    super.key,
    required this.userId,
    required this.nome,
    this.avatarUrl,
    this.profile,
    this.onChangePhoto,
    this.uploading = false,
  });

  final String userId;
  final String nome;
  final String? avatarUrl;

  /// Nulo enquanto carrega.
  final MemberProfile? profile;
  final VoidCallback? onChangePhoto;
  final bool uploading;

  @override
  Widget build(BuildContext context) {
    final foto = UserAvatar(name: nome, avatarUrl: avatarUrl, radius: 40);
    final cabecalho = Row(
      children: [
        if (onChangePhoto == null)
          foto
        else
          SizedBox(
            width: 90,
            height: 88,
            child: Stack(
              children: [
                foto,
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Semantics(
                    button: true,
                    label: 'Trocar a foto',
                    child: InkResponse(
                      onTap: uploading ? null : onChangePhoto,
                      radius: 24,
                      child: SizedBox.square(
                        dimension: 44,
                        child: Center(
                          child: CircleAvatar(
                            radius: 16,
                            backgroundColor: AppTheme.textPrimary,
                            child: uploading
                                ? const SizedBox.square(
                                    dimension: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AppTheme.bgInk,
                                    ),
                                  )
                                : const Icon(
                                    Icons.photo_camera_outlined,
                                    size: 18,
                                    color: AppTheme.bgInk,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                nome,
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontSize: 28),
              ),
              if (profile?.isAdmin ?? false) const AdminBadge(),
              Wrap(
                spacing: 18,
                children: [
                  _count(context, profile?.seguidores, following: false),
                  _count(context, profile?.seguindo, following: true),
                ],
              ),
            ],
          ),
        ),
      ],
    );
    final bio = profile?.bio ?? '';
    if (bio.isEmpty) return cabecalho;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        cabecalho,
        const SizedBox(height: 12),
        Text(bio, style: const TextStyle(fontSize: 16, height: 1.45)),
      ],
    );
  }

  Widget _count(BuildContext context, int? n, {required bool following}) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => showFollowListSheet(
        context,
        userId: userId,
        userName: nome,
        following: following,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text.rich(
              TextSpan(
                text: n == null ? '…' : '$n',
                style: const TextStyle(fontWeight: FontWeight.w700),
                children: [
                  TextSpan(
                    text: following
                        ? ' seguindo'
                        : n == 1
                        ? ' seguidor'
                        : ' seguidores',
                    style: const TextStyle(
                      fontWeight: FontWeight.w500,
                      color: AppTheme.textMuted,
                    ),
                  ),
                ],
              ),
              style: const TextStyle(fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}

/// Selo de quem administra o clube.
class AdminBadge extends StatelessWidget {
  const AdminBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.verified_rounded,
            size: 18,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 6),
          const Text(
            'Administrador',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

/// Selo de administrador para pôr logo depois do nome, na mesma linha.
InlineSpan adminMark(BuildContext context, {double size = 16}) => WidgetSpan(
  alignment: PlaceholderAlignment.middle,
  child: Padding(
    padding: const EdgeInsets.only(left: 4),
    child: Tooltip(
      message: 'Administrador',
      child: Icon(
        Icons.verified_rounded,
        size: size,
        color: Theme.of(context).colorScheme.primary,
      ),
    ),
  ),
);

/// Três números lado a lado.
class StatRow extends StatelessWidget {
  const StatRow(this.stats, {super.key});

  final List<(String valor, String rotulo)> stats;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, (valor, rotulo)) in stats.indexed) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceCard,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      child: Text(
                        valor,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontSize: 28),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      rotulo,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.25,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Título de parte da página, com uma ação à direita.
class ProfileSectionTitle extends StatelessWidget {
  const ProfileSectionTitle(
    this.title, {
    super.key,
    this.action,
    this.onAction,
  });

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleLarge),
          ),
        ),
        if (action != null)
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.textMuted,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.only(left: 12),
            ),
            child: Text(action!),
          ),
      ],
    ),
  );
}

/// Até quatro capas em uma linha.
class FavoriteSagas extends StatelessWidget {
  const FavoriteSagas(this.sagas, {super.key});

  final List<Json> sagas;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 480),
    child: Row(
      children: [
        for (var i = 0; i < 4; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(
            child: i >= sagas.length
                ? const SizedBox.shrink()
                : Semantics(
                    button: true,
                    label: sagas[i]['titulo'] as String?,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => openSaga(context, sagas[i]),
                      child: SagaCover(saga: sagas[i], radius: 10),
                    ),
                  ),
          ),
        ],
      ],
    ),
  );
}

class AchievementTile extends StatelessWidget {
  const AchievementTile(this.achievement, {super.key});

  final Achievement achievement;

  @override
  Widget build(BuildContext context) {
    final a = achievement;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: a.done ? AppTheme.textPrimary : AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              a.icon,
              size: 22,
              color: a.done ? AppTheme.bgInk : AppTheme.textPrimary,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  a.title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  a.done ? 'Conquistada: ${a.detail}' : a.detail,
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppTheme.textMuted,
                  ),
                ),
                if (!a.done) ...[
                  const SizedBox(height: 6),
                  ThinProgress(a.progress),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// As conquistas mais próximas, com todas a um toque.
class AchievementsSection extends StatelessWidget {
  const AchievementsSection(this.stats, {super.key});

  final MemberStats stats;

  @override
  Widget build(BuildContext context) {
    final todas = achievementsOf(stats);
    final feitas = todas.where((a) => a.done).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProfileSectionTitle(
          'Conquistas',
          action: 'Ver as ${todas.length}',
          onAction: () => showAppSheet<void>(
            context,
            builder: (ctx) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '$feitas de ${todas.length} conquistas',
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                for (final a in todas) AchievementTile(a),
              ],
            ),
          ),
        ),
        for (final a in nextAchievements(todas)) AchievementTile(a),
      ],
    );
  }
}

/// Lista de seguidores ou, com [following], de quem a pessoa segue.
Future<void> showFollowListSheet(
  BuildContext context, {
  required String userId,
  required String userName,
  required bool following,
}) {
  final service = ProfileService();
  final eu = service.uid == userId;
  final pessoas = service.loadFollows(userId, following: following)..ignore();
  final vazio = following
      ? '${eu ? 'Você' : userName} ainda não segue ninguém.'
      : '${eu ? 'Você' : userName} ainda não tem seguidores.';
  return showAppSheet<void>(
    context,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(switch ((following, eu)) {
          (true, true) => 'Quem você segue',
          (true, false) => 'Quem $userName segue',
          (false, true) => 'Seus seguidores',
          (false, false) => 'Seguidores de $userName',
        }, style: Theme.of(ctx).textTheme.titleLarge),
        const SizedBox(height: 8),
        FutureBuilder(
          future: pessoas,
          builder: (ctx, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final lista = snap.data ?? const <Json>[];
            if (lista.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  snap.hasError
                      ? 'Não deu para carregar. Confira a internet e tente de '
                            'novo.'
                      : vazio,
                  style: const TextStyle(color: AppTheme.textMuted),
                ),
              );
            }
            return Column(
              children: [
                for (final p in lista)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    minTileHeight: 56,
                    leading: UserAvatar(
                      name: p['nome'] as String,
                      avatarUrl: p['avatar_url'] as String?,
                    ),
                    title: Text(
                      p['id'] == service.uid ? 'Você' : p['nome'] as String,
                    ),
                    onTap: () {
                      final navigator = Navigator.of(ctx)..pop();
                      navigator.push(
                        MaterialPageRoute<void>(
                          builder: (_) => PublicProfilePage(
                            userId: p['id'] as String,
                            initialName: p['nome'] as String,
                          ),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );
}

/// "5 dias" ou "1 dia", para a sequência de leitura.
String streakLabel(int dias) => countLabel(dias, 'dia', 'dias');
