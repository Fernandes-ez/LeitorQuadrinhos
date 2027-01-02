import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/services/update_service.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/club_emblem.dart';
import '../../../shared/widgets/features_onboarding_sheet.dart';
import '../../admin/presentation/admin_page.dart';
import '../../auth/data/device_service.dart';
import '../../chat/data/chat_service.dart';
import '../../chat/presentation/chat_groups_page.dart';
import '../../chat/presentation/chat_room_page.dart';
import '../../feed/presentation/feed_page.dart';
import '../../feed/presentation/post_page.dart';
import '../../library/presentation/library_page.dart';
import '../../notifications/data/notices_service.dart';
import '../../notifications/data/push_service.dart';
import '../../notifications/presentation/notifications_page.dart';
import '../../notifications/presentation/push_settings.dart';
import '../../profile/presentation/profile_page.dart';
import '../../profile/presentation/public_profile_page.dart';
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
  final _feed = GlobalKey<FeedPageState>();

  HomeSection _section = HomeSection.inicio;

  /// Seções que continuam montadas, com a rolagem e os dados no lugar.
  final _kept = {HomeSection.inicio};
  String? _buscaTipo;
  int _buscaVersao = 0;
  int _unreadNotifications = 0;
  int _unreadChatGroups = 0;

  /// Muda quando a pessoa edita o perfil.
  late String _nome = widget.perfil.nome;

  /// Quando os avisos foram contados pela última vez.
  DateTime? _countedAt;

  @override
  void initState() {
    super.initState();
    _loadUnreadNotifications();
    _loadUnreadChat();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) await UpdateService.checkForUpdate(context);
      if (mounted) await showFeaturesOnboardingIfNeeded(context);
      if (mounted) await offerPushIfNeeded(context);
    });
    PushService.instance.refresh();
    PushService.instance.destination.addListener(_openPushDestination);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _openPushDestination(),
    );
  }

  @override
  void dispose() {
    PushService.instance.destination.removeListener(_openPushDestination);
    super.dispose();
  }

  /// Abre, por cima do que estiver na tela, o que a notificação tocada mostra.
  Future<void> _openPushDestination() async {
    final destino = PushService.instance.destination.value;
    if (destino == null || !mounted) return;
    PushService.instance.destination.value = null;
    final corte = destino.indexOf(':');
    final tipo = corte < 0 ? destino : destino.substring(0, corte);
    final id = destino.substring(corte + 1);
    try {
      final Widget? tela = switch (tipo) {
        'admin' when widget.perfil.isAdmin => const AdminPage(),
        'post' => PostPage.byId(id),
        'pessoa' => PublicProfilePage(userId: id),
        'chat' => ChatRoomPage(
          grupo: (await ChatService().load(withActivity: false)).minhas
              .firstWhere((c) => c.id == id)
              .grupo,
        ),
        _ => null,
      };
      if (tipo == 'saga') {
        final saga = await Supabase.instance.client
            .from('sagas')
            .select()
            .eq('id', id)
            .single();
        if (mounted) await openSaga(context, saga);
      } else if (tipo == 'avisos') {
        await _openNotifications();
      } else if (tela != null && mounted) {
        await Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => tela));
        await _loadUnreadChat();
      }
    } catch (_) {
      // Já não existe ou está sem internet: fica a tela em que a pessoa está.
    }
  }

  Future<void> _loadUnreadChat() async {
    final count = await ChatService().countUnread();
    if (!mounted) return;
    setState(() => _unreadChatGroups = count);
  }

  /// Conta os avisos novos, no máximo uma vez por minuto ao trocar de tela.
  Future<void> _loadUnreadNotifications({bool force = false}) async {
    final agora = DateTime.now();
    final ultima = _countedAt;
    if (!force &&
        ultima != null &&
        agora.difference(ultima) < const Duration(minutes: 1)) {
      return;
    }
    _countedAt = agora;
    final count = await NoticesService().countNew();
    if (mounted) setState(() => _unreadNotifications = count);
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
    if (section == HomeSection.feed) _feed.currentState?.refresh();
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
    onLoaded: () {
      if (mounted && _unreadNotifications > 0) {
        setState(() => _unreadNotifications = 0);
      }
    },
    onSearch: () {
      if (!isWideLayout(context)) Navigator.of(context).pop();
      _openSearch();
    },
  );

  Future<void> _openNotifications() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Avisos')),
          body: SafeArea(top: false, child: _notifications()),
        ),
      ),
    );
    await _loadUnreadNotifications(force: true);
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
    HomeSection.feed => FeedPage(
      key: _feed,
      userName: _nome,
      unreadCount: _unreadNotifications,
      onOpenNotifications: _openNotifications,
    ),
    HomeSection.chat => ChatGroupsPage(
      unreadCount: _unreadNotifications,
      onOpenNotifications: _openNotifications,
      onRead: _loadUnreadChat,
    ),
    HomeSection.avisos => Scaffold(
      appBar: AppBar(
        toolbarHeight: 84,
        titleSpacing: 40,
        title: Text(
          'Avisos',
          style: Theme.of(context).textTheme.headlineLarge
              ?.copyWith(fontSize: 32),
        ),
      ),
      body: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: _notifications(),
        ),
      ),
    ),
    HomeSection.perfil => ProfilePage(
      perfil: widget.perfil,
      onNameChanged: (nome) => setState(() => _nome = nome),
      unreadCount: _unreadNotifications,
      onOpenNotifications: _openNotifications,
      onCatalogChanged: () => _inicio.currentState?.refresh(),
    ),
  };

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
                  Expanded(
                    child: SafeArea(top: false, left: false, child: body),
                  ),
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
