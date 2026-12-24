import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/smart_cover.dart';
import '../../catalog/presentation/saga_detail_page.dart';
import '../../profile/presentation/public_profile_page.dart';

enum _NotifFilter { todos, seguidores, lancamentos, recomendacoes }

/// Aba de notificações do clube: novos seguidores, edições recém-lançadas e recomendações.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({
    super.key,
    this.previousLastSeen,
    this.onLoaded,
  });

  /// Timestamp anterior de visualização para destacar itens novos nesta abertura.
  final DateTime? previousLastSeen;
  final VoidCallback? onLoaded;

  static const _lastSeenKey = 'notifications_last_seen_at';

  /// Retorna o timestamp salvo da última visualização de notificações.
  static Future<DateTime?> getLastSeen() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_lastSeenKey);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  /// Atualiza o marcador de leitura para agora.
  static Future<void> markAllAsSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastSeenKey, DateTime.now().toUtc().toIso8601String());
  }

  /// Conta seguidores novos e edições ainda não lidas das sagas seguidas.
  static Future<int> fetchUnreadCount() async {
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) return 0;

    final lastSeen = await getLastSeen();
    final since = (lastSeen ??
            DateTime.now().toUtc().subtract(const Duration(days: 7)))
        .toUtc()
        .toIso8601String();

    try {
      final follows = await client
          .from('sagas_seguidas')
          .select('saga_id')
          .eq('usuario_id', userId);
      final seguidas = (follows as List<dynamic>)
          .map((f) => (f as Map)['saga_id'] as String)
          .toList();
      final results = await Future.wait([
        client
            .from('seguidores')
            .select('seguidor_id')
            .eq('seguido_id', userId)
            .gt('criado_em', since),
        client
            .from('capitulos')
            .select('id')
            .gt('criado_em', since)
            .inFilter('saga_id', seguidas)
            .limit(20),
      ]);
      final capitulos = (results[1] as List<dynamic>)
          .map((c) => (c as Map)['id'] as String)
          .toList();
      final lidos = await _fetchReadIds(client, userId, capitulos);
      return (results[0] as List<dynamic>).length +
          capitulos.where((id) => !lidos.contains(id)).length;
    } catch (_) {
      return 0;
    }
  }

  static Future<Set<String>> _fetchReadIds(
    SupabaseClient client,
    String userId,
    List<String> capituloIds,
  ) async {
    if (capituloIds.isEmpty) return const {};
    final rows = await client
        .from('historico_leitura')
        .select('capitulo_id')
        .eq('usuario_id', userId)
        .eq('concluido', true)
        .inFilter('capitulo_id', capituloIds);
    return (rows as List<dynamic>)
        .map((r) => (r as Map)['capitulo_id'] as String)
        .toSet();
  }

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  final _client = Supabase.instance.client;
  _NotifFilter _filter = _NotifFilter.todos;
  Set<String> _followedSagaIds = const {};
  Set<String> _readIds = const {};
  late Future<
      ({
        List<Map<String, dynamic>> seguidores,
        List<Map<String, dynamic>> lancamentos,
        List<Map<String, dynamic>> recomendacoes,
      })> _dataFuture;

  @override
  void initState() {
    super.initState();
    _dataFuture = _loadNotifications();
  }

  Future<
      ({
        List<Map<String, dynamic>> seguidores,
        List<Map<String, dynamic>> lancamentos,
        List<Map<String, dynamic>> recomendacoes,
      })> _loadNotifications() async {
    final userId = _client.auth.currentUser?.id;

    final seguidoresFuture = userId == null
        ? Future.value(<dynamic>[])
        : _client
            .from('seguidores')
            .select(
              'seguidor_id, criado_em, '
              'perfis!seguidores_seguidor_id_fkey(id, nome)',
            )
            .eq('seguido_id', userId)
            .order('criado_em', ascending: false)
            .limit(20)
            .then<List<dynamic>>((v) => v as List<dynamic>)
            .catchError((_) => <dynamic>[]);

    final lancamentosFuture = _client
        .from('capitulos')
        .select('id, numero, titulo, drive_file_id, criado_em, sagas(*, capitulos(drive_file_id))')
        .order('criado_em', ascending: false)
        .limit(20)
        .then<List<dynamic>>((v) => v as List<dynamic>)
        .catchError((_) => <dynamic>[]);

    final recomendacoesFuture = _client
        .rpc('recomendar_sagas', params: {'p_limite': 8})
        .then<List<dynamic>>((v) => v as List<dynamic>)
        .catchError((_) => <dynamic>[]);

    final results = await Future.wait([
      seguidoresFuture,
      lancamentosFuture,
      recomendacoesFuture,
    ]);

    if (userId != null) {
      try {
        final fol = await _client
            .from('sagas_seguidas')
            .select('saga_id')
            .eq('usuario_id', userId);
        _followedSagaIds = (fol as List<dynamic>)
            .map((e) => e['saga_id'] as String)
            .toSet();
        _readIds = await NotificationsPage._fetchReadIds(
          _client,
          userId,
          results[1].map((c) => (c as Map)['id'] as String).toList(),
        );
      } catch (_) {}
    }

    await NotificationsPage.markAllAsSeen();
    widget.onLoaded?.call();

    return (
      seguidores: results[0]
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      lancamentos: results[1]
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      recomendacoes: results[2].map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        m['id'] = m['saga_id'];
        return m;
      }).toList(),
    );
  }

  void _refresh() {
    setState(() {
      _dataFuture = _loadNotifications();
    });
  }

  bool _isNew(String? iso) {
    final dt = iso == null ? null : DateTime.tryParse(iso);
    if (dt == null) return false;
    final cutoff = widget.previousLastSeen ??
        DateTime.now().toUtc().subtract(const Duration(days: 7));
    return dt.toUtc().isAfter(cutoff);
  }

  String _formatRelative(String? iso) {
    final dt = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'agora';
    if (diff.inMinutes < 60) return 'há ${diff.inMinutes}m';
    if (diff.inHours < 24) return 'há ${diff.inHours}h';
    if (diff.inDays < 7) return 'há ${diff.inDays}d';
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    return '$d/$m';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return RefreshIndicator(
      onRefresh: () async => _refresh(),
      child: FutureBuilder(
        future: _dataFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final data = snapshot.data ??
              (
                seguidores: <Map<String, dynamic>>[],
                lancamentos: <Map<String, dynamic>>[],
                recomendacoes: <Map<String, dynamic>>[],
              );

          final showSeguidores = _filter == _NotifFilter.todos ||
              _filter == _NotifFilter.seguidores;
          final showLancamentos = _filter == _NotifFilter.todos ||
              _filter == _NotifFilter.lancamentos;
          final showRecomendacoes = _filter == _NotifFilter.todos ||
              _filter == _NotifFilter.recomendacoes;

          final hasAny = (showSeguidores && data.seguidores.isNotEmpty) ||
              (showLancamentos && data.lancamentos.isNotEmpty) ||
              (showRecomendacoes && data.recomendacoes.isNotEmpty);

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _filterChip('Tudo', _NotifFilter.todos),
                    _filterChip('Seguidores', _NotifFilter.seguidores),
                    _filterChip('Lançamentos', _NotifFilter.lancamentos),
                    _filterChip('Recomendações', _NotifFilter.recomendacoes),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (!hasAny)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Column(
                    children: [
                      Icon(
                        Icons.notifications_none_rounded,
                        size: 48,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Nenhuma notificação por aqui ainda.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              if (showSeguidores && data.seguidores.isNotEmpty) ...[
                _SectionLabel(
                  icon: Icons.person_add_alt_1_rounded,
                  title: 'Novos seguidores',
                  count: data.seguidores.length,
                ),
                const SizedBox(height: 8),
                ...data.seguidores.map((row) {
                  final perfil = row['perfis'] as Map<String, dynamic>?;
                  final nome = (perfil?['nome'] as String?) ?? 'Membro';
                  final uid =
                      (perfil?['id'] as String?) ?? (row['seguidor_id'] as String);
                  final created = row['criado_em'] as String?;
                  final isNew = _isNew(created);

                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: theme.colorScheme.primaryContainer,
                        child: Text(
                          nome.isNotEmpty ? nome[0].toUpperCase() : 'M',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      title: RichText(
                        text: TextSpan(
                          style: theme.textTheme.bodyMedium,
                          children: [
                            TextSpan(
                              text: nome,
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            const TextSpan(text: ' começou a seguir você'),
                          ],
                        ),
                      ),
                      subtitle: Text(
                        _formatRelative(created),
                        style: const TextStyle(color: AppTheme.textMuted),
                      ),
                      trailing: isNew
                          ? _NewDot(color: theme.colorScheme.primary)
                          : const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PublicProfilePage(
                            userId: uid,
                            initialName: nome,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 16),
              ],
              if (showLancamentos && data.lancamentos.isNotEmpty) ...[
                _SectionLabel(
                  icon: Icons.new_releases_rounded,
                  title: 'Edições recém-lançadas',
                  count: data.lancamentos.length,
                ),
                const SizedBox(height: 8),
                ...data.lancamentos.map((cap) {
                  final saga = cap['sagas'] as Map<String, dynamic>?;
                  final isFollowed =
                      saga != null && _followedSagaIds.contains(saga['id']);
                  final sagaTitulo = (saga?['titulo'] as String?) ?? 'Saga';
                  final capNumero = cap['numero'];
                  final capTitulo = (cap['titulo'] as String?) ?? '';
                  final created = cap['criado_em'] as String?;
                  final isNew = _isNew(created) && !_readIds.contains(cap['id']);

                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      leading: SizedBox(
                        width: 44,
                        height: 62,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SmartCover(
                            imageDriveId: saga?['capa_drive_id'] as String?,
                            fallbackChapterFileId:
                                cap['drive_file_id'] as String?,
                          ),
                        ),
                      ),
                      title: Text(
                        '$sagaTitulo • #$capNumero',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        [
                          if (isFollowed) '★ Saga seguida',
                          if (capTitulo.isNotEmpty) capTitulo,
                          _formatRelative(created),
                        ].where((s) => s.isNotEmpty).join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isFollowed
                              ? theme.colorScheme.primary
                              : AppTheme.textMuted,
                        ),
                      ),
                      trailing: isNew
                          ? _NewDot(color: theme.colorScheme.primary)
                          : const Icon(Icons.chevron_right_rounded),
                      onTap: saga == null
                          ? null
                          : () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => SagaDetailPage(saga: saga),
                                ),
                              ),
                    ),
                  );
                }),
                const SizedBox(height: 16),
              ],
              if (showRecomendacoes && data.recomendacoes.isNotEmpty) ...[
                _SectionLabel(
                  icon: Icons.auto_awesome_rounded,
                  title: 'Recomendações de leitura',
                  count: data.recomendacoes.length,
                ),
                const SizedBox(height: 8),
                ...data.recomendacoes.map((saga) {
                  final titulo = (saga['titulo'] as String?) ?? 'Saga';
                  final autor = (saga['autor'] as String?) ?? '';

                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      leading: SizedBox(
                        width: 44,
                        height: 62,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SmartCover(
                            imageDriveId: saga['capa_drive_id'] as String?,
                          ),
                        ),
                      ),
                      title: Text(
                        titulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        autor.isNotEmpty
                            ? '$autor • Recomendado para você'
                            : 'Recomendado para você',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppTheme.textMuted),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SagaDetailPage(saga: saga),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _filterChip(String label, _NotifFilter value) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: _filter == value,
        visualDensity: VisualDensity.compact,
        onSelected: (_) => setState(() => _filter = value),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({
    required this.icon,
    required this.title,
    required this.count,
  });

  final IconData icon;
  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 18, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '($count)',
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppTheme.textMuted,
          ),
        ),
      ],
    );
  }
}

class _NewDot extends StatelessWidget {
  const _NewDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        'Novo',
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
