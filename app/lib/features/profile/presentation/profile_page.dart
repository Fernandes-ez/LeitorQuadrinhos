import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/features_onboarding_sheet.dart';
import '../../auth/data/device_service.dart';
import '../../catalog/presentation/member_lists_page.dart';
import '../../reader/presentation/downloads_page.dart';
import '../../reader/presentation/reader_page.dart';
import 'club_badges_section.dart';
import 'public_profile_page.dart';
import 'reading_diary_page.dart';
import 'top_sagas_section.dart';

typedef _ProfileStats = ({
  int lidos,
  int emAndamento,
  int amei,
  int paginasLidas,
  int streakDias,
  String? topEditora,
  String? topPersonagem,
});

/// Tela de perfil do membro: estatísticas de leitura e aparelhos conectados.
class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.perfil,
  });

  final PerfilUsuario perfil;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _client = Supabase.instance.client;
  static final Map<String, _ProfileStats> _cachedStats = {};
  late Future<_ProfileStats> _statsFuture;

  @override
  void initState() {
    super.initState();
    _statsFuture = _loadStats();
  }

  Future<_ProfileStats> _loadStats() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      return (
        lidos: 0,
        emAndamento: 0,
        amei: 0,
        paginasLidas: 0,
        streakDias: 0,
        topEditora: null,
        topPersonagem: null,
      );
    }

    final results = await Future.wait([
      _client
          .from('historico_leitura')
          .select(
            'pagina_atual, concluido, atualizado_em, '
            'capitulos(sagas(personagens(nome, editoras(nome))))',
          )
          .eq('usuario_id', userId),
      _client
          .from('avaliacoes')
          .select('nota')
          .eq('usuario_id', userId)
          .eq('nota', 2),
    ]);

    var lidos = 0;
    var emAndamento = 0;
    var paginasLidas = 0;
    final diasAtivos = <DateTime>{};
    final editoraCounts = <String, int>{};
    final personagemCounts = <String, int>{};

    for (final raw in results[0] as List<dynamic>) {
      final row = raw as Map<String, dynamic>;
      if (row['concluido'] == true) {
        lidos++;
      } else {
        emAndamento++;
      }
      paginasLidas += (row['pagina_atual'] as num?)?.toInt() ?? 0;

      final dt = DateTime.tryParse(row['atualizado_em'] as String? ?? '')
          ?.toLocal();
      if (dt != null) {
        diasAtivos.add(DateTime(dt.year, dt.month, dt.day));
      }

      final cap = row['capitulos'] as Map<String, dynamic>?;
      final saga = cap?['sagas'] as Map<String, dynamic>?;
      final pers = saga?['personagens'] as Map<String, dynamic>?;
      final persNome = pers?['nome'] as String?;
      if (persNome != null && persNome.isNotEmpty) {
        personagemCounts[persNome] = (personagemCounts[persNome] ?? 0) + 1;
      }
      final ed = pers?['editoras'] as Map<String, dynamic>?;
      final edNome = ed?['nome'] as String?;
      if (edNome != null && edNome.isNotEmpty) {
        editoraCounts[edNome] = (editoraCounts[edNome] ?? 0) + 1;
      }
    }

    final now = DateTime.now();
    var cursor = DateTime(now.year, now.month, now.day);
    if (!diasAtivos.contains(cursor)) {
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }
    var streakDias = 0;
    while (diasAtivos.contains(cursor)) {
      streakDias++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }

    String? topKey(Map<String, int> counts) {
      if (counts.isEmpty) return null;
      return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    }

    final stats = (
      lidos: lidos,
      emAndamento: emAndamento,
      amei: (results[1] as List<dynamic>).length,
      paginasLidas: paginasLidas,
      streakDias: streakDias,
      topEditora: topKey(editoraCounts),
      topPersonagem: topKey(personagemCounts),
    );
    _cachedStats[userId] = stats;
    return stats;
  }

  Future<void> _showSavedBookmarksSheet() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return;
    final rows = await _client
        .from('marcadores_leitura')
        .select('id, pagina, nota, criado_em, capitulos(*, sagas(titulo))')
        .eq('usuario_id', uid)
        .order('criado_em', ascending: false)
        .limit(50);
    if (!mounted) return;
    final list = (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.65,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  'Momentos Marcados (${list.length})',
                  style: Theme.of(ctx)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? const Center(
                        child: Text(
                          'Nenhum marcador salvo com nota ainda.',
                        ),
                      )
                    : ListView.builder(
                        itemCount: list.length,
                        itemBuilder: (_, i) {
                          final m = list[i];
                          final cap = m['capitulos'] as Map<String, dynamic>?;
                          final saga = cap?['sagas'] as Map<String, dynamic>?;
                          final nota = (m['nota'] as String?) ?? '';
                          final pag = (m['pagina'] as num?)?.toInt() ?? 1;
                          return ListTile(
                            leading: const Icon(Icons.bookmark_rounded),
                            title: Text(
                              '${(saga?['titulo'] as String?) ?? 'Saga'} • Cap. ${cap?['numero'] ?? '?'} (Pág. $pag)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: nota.isNotEmpty
                                ? Text(nota, maxLines: 2)
                                : null,
                            onTap: cap == null
                                ? null
                                : () {
                                    Navigator.pop(ctx);
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => ReaderPage(
                                          capitulo: Map<String, dynamic>.from(
                                              cap),
                                          initialPage: pag,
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
    final email = _client.auth.currentUser?.email ?? '';

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: theme.colorScheme.primaryContainer,
                  child: Text(
                    widget.perfil.nome.isNotEmpty
                        ? widget.perfil.nome[0].toUpperCase()
                        : 'M',
                    style: theme.textTheme.headlineSmall,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.perfil.nome,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (email.isNotEmpty)
                        Text(
                          email,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      const SizedBox(height: 4),
                      Chip(
                        label: Text(
                          widget.perfil.isAdmin ? 'Administrador' : 'Membro',
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FutureBuilder<_ProfileStats>(
          future: _statsFuture,
          builder: (context, snapshot) {
            final userId = _client.auth.currentUser?.id;
            final stats = snapshot.data ??
                (userId != null ? _cachedStats[userId] : null);
            final loading = stats == null &&
                snapshot.connectionState != ConnectionState.done;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _StatCard(
                        label: 'Lidos',
                        value: loading ? '—' : '${stats?.lidos ?? 0}',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _StatCard(
                        label: 'Lendo',
                        value: loading ? '—' : '${stats?.emAndamento ?? 0}',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _StatCard(
                        label: '❤️ Amei',
                        value: loading ? '—' : '${stats?.amei ?? 0}',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.auto_graph_rounded,
                              size: 18,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Seu Resumo (Wrapped)',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _WrappedMetric(
                                icon: Icons.menu_book_rounded,
                                label: 'Páginas lidas',
                                value: loading
                                    ? '—'
                                    : '${stats?.paginasLidas ?? 0}',
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _WrappedMetric(
                                icon: Icons.local_fire_department_rounded,
                                label: 'Sequência atual',
                                value: loading
                                    ? '—'
                                    : '${stats?.streakDias ?? 0} ${(stats?.streakDias ?? 0) == 1 ? 'dia' : 'dias'}',
                              ),
                            ),
                          ],
                        ),
                        if (!loading &&
                            (stats?.topEditora != null ||
                                stats?.topPersonagem != null)) ...[
                          const Divider(height: 20),
                          if (stats?.topEditora != null)
                            _WrappedHighlightRow(
                              icon: Icons.apartment_rounded,
                              label: 'Editora favorita',
                              value: stats!.topEditora!,
                            ),
                          if (stats?.topPersonagem != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: _WrappedHighlightRow(
                                icon: Icons.star_rounded,
                                label: 'Personagem mais lido',
                                value: stats!.topPersonagem!,
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        if (_client.auth.currentUser?.id != null) ...[
          TopSagasSection(
            userId: _client.auth.currentUser!.id,
            editable: true,
          ),
          const SizedBox(height: 12),
          ClubBadgesSection(userId: _client.auth.currentUser!.id),
          const SizedBox(height: 16),
        ],
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  final uid = _client.auth.currentUser?.id;
                  if (uid == null) return;
                  showFollowListSheet(
                    context,
                    userId: uid,
                    userName: widget.perfil.nome,
                    initialTab: 0,
                  );
                },
                icon: const Icon(Icons.people_outline_rounded, size: 18),
                label: const Text('Seguidores'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  final uid = _client.auth.currentUser?.id;
                  if (uid == null) return;
                  showFollowListSheet(
                    context,
                    userId: uid,
                    userName: widget.perfil.nome,
                    initialTab: 1,
                  );
                },
                icon: const Icon(Icons.person_search_outlined, size: 18),
                label: const Text('Seguindo'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ReadingDiaryPage()),
                ),
                icon: const Icon(Icons.flag_outlined, size: 18),
                label: const Text('Diário & Meta'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const MemberListsPage()),
                ),
                icon: const Icon(Icons.playlist_play_rounded, size: 18),
                label: const Text('Listas'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _showSavedBookmarksSheet,
                icon: const Icon(Icons.bookmarks_outlined, size: 18),
                label: const Text('Momentos'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () =>
                    showFeaturesOnboardingIfNeeded(context, force: true),
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: const Text('Novidades'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () {
            final uid = _client.auth.currentUser?.id;
            if (uid == null) return;
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PublicProfilePage(
                  userId: uid,
                  initialName: widget.perfil.nome,
                ),
              ),
            );
          },
          icon: const Icon(Icons.public_rounded),
          label: const Text('Ver meu perfil público'),
        ),
        const SizedBox(height: 20),
        Text(
          widget.perfil.hasUnlimitedDevices
              ? 'Aparelhos (${widget.perfil.aparelhos.length} / Ilimitado)'
              : 'Aparelhos (${widget.perfil.aparelhos.length}/${widget.perfil.limiteAparelhos})',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        ...widget.perfil.aparelhos.map((d) {
          return Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: const Icon(Icons.smartphone_rounded),
              title: Text((d['nome'] as String?) ?? 'Aparelho'),
              subtitle: Text((d['id'] as String?) ?? ''),
            ),
          );
        }),
        const SizedBox(height: 24),
        FilledButton.tonalIcon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const DownloadsPage()),
          ),
          icon: const Icon(Icons.download_done_rounded),
          label: const Text('Gerenciar Downloads Offline'),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => _client.auth.signOut(),
          icon: const Icon(Icons.logout_rounded),
          label: const Text('Sair da conta'),
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        child: Column(
          children: [
            Text(
              value,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 4),
            Text(label, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _WrappedMetric extends StatelessWidget {
  const _WrappedMetric({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WrappedHighlightRow extends StatelessWidget {
  const _WrappedHighlightRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 16, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
