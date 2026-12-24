import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/services/update_service.dart';
import '../../../shared/widgets/chapter_cover.dart';
import '../../../shared/widgets/club_emblem.dart';
import '../../../shared/widgets/features_onboarding_sheet.dart';
import '../../../shared/widgets/smart_cover.dart';
import '../../admin/presentation/admin_page.dart';
import '../../auth/data/device_service.dart';
import '../../catalog/presentation/favoritos_page.dart';
import '../../catalog/presentation/personagens_page.dart';
import '../../catalog/presentation/reading_order_page.dart';
import '../../catalog/presentation/saga_detail_page.dart';
import '../../chat/presentation/chat_groups_page.dart';
import '../../feed/presentation/feed_page.dart';
import '../../notifications/presentation/notifications_page.dart';
import '../../profile/presentation/profile_page.dart';
import '../../reader/data/comic_reader_service.dart';
import '../../reader/presentation/reader_page.dart';

/// Home do clube com design editorial: abas HQs, Mangás, Favoritos e Perfil.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.perfil,
    required this.onAccentColorChanged,
  });

  final PerfilUsuario perfil;
  final ValueChanged<Color> onAccentColorChanged;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _client = Supabase.instance.client;
  final _searchController = TextEditingController();
  int _tabIndex = 0;
  int _acervoFilter = 0;

  late Future<List<Map<String, dynamic>>> _editorasFuture;
  late Future<List<Map<String, dynamic>>> _mangaSagasFuture;
  late Future<List<Map<String, dynamic>>> _recomendacoesFuture;
  late Future<List<Map<String, dynamic>>> _listasFuture;
  late Future<Map<String, dynamic>?> _weeklyPickFuture;
  late Future<Map<String, dynamic>?> _continueReadingFuture;
  late Future<List<String>> _tagsFuture;
  bool _hideContinueBanner = false;
  List<Map<String, dynamic>>? _searchResults;
  bool _searching = false;
  int _searchRequest = 0;
  String? _selectedEditoraId;
  String? _selectedTag;
  int _unreadNotifications = 0;
  int _unreadChatGroups = 0;
  DateTime? _previousNotifLastSeen;

  @override
  void initState() {
    super.initState();
    _editorasFuture = _loadEditoras();
    _mangaSagasFuture = _loadMangaSagas();
    _recomendacoesFuture = _loadRecomendacoes();
    _listasFuture = _loadListasTematicas();
    _weeklyPickFuture = _loadWeeklyPick();
    _continueReadingFuture = _loadLastReading();
    _tagsFuture = _loadTags();
    _loadUnreadNotifications();
    _loadUnreadChat();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) await UpdateService.checkForUpdate(context);
      if (mounted) await showFeaturesOnboardingIfNeeded(context);
    });
  }

  Future<void> _loadUnreadChat() async {
    final count = await ChatGroupsPage.fetchTotalUnread();
    if (!mounted) return;
    setState(() => _unreadChatGroups = count);
  }

  Future<void> _loadUnreadNotifications() async {
    final lastSeen = await NotificationsPage.getLastSeen();
    final count = await NotificationsPage.fetchUnreadCount();
    if (!mounted) return;
    setState(() {
      _previousNotifLastSeen = lastSeen;
      _unreadNotifications = count;
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadEditoras() async {
    final rows = await _client
        .from('editoras')
        .select(
            '*, personagens(icone_drive_id, sagas(capa_drive_id, capitulos(drive_file_id)))')
        .order('ordem_exibicao', ascending: true)
        .order('nome', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> _loadRecomendacoes() async {
    try {
      final rows = await _client.rpc(
        'recomendar_sagas',
        params: {'p_limite': 10},
      );
      return (rows as List<dynamic>).map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        m['id'] = m['saga_id'];
        return m;
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<String>> _loadTags() async {
    try {
      final rows = await _client
          .from('sagas')
          .select('tags')
          .not('tags', 'is', null);
      final counts = <String, int>{};
      for (final raw in rows as List<dynamic>) {
        final tags = (raw as Map)['tags'] as List<dynamic>? ?? const [];
        for (final t in tags) {
          final tag = t.toString().trim();
          if (tag.isNotEmpty) {
            counts[tag] = (counts[tag] ?? 0) + 1;
          }
        }
      }
      final sorted = counts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      return sorted.take(12).map((e) => e.key).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty && _selectedEditoraId == null && _selectedTag == null) {
      _searchRequest++;
      setState(() {
        _searchResults = null;
        _searching = false;
      });
      return;
    }

    final request = ++_searchRequest;
    setState(() => _searching = true);
    try {
      var q = _client
          .from('sagas')
          .select(
            '*, capitulos(drive_file_id), '
            'personagens!inner(editora_id, editoras!inner(tipo))',
          )
          .eq('personagens.editoras.tipo', _acervoFilter == 1 ? 'manga' : 'hq');
      if (_selectedEditoraId != null) {
        q = q.eq('personagens.editora_id', _selectedEditoraId!);
      }
      if (_selectedTag != null) {
        q = q.contains('tags', [_selectedTag!]);
      }
      if (trimmed.isNotEmpty) {
        q = q.or('titulo.ilike.%$trimmed%,autor.ilike.%$trimmed%');
      }
      final rows = await q.order('titulo', ascending: true).limit(30);
      // Uma busca mais nova, ou a troca de aba, já substituiu esta.
      if (!mounted || request != _searchRequest) return;
      setState(() {
        _searchResults = (rows as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      });
    } finally {
      if (mounted && request == _searchRequest) {
        setState(() => _searching = false);
      }
    }
  }

  Future<Map<String, dynamic>?> _loadLastReading() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return null;
    try {
      await ComicReaderService.syncProgress();
      final row = await _client
          .from('historico_leitura')
          .select(
            'pagina_atual, concluido, atualizado_em, capitulos(*, sagas(titulo))',
          )
          .eq('usuario_id', userId)
          .eq('concluido', false)
          .order('atualizado_em', ascending: false)
          .limit(1)
          .maybeSingle();
      if (row != null) return Map<String, dynamic>.from(row);

      final lastAny = await _client
          .from('historico_leitura')
          .select(
            'pagina_atual, concluido, atualizado_em, capitulos(*, sagas(titulo))',
          )
          .eq('usuario_id', userId)
          .order('atualizado_em', ascending: false)
          .limit(1)
          .maybeSingle();
      return lastAny == null ? null : Map<String, dynamic>.from(lastAny);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _loadWeeklyPick() async {
    try {
      final pick = await _client
          .from('clube_leitura_semana')
          .select('*, sagas(*, capitulos(drive_file_id))')
          .eq('ativo', true)
          .order('criado_em', ascending: false)
          .limit(1)
          .maybeSingle();
      if (pick == null || pick['sagas'] == null) return null;

      final progress = await _client.rpc(
        'progresso_leitura_semana',
        params: {'p_saga_id': pick['saga_id']},
      );
      return {
        ...Map<String, dynamic>.from(pick),
        'progresso_membros': (progress as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList(),
      };
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> _loadListasTematicas() async {
    try {
      final rows = await _client
          .from('listas_tematicas')
          .select('*, listas_sagas(sagas(*, capitulos(drive_file_id))), listas_capitulos(count)')
          .order('ordem', ascending: true)
          .order('criado_em', ascending: false);
      return (rows as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> _loadMangaSagas() async {
    final rows = await _client
        .from('sagas')
        .select(
          '*, capitulos(drive_file_id), '
          'personagens!inner(editora_id, editoras!inner(tipo))',
        )
        .eq('personagens.editoras.tipo', 'manga')
        .order('titulo', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  void _refresh() {
    setState(() {
      _editorasFuture = _loadEditoras();
      _mangaSagasFuture = _loadMangaSagas();
      _recomendacoesFuture = _loadRecomendacoes();
      _listasFuture = _loadListasTematicas();
      _continueReadingFuture = _loadLastReading();
      _hideContinueBanner = false;
    });
  }

  ({String? imageId, String? chapterFileId}) _resolveEditoraCover(
    Map<String, dynamic> editora,
  ) {
    final logo = editora['logo_drive_id'] as String?;
    if (logo != null && logo.isNotEmpty) {
      return (imageId: logo, chapterFileId: null);
    }

    final personagens = (editora['personagens'] as List<dynamic>?) ?? const [];
    for (final p in personagens) {
      final pm = p as Map;
      final icone = pm['icone_drive_id'] as String?;
      if (icone != null && icone.isNotEmpty) {
        return (imageId: icone, chapterFileId: null);
      }
      final sagas = (pm['sagas'] as List<dynamic>?) ?? const [];
      for (final s in sagas) {
        final sm = s as Map;
        final capa = sm['capa_drive_id'] as String?;
        if (capa != null && capa.isNotEmpty) {
          return (imageId: capa, chapterFileId: null);
        }
        final caps = (sm['capitulos'] as List<dynamic>?) ?? const [];
        if (caps.isNotEmpty) {
          final fileId = (caps.first as Map)['drive_file_id'] as String?;
          if (fileId != null && fileId.isNotEmpty) {
            return (imageId: null, chapterFileId: fileId);
          }
        }
      }
    }
    return (imageId: null, chapterFileId: null);
  }

  String? _firstSagaChapterFileId(Map<String, dynamic> saga) {
    final caps = (saga['capitulos'] as List<dynamic>?) ?? const [];
    if (caps.isEmpty) return null;
    return (caps.first as Map)['drive_file_id'] as String?;
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_tabIndex) {
      0 => switch (_acervoFilter) {
          0 => 'Acervo • HQs',
          1 => 'Acervo • Mangás',
          _ => 'Meus Favoritos',
        },
      1 => 'Feed do Clube',
      2 => 'Grupos de Chat',
      3 => 'Notificações',
      _ => 'Meu Perfil',
    };

    return Scaffold(
      appBar: (_tabIndex == 1 || _tabIndex == 2)
          ? null
          : AppBar(
              titleSpacing: 16,
              title: Row(
                children: [
                  const ClubEmblem(size: 30),
                  const SizedBox(width: 10),
                  Expanded(child: Text(title, overflow: TextOverflow.ellipsis)),
                ],
              ),
              actions: [
                if (widget.perfil.isAdmin)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: IconButton.outlined(
                      tooltip: 'Painel Admin',
                      style: IconButton.styleFrom(
                        side: const BorderSide(color: AppTheme.borderHairline),
                      ),
                      icon: const Icon(Icons.admin_panel_settings_outlined,
                          size: 20),
                      onPressed: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const AdminPage()),
                        );
                        _refresh();
                      },
                    ),
                  ),
              ],
            ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: switch (_tabIndex) {
          0 => KeyedSubtree(
              key: const ValueKey('tab_acervo'),
              child: _buildAcervoTab(context),
            ),
          1 => const KeyedSubtree(
              key: ValueKey('tab_feed'),
              child: FeedPage(),
            ),
          2 => const KeyedSubtree(
              key: ValueKey('tab_chat'),
              child: ChatGroupsPage(),
            ),
          3 => KeyedSubtree(
              key: const ValueKey('tab_notifs'),
              child: NotificationsPage(
                previousLastSeen: _previousNotifLastSeen,
                onLoaded: () {
                  if (mounted && _unreadNotifications > 0) {
                    setState(() => _unreadNotifications = 0);
                  }
                },
              ),
            ),
          _ => KeyedSubtree(
              key: const ValueKey('tab_perfil'),
              child: ProfilePage(perfil: widget.perfil),
            ),
        },
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppTheme.borderHairline)),
        ),
        child: NavigationBar(
          selectedIndex: _tabIndex,
          onDestinationSelected: (idx) {
            final leavingChat = _tabIndex == 2 && idx != 2;
            setState(() => _tabIndex = idx);
            if (leavingChat || idx == 2) {
              _loadUnreadChat();
            }
          },
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.collections_bookmark_outlined),
              selectedIcon: Icon(Icons.collections_bookmark_rounded),
              label: 'Acervo',
            ),
            const NavigationDestination(
              icon: Icon(Icons.dynamic_feed_outlined),
              selectedIcon: Icon(Icons.dynamic_feed_rounded),
              label: 'Feed',
            ),
            NavigationDestination(
              icon: Badge.count(
                isLabelVisible: _unreadChatGroups > 0,
                count: _unreadChatGroups,
                child: const Icon(Icons.chat_bubble_outline_rounded),
              ),
              selectedIcon: Badge.count(
                isLabelVisible: _unreadChatGroups > 0,
                count: _unreadChatGroups,
                child: const Icon(Icons.chat_bubble_rounded),
              ),
              label: 'Chat',
            ),
            NavigationDestination(
              icon: Badge.count(
                isLabelVisible: _unreadNotifications > 0,
                count: _unreadNotifications,
                child: const Icon(Icons.notifications_outlined),
              ),
              selectedIcon: Badge.count(
                isLabelVisible: _unreadNotifications > 0,
                count: _unreadNotifications,
                child: const Icon(Icons.notifications_rounded),
              ),
              label: 'Avisos',
            ),
            const NavigationDestination(
              icon: Icon(Icons.person_outline_rounded),
              selectedIcon: Icon(Icons.person_rounded),
              label: 'Perfil',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAcervoTab(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: 0,
                  icon: Icon(Icons.menu_book_rounded, size: 16),
                  label: Text('HQs'),
                ),
                ButtonSegment(
                  value: 1,
                  icon: Icon(Icons.auto_stories_rounded, size: 16),
                  label: Text('Mangás'),
                ),
                ButtonSegment(
                  value: 2,
                  icon: Icon(Icons.favorite_rounded, size: 16),
                  label: Text('Favoritos'),
                ),
              ],
              selected: {_acervoFilter},
              onSelectionChanged: (s) {
                setState(() {
                  _acervoFilter = s.first;
                  _searchRequest++;
                  _searching = false;
                  _searchResults = null;
                  _selectedEditoraId = null;
                  _selectedTag = null;
                  _searchController.clear();
                });
              },
            ),
          ),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            child: switch (_acervoFilter) {
              0 => KeyedSubtree(
                  key: const ValueKey('acervo_hq'),
                  child: _buildExploreTab(context, tipo: 'hq'),
                ),
              1 => KeyedSubtree(
                  key: const ValueKey('acervo_manga'),
                  child: _buildExploreTab(context, tipo: 'manga'),
                ),
              _ => const KeyedSubtree(
                  key: ValueKey('acervo_fav'),
                  child: FavoritosPage(),
                ),
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSearchFilterBar(String tipo) {
    return FutureBuilder<List<dynamic>>(
      future: Future.wait([_editorasFuture, _tagsFuture]),
      builder: (context, snapshot) {
        final editoras = ((snapshot.data?[0] as List<Map<String, dynamic>>?) ??
                const [])
            .where((e) => ((e['tipo'] as String?) ?? 'hq') == tipo)
            .toList();
        final tags = (snapshot.data?[1] as List<String>?) ?? const [];
        if (editoras.isEmpty && tags.isEmpty) {
          return const SizedBox.shrink();
        }
        return SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final ed in editoras)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: Text((ed['nome'] as String?) ?? 'Editora'),
                    selected: _selectedEditoraId == ed['id'],
                    visualDensity: VisualDensity.compact,
                    onSelected: (selected) {
                      setState(() {
                        _selectedEditoraId =
                            selected ? ed['id'] as String : null;
                      });
                      _runSearch(_searchController.text);
                    },
                  ),
                ),
              for (final tag in tags)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: Text('#$tag'),
                    selected: _selectedTag == tag,
                    visualDensity: VisualDensity.compact,
                    onSelected: (selected) {
                      setState(() {
                        _selectedTag = selected ? tag : null;
                      });
                      _runSearch(_searchController.text);
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildExploreTab(BuildContext context, {required String tipo}) {
    final theme = Theme.of(context);
    final isManga = tipo == 'manga';

    return RefreshIndicator(
      onRefresh: () async => _refresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onChanged: _runSearch,
            decoration: InputDecoration(
              hintText: 'Buscar sagas por título, autor ou filtros...',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: (_searchController.text.isNotEmpty ||
                      _selectedEditoraId != null ||
                      _selectedTag != null)
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() {
                          _selectedEditoraId = null;
                          _selectedTag = null;
                        });
                        _runSearch('');
                      },
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 10),
          _buildSearchFilterBar(tipo),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              dense: true,
              leading: Icon(
                Icons.dynamic_feed_rounded,
                color: theme.colorScheme.primary,
              ),
              title: const Text(
                'Feed do Clube',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text(
                'Posts, momentos, enquete da semana e ranking',
                style: TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const FeedPage()),
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (_searching)
            const Center(child: CircularProgressIndicator())
          else if (_searchResults != null) ...[
            Text(
              'Resultados (${_searchResults!.length})',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            if (_searchResults!.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'Nenhuma saga encontrada para esta busca.',
                  style: TextStyle(color: AppTheme.textMuted),
                ),
              )
            else
              ..._searchResults!.map(
                (saga) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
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
                            fallbackChapterFileId: _firstSagaChapterFileId(saga),
                          ),
                        ),
                      ),
                      title: Text(
                        (saga['titulo'] as String?) ?? 'Saga',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text((saga['autor'] as String?) ?? ''),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SagaDetailPage(saga: saga),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ] else ...[
            if (!_hideContinueBanner)
              FutureBuilder<Map<String, dynamic>?>(
                future: _continueReadingFuture,
                builder: (context, snapshot) {
                  final item = snapshot.data;
                  final capRaw = item?['capitulos'];
                  if (item == null || capRaw is! Map) {
                    return const SizedBox.shrink();
                  }
                  final cap = Map<String, dynamic>.from(capRaw);
                  final sagaTitulo =
                      (cap['sagas'] as Map?)?['titulo'] as String?;
                  final capTitulo = (cap['titulo'] as String?) ?? 'Capítulo';
                  final pagina = (item['pagina_atual'] as int?) ?? 1;
                  final driveFileId = (cap['drive_file_id'] as String?) ?? '';

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            theme.colorScheme.primary.withValues(alpha: 0.16),
                            AppTheme.surfaceCard,
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color:
                              theme.colorScheme.primary.withValues(alpha: 0.45),
                        ),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ReaderPage(capitulo: cap),
                            ),
                          );
                          _refresh();
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 54,
                                height: 78,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: ChapterCover(
                                    driveFileId: driveFileId,
                                    numero: cap['numero'],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primary
                                            .withValues(alpha: 0.2),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'CONTINUAR • PÁG. $pagina',
                                        style: TextStyle(
                                          fontSize: 10,
                                          letterSpacing: 0.6,
                                          fontWeight: FontWeight.w800,
                                          color: theme.colorScheme.primary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      capTitulo,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    if (sagaTitulo != null)
                                      Text(
                                        sagaTitulo,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.textMuted,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                onPressed: () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          ReaderPage(capitulo: cap),
                                    ),
                                  );
                                  _refresh();
                                },
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                ),
                                child: const Text('Ler'),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: AppTheme.textMuted,
                                ),
                                onPressed: () =>
                                    setState(() => _hideContinueBanner = true),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _recomendacoesFuture,
              builder: (context, snapshot) {
                final recs = snapshot.data ?? const [];
                if (recs.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Recomendados para você',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 200,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: recs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, index) {
                          final saga = recs[index];
                          return SizedBox(
                            width: 132,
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
                                      imageDriveId:
                                          saga['capa_drive_id'] as String?,
                                    ),
                                    const DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          stops: [0.45, 1.0],
                                          colors: [
                                            Colors.transparent,
                                            Color(0xE60A0B0E),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      left: 10,
                                      right: 10,
                                      bottom: 10,
                                      child: Text(
                                        (saga['titulo'] as String?) ?? 'Saga',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          height: 1.2,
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
                    const SizedBox(height: 24),
                  ],
                );
              },
            ),
            if (!isManga)
              FutureBuilder<Map<String, dynamic>?>(
                future: _weeklyPickFuture,
                builder: (context, snapshot) {
                  final data = snapshot.data;
                  if (data == null) return const SizedBox.shrink();
                  final saga = Map<String, dynamic>.from(data['sagas'] as Map);
                  final members = (data['progresso_membros']
                          as List<Map<String, dynamic>>?) ??
                      const [];
                  final tituloDestaque =
                      (data['titulo_destaque'] as String?) ??
                          'Leitura da Semana';
                  final desc = (data['descricao'] as String?) ?? '';

                  return Container(
                    margin: const EdgeInsets.only(bottom: 24),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceCard,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: theme.colorScheme.primary.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.auto_stories_rounded,
                                size: 18, color: theme.colorScheme.primary),
                            const SizedBox(width: 8),
                            Text(
                              tituloDestaque,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        InkWell(
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => SagaDetailPage(saga: saga),
                            ),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 58,
                                height: 84,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SmartCover(
                                    imageDriveId:
                                        saga['capa_drive_id'] as String?,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      (saga['titulo'] as String?) ?? 'Saga',
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                              fontWeight: FontWeight.bold),
                                    ),
                                    if (desc.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        desc,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.textMuted,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const Icon(Icons.chevron_right_rounded),
                            ],
                          ),
                        ),
                        if (members.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          const Text(
                            'Progresso do clube',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.textMuted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          ...members.take(5).map((m) {
                            final done =
                                (m['capitulos_concluidos'] as num?)?.toInt() ??
                                    0;
                            final total =
                                (m['total_capitulos'] as num?)?.toInt() ?? 1;
                            final pct = total > 0 ? done / total : 0.0;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 90,
                                    child: Text(
                                      (m['nome'] as String?) ?? 'Membro',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                  Expanded(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: LinearProgressIndicator(
                                        value: pct,
                                        minHeight: 6,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '$done/$total',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                      ],
                    ),
                  );
                },
              ),
            if (!isManga)
              FutureBuilder<List<Map<String, dynamic>>>(
                future: _listasFuture,
                builder: (context, snapshot) {
                  final listas = snapshot.data ?? const [];
                  if (listas.isEmpty) return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: listas.map((lista) {
                      final isReadingOrder = lista['is_ordem_leitura'] == true;
                      final links =
                          (lista['listas_sagas'] as List<dynamic>?) ?? const [];
                      final sagas = links
                          .map((l) => (l as Map)['sagas'])
                          .whereType<Map>()
                          .map((s) => Map<String, dynamic>.from(s))
                          .toList();
                      final capCountList =
                          (lista['listas_capitulos'] as List<dynamic>?) ??
                              const [];
                      final capCount = capCountList.isNotEmpty
                          ? ((capCountList.first as Map)['count'] as num?)
                                  ?.toInt() ??
                              0
                          : 0;
                      if (sagas.isEmpty && (!isReadingOrder || capCount == 0)) {
                        return const SizedBox.shrink();
                      }
                      final desc = (lista['descricao'] as String?) ?? '';

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    (lista['titulo'] as String?) ?? 'Lista',
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                ),
                                if (isReadingOrder)
                                  TextButton.icon(
                                    onPressed: () =>
                                        Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            ReadingOrderPage(lista: lista),
                                      ),
                                    ),
                                    icon: const Icon(
                                        Icons.format_list_numbered_rounded,
                                        size: 16),
                                    label: Text('Guia ($capCount cap.)'),
                                  ),
                              ],
                            ),
                            if (desc.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                desc,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textMuted,
                                ),
                              ),
                            ],
                            if (sagas.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              SizedBox(
                                height: 200,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: sagas.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: 12),
                                itemBuilder: (context, idx) {
                                  final saga = sagas[idx];
                                  return SizedBox(
                                    width: 132,
                                    child: Card(
                                      clipBehavior: Clip.antiAlias,
                                      child: InkWell(
                                        onTap: () => Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) =>
                                                SagaDetailPage(saga: saga),
                                          ),
                                        ),
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            SmartCover(
                                              imageDriveId: saga['capa_drive_id']
                                                  as String?,
                                              fallbackChapterFileId:
                                                  _firstSagaChapterFileId(saga),
                                            ),
                                            const DecoratedBox(
                                              decoration: BoxDecoration(
                                                gradient: LinearGradient(
                                                  begin: Alignment.topCenter,
                                                  end: Alignment.bottomCenter,
                                                  stops: [0.45, 1.0],
                                                  colors: [
                                                    Colors.transparent,
                                                    Color(0xE60A0B0E),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            Positioned(
                                              left: 10,
                                              right: 10,
                                              bottom: 10,
                                              child: Text(
                                                (saga['titulo'] as String?) ??
                                                    'Saga',
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  height: 1.2,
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
                            ],
                          ],
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            Text(
              isManga ? 'Mangás' : 'Editoras de HQs',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 12),
            if (isManga)
              FutureBuilder<List<Map<String, dynamic>>>(
                future: _mangaSagasFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (snapshot.hasError) {
                    return Text('Erro: ${snapshot.error}');
                  }
                  final mangas = snapshot.data ?? const [];
                  if (mangas.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Text(
                        widget.perfil.isAdmin
                            ? 'Nenhum mangá encontrado. Marque a pasta no Painel Admin e execute "Escanear Google Drive".'
                            : 'Nenhum mangá disponível ainda.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppTheme.textMuted),
                      ),
                    );
                  }
                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 200,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.72,
                    ),
                    itemCount: mangas.length,
                    itemBuilder: (context, index) {
                      final manga = mangas[index];
                      return Card(
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => SagaDetailPage(saga: manga),
                            ),
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              SmartCover(
                                imageDriveId: manga['capa_drive_id'] as String?,
                                fallbackChapterFileId:
                                    _firstSagaChapterFileId(manga),
                                fit: BoxFit.cover,
                                placeholderIcon: Icons.auto_stories_rounded,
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
                                left: 12,
                                right: 12,
                                bottom: 12,
                                child: Text(
                                  (manga['titulo'] as String?) ?? 'Mangá',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              )
            else
              FutureBuilder<List<Map<String, dynamic>>>(
              future: _editorasFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snapshot.hasError) {
                  return Text('Erro: ${snapshot.error}');
                }

                final allEditoras = snapshot.data ?? const [];
                final editoras = allEditoras
                    .where((e) => ((e['tipo'] as String?) ?? 'hq') == tipo)
                    .toList();
                if (editoras.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Text(
                      widget.perfil.isAdmin
                          ? isManga
                              ? 'Nenhuma pasta marcada como Mangá ainda. Vá em Painel Admin → Classificação das Editoras.'
                              : 'Nenhuma editora sincronizada ainda. Abra o Painel Admin e clique em "Escanear Google Drive".'
                          : isManga
                              ? 'Nenhum mangá disponível ainda.'
                              : 'O catálogo de HQs ainda está vazio.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppTheme.textMuted),
                    ),
                  );
                }

                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.78,
                  ),
                  itemCount: editoras.length,
                  itemBuilder: (context, index) {
                    final editora = editoras[index];
                    final color = AppTheme.parseHexColor(
                      editora['cor_destaque'] as String?,
                    );
                    final cover = _resolveEditoraCover(editora);
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () async {
                          widget.onAccentColorChanged(color);
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  PersonagensPage(editora: editora),
                            ),
                          );
                          widget.onAccentColorChanged(AppTheme.defaultAccent);
                        },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            SmartCover(
                              imageDriveId: cover.imageId,
                              fallbackChapterFileId: cover.chapterFileId,
                              fit: BoxFit.cover,
                              placeholderIcon: Icons.auto_stories_rounded,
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
                              top: 10,
                              right: 10,
                              child: Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: color,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.7),
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              left: 12,
                              right: 12,
                              bottom: 12,
                              child: Text(
                                (editora['nome'] as String?) ?? 'Editora',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
