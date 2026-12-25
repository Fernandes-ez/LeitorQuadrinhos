import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/services/update_service.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/club_emblem.dart';
import '../../../shared/widgets/features_onboarding_sheet.dart';
import '../../auth/data/device_service.dart';
import '../../chat/presentation/chat_groups_page.dart';
import '../../feed/presentation/feed_page.dart';
import '../../library/presentation/library_page.dart';
import '../../notifications/presentation/notifications_page.dart';
import '../../profile/presentation/profile_page.dart';
import '../../search/presentation/search_page.dart';
import 'inicio_page.dart';

/// Seções do app. Buscar e Avisos só têm lugar próprio no menu lateral; no
/// celular, abrem por cima da tela atual.
enum HomeSection {
  inicio('Início', Icons.home_outlined, Icons.home_rounded),
  buscar('Buscar', Icons.search_rounded, Icons.search_rounded, wideOnly: true),
  biblioteca(
    'Biblioteca',
    Icons.collections_bookmark_outlined,
    Icons.collections_bookmark_rounded,
  ),
  feed('Feed', Icons.dynamic_feed_outlined, Icons.dynamic_feed_rounded),
  chat('Chat', Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded),
  avisos(
    'Avisos',
    Icons.notifications_outlined,
    Icons.notifications_rounded,
    wideOnly: true,
  ),
  perfil('Perfil', Icons.person_outline_rounded, Icons.person_rounded);

