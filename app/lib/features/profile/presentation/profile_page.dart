import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/data/device_service.dart';
import '../../reader/presentation/downloads_page.dart';
import 'public_profile_page.dart';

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
  static final Map<String, ({int lidos, int emAndamento, int amei})>
      _cachedStats = {};
  late Future<({int lidos, int emAndamento, int amei})> _statsFuture;

  @override
  void initState() {
    super.initState();
    _statsFuture = _loadStats();
  }

  Future<({int lidos, int emAndamento, int amei})> _loadStats() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return (lidos: 0, emAndamento: 0, amei: 0);

    final results = await Future.wait([
      _client
          .from('historico_leitura')
          .select('concluido')
          .eq('usuario_id', userId),
      _client
          .from('avaliacoes')
          .select('nota')
          .eq('usuario_id', userId)
          .eq('nota', 2),
    ]);

    var lidos = 0;
    var emAndamento = 0;
    for (final row in results[0] as List<dynamic>) {
      if ((row as Map)['concluido'] == true) {
        lidos++;
      } else {
        emAndamento++;
      }
    }

    final stats = (
      lidos: lidos,
      emAndamento: emAndamento,
      amei: (results[1] as List<dynamic>).length,
    );
    _cachedStats[userId] = stats;
    return stats;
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
        FutureBuilder<({int lidos, int emAndamento, int amei})>(
          future: _statsFuture,
          builder: (context, snapshot) {
            final userId = _client.auth.currentUser?.id;
            final stats = snapshot.data ??
                (userId != null ? _cachedStats[userId] : null);
            final loading = stats == null &&
                snapshot.connectionState != ConnectionState.done;
            return Row(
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
            );
          },
        ),
        const SizedBox(height: 16),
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
          'Aparelhos (${widget.perfil.aparelhos.length}/${widget.perfil.limiteAparelhos})',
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
