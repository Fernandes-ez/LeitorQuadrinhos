import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';

class ClubBadge {
  const ClubBadge({
    required this.id,
    required this.title,
    required this.description,
    required this.icon,
    required this.unlocked,
  });

  final String id;
  final String title;
  final String description;
  final IconData icon;
  final bool unlocked;
}

/// Exibe as medalhas/conquistas desbloqueadas de um membro com base no histórico real.
class ClubBadgesSection extends StatefulWidget {
  const ClubBadgesSection({super.key, required this.userId});

  final String userId;

  @override
  State<ClubBadgesSection> createState() => _ClubBadgesSectionState();
}

class _ClubBadgesSectionState extends State<ClubBadgesSection> {
  static final Map<String, List<ClubBadge>> _cache = {};
  late Future<List<ClubBadge>> _future;

  @override
  void initState() {
    super.initState();
    _future = _loadBadges();
  }

  @override
  void didUpdateWidget(covariant ClubBadgesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _future = _loadBadges();
    }
  }

  Future<List<ClubBadge>> _loadBadges() async {
    final client = Supabase.instance.client;
    final results = await Future.wait<dynamic>([
      client
          .from('historico_leitura')
          .select('concluido, capitulos(saga_id, sagas(personagens(editora_id)))')
          .eq('usuario_id', widget.userId),
      client
          .from('comentarios')
          .select('id')
          .eq('usuario_id', widget.userId),
      client
          .from('avaliacoes')
          .select('nota')
          .eq('usuario_id', widget.userId),
      client
          .from('seguidores')
          .select('seguido_id')
          .eq('seguidor_id', widget.userId),
      client
          .from('clube_leitura_semana')
          .select('saga_id')
          .eq('ativo', true)
          .limit(1)
          .maybeSingle(),
    ]);

    final hist = results[0] as List<dynamic>;
    final comments = results[1] as List<dynamic>;
    // "Quero Ler" sem nota não conta como avaliação.
    final ratings = (results[2] as List<dynamic>)
        .where((r) => (r as Map)['nota'] != null)
        .toList();
    final following = results[3] as List<dynamic>;
    final weeklyPick = results[4] as Map<String, dynamic>?;
    final weeklySagaId = weeklyPick?['saga_id'] as String?;

    var completedCount = 0;
    final editoras = <String>{};
    var readWeekly = false;

    for (final raw in hist) {
      final row = raw as Map<String, dynamic>;
      if (row['concluido'] == true) completedCount++;
      final cap = row['capitulos'] as Map<String, dynamic>?;
      if (cap != null) {
        if (weeklySagaId != null && cap['saga_id'] == weeklySagaId) {
          readWeekly = true;
        }
        final saga = cap['sagas'] as Map<String, dynamic>?;
        final pers = saga?['personagens'] as Map<String, dynamic>?;
        final edId = pers?['editora_id'] as String?;
        if (edId != null && edId.isNotEmpty) editoras.add(edId);
      }
    }

    final badges = [
      ClubBadge(
        id: 'first_read',
        title: 'Primeira Página',
        description: 'Concluiu pelo menos 1 capítulo',
        icon: Icons.auto_stories_rounded,
        unlocked: completedCount >= 1,
      ),
      ClubBadge(
        id: 'marathon',
        title: 'Maratonista',
        description: 'Concluiu 25+ capítulos',
        icon: Icons.bolt_rounded,
        unlocked: completedCount >= 25,
      ),
      ClubBadge(
        id: 'legend',
        title: 'Lenda do Acervo',
        description: 'Concluiu 100+ capítulos',
        icon: Icons.workspace_premium_rounded,
        unlocked: completedCount >= 100,
      ),
      ClubBadge(
        id: 'explorer',
        title: 'Explorador',
        description: 'Leu em 3+ editoras diferentes',
        icon: Icons.explore_rounded,
        unlocked: editoras.length >= 3,
      ),
      ClubBadge(
        id: 'critic',
        title: 'Crítico do Clube',
        description: 'Publicou 5+ comentários',
        icon: Icons.forum_rounded,
        unlocked: comments.length >= 5,
      ),
      ClubBadge(
        id: 'curator',
        title: 'Curador',
        description: 'Avaliou 10+ sagas',
        icon: Icons.favorite_rounded,
        unlocked: ratings.length >= 10,
      ),
      ClubBadge(
        id: 'social',
        title: 'Conectado',
        description: 'Segue 3+ membros do clube',
        icon: Icons.group_rounded,
        unlocked: following.length >= 3,
      ),
      ClubBadge(
        id: 'weekly',
        title: 'Fiel ao Clube',
        description: 'Participou da Leitura da Semana',
        icon: Icons.star_rounded,
        unlocked: readWeekly,
      ),
    ];

    _cache[widget.userId] = badges;
    return badges;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<List<ClubBadge>>(
      future: _future,
      builder: (context, snapshot) {
        final badges = snapshot.data ?? _cache[widget.userId];
        if (badges == null) return const SizedBox.shrink();
        final unlockedCount = badges.where((b) => b.unlocked).length;

        return Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.emoji_events_rounded,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Conquistas ($unlockedCount/${badges.length})',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: badges.map((b) {
                    final color = b.unlocked
                        ? theme.colorScheme.primary
                        : AppTheme.textMuted.withValues(alpha: 0.45);
                    return Tooltip(
                      message:
                          '${b.description}${b.unlocked ? ' (Desbloqueada)' : ' (Bloqueada)'}',
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: b.unlocked
                              ? theme.colorScheme.primary.withValues(alpha: 0.14)
                              : AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: b.unlocked
                                ? theme.colorScheme.primary
                                    .withValues(alpha: 0.45)
                                : AppTheme.borderHairline,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(b.icon, size: 16, color: color),
                            const SizedBox(width: 6),
                            Text(
                              b.title,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: b.unlocked
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: b.unlocked
                                    ? AppTheme.textPrimary
                                    : AppTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