  const HomeSection(
    this.label,
    this.icon,
    this.selectedIcon, {
    this.wideOnly = false,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool wideOnly;
}

/// Estrutura principal: barra inferior no celular, menu lateral no computador.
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
  final _inicio = GlobalKey<InicioPageState>();
  final _biblioteca = GlobalKey<LibraryPageState>();

  HomeSection _section = HomeSection.inicio;

  /// Seções que continuam montadas, com a rolagem e os dados no lugar.
  final _kept = {HomeSection.inicio};
  String? _buscaTipo;
  int _buscaVersao = 0;
  int _unreadNotifications = 0;
  int _unreadChatGroups = 0;
  DateTime? _previousNotifLastSeen;

  @override
  void initState() {
    super.initState();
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

  void _select(HomeSection section) {
    final previous = _section;
    setState(() {
      _section = section;
      if (section == HomeSection.inicio ||
          section == HomeSection.biblioteca ||
          section == HomeSection.feed) {
        _kept.add(section);
      }
    });
    if (previous == HomeSection.chat || section == HomeSection.chat) {
      _loadUnreadChat();
    }
    if (section == previous) return;
    // Na primeira visita, a própria tela carrega os dados.
    if (section == HomeSection.inicio) _inicio.currentState?.refresh();
    if (section == HomeSection.biblioteca) _biblioteca.currentState?.refresh();
    if (section != HomeSection.avisos) _loadUnreadNotifications();
  }

  void _refreshCurrent() {
    if (!mounted) return;
    if (_section == HomeSection.inicio) _inicio.currentState?.refresh();
    if (_section == HomeSection.biblioteca) _biblioteca.currentState?.refresh();
  }

  Future<void> _openSearch({String? tipo}) async {
    if (isWideLayout(context)) {
      _buscaTipo = tipo;
      _buscaVersao++;
      _select(HomeSection.buscar);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SearchPage(
          initialTipo: tipo,
          autofocus: tipo == null,
          onAccentColorChanged: widget.onAccentColorChanged,
        ),
      ),
    );
    _refreshCurrent();
  }

  Widget _notifications() => NotificationsPage(
    previousLastSeen: _previousNotifLastSeen,
    onLoaded: () {
      if (mounted && _unreadNotifications > 0) {
        setState(() => _unreadNotifications = 0);
      }
    },
  );

  Future<void> _openNotifications() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Avisos')),
          body: _notifications(),
        ),
      ),
    );
    await _loadUnreadNotifications();
    _refreshCurrent();
  }

  int _badge(HomeSection s) => switch (s) {
    HomeSection.chat => _unreadChatGroups,
    HomeSection.avisos => _unreadNotifications,
    _ => 0,
  };

  Widget _page(HomeSection s) => switch (s) {
    HomeSection.inicio => InicioPage(
      key: _inicio,
      userId: widget.perfil.id,
      unreadCount: _unreadNotifications,
      onOpenNotifications: _openNotifications,
      onSearch: _openSearch,
    ),
    HomeSection.buscar => SearchPage(
      key: ValueKey(_buscaVersao),
      embedded: true,
      initialTipo: _buscaTipo,
      autofocus: _buscaTipo == null,
      onAccentColorChanged: widget.onAccentColorChanged,
    ),
    HomeSection.biblioteca => LibraryPage(
      key: _biblioteca,
      unreadCount: _unreadNotifications,
      onOpenNotifications: _openNotifications,
      onSearch: _openSearch,
    ),
    HomeSection.feed => const FeedPage(),
    HomeSection.chat => const ChatGroupsPage(),
    HomeSection.avisos => _titled('Avisos', _notifications()),
    HomeSection.perfil => _titled(
      'Perfil',
      ProfilePage(
        perfil: widget.perfil,
        onCatalogChanged: () => _inicio.currentState?.refresh(),
      ),
    ),
  };

  Widget _titled(String title, Widget body) => Scaffold(
    appBar: AppBar(titleSpacing: 20, title: Text(title)),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: body,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final wide = isWideLayout(context);
    // Ao estreitar a janela, Buscar e Avisos deixam de existir no menu.
    final section = !wide && _section.wideOnly ? HomeSection.inicio : _section;
    final body = IndexedStack(
      index: section.index,
      sizing: StackFit.expand,
      children: [
        for (final s in HomeSection.values)
          s == section || _kept.contains(s)
              ? TickerMode(enabled: s == section, child: _page(s))
              : const SizedBox.shrink(),
      ],
    );

    return PopScope(
      canPop: section == HomeSection.inicio,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(HomeSection.inicio);
      },
      child: Scaffold(
        body: wide
            ? Row(
                children: [
                  _SideMenu(
                    selected: section,
                    badge: _badge,
                    onSelect: _select,
                  ),
                  Expanded(child: body),
                ],
              )
            : body,
        bottomNavigationBar: wide ? null : _bottomBar(section),
      ),
    );
  }

  Widget _bottomBar(HomeSection section) {
    final sections = HomeSection.values.where((s) => !s.wideOnly).toList();
    Widget icon(HomeSection s, IconData data) => Badge.count(
      isLabelVisible: _badge(s) > 0,
      count: _badge(s),
      backgroundColor: AppTheme.textPrimary,
      textColor: AppTheme.bgInk,
      child: Icon(data),
    );
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppTheme.borderHairline)),
      ),
      child: NavigationBar(
        selectedIndex: sections.indexOf(section),
        onDestinationSelected: (i) => _select(sections[i]),
        destinations: [
          for (final s in sections)
            NavigationDestination(
              icon: icon(s, s.icon),
              selectedIcon: icon(s, s.selectedIcon),
              label: s.label,
            ),
        ],
      ),
    );
  }
}

class _SideMenu extends StatelessWidget {
  const _SideMenu({
    required this.selected,
    required this.badge,
    required this.onSelect,
  });

  final HomeSection selected;
  final int Function(HomeSection) badge;
  final ValueChanged<HomeSection> onSelect;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surfaceCard,
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: 224,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 20),
                child: Row(
                  children: [
                    const ClubEmblem(size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Alexandria',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                  ],
                ),
              ),
              for (final s in HomeSection.values) _item(context, s),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, HomeSection s) {
    final active = s == selected;
    final color = active ? Colors.white : AppTheme.textMuted;
    final count = badge(s);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        button: true,
        selected: active,
        child: Material(
          color: active
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onSelect(s),
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Icon(
                    active ? s.selectedIcon : s.icon,
                    size: 22,
                    color: color,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      s.label,
                      style: TextStyle(
                        fontSize: 15,
                        color: color,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                      ),
                    ),
                  ),
                  if (count > 0)
                    Badge.count(
                      count: count,
                      backgroundColor: AppTheme.textPrimary,
                      textColor: AppTheme.bgInk,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
