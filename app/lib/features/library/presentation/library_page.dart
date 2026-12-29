import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../catalog/presentation/member_lists_page.dart';
import '../../home/presentation/inicio_page.dart';
import '../../profile/presentation/reading_diary_page.dart';
import '../../reader/presentation/reader_page.dart';
import '../data/library_service.dart';
import 'downloads_view.dart';
import 'saved_moments_sheet.dart';

enum LibraryTab {
  lendo('Lendo'),
  queroLer('Quero ler'),
  lidos('Lidos'),
  favoritos('Favoritos'),
  baixados('Baixados');

  const LibraryTab(this.label);
  final String label;
}

typedef _Item = ({Json saga, String subtitle});

/// Tudo o que é da pessoa: leituras, desejos, favoritos e downloads.
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.unreadCount,
    required this.onOpenNotifications,
    required this.onSearch,
  });

  final int unreadCount;
  final VoidCallback onOpenNotifications;
  final VoidCallback onSearch;

  @override
  State<LibraryPage> createState() => LibraryPageState();
}

class LibraryPageState extends State<LibraryPage> {
  final _service = LibraryService();
  final _downloads = GlobalKey<DownloadsViewState>();

  LibraryTab _tab = LibraryTab.lendo;
  int? _nota;
  bool _alfabetica = false;
  bool _failed = false;
  int _request = 0;
  List<SagaProgress>? _progresso;
  List<Json> _avaliacoes = const [];
  ({int lidasNoAno, int meta, int listas, int momentos})? _atalhos;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  /// Atualiza sem esconder o que já está na tela.
  Future<void> refresh() async {
    final request = ++_request;
    _downloads.currentState?.refresh();
    try {
      final (progresso, avaliacoes) = await (
        _service.loadProgress(),
        _service.loadRatings(),
      ).wait;
      if (!mounted || request != _request) return;
      setState(() {
        _progresso = progresso;
        _avaliacoes = avaliacoes;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() => _failed = _progresso == null);
    }
    try {
      final atalhos = await _service.loadShortcuts();
      if (mounted) setState(() => _atalhos = atalhos);
    } catch (_) {
      // Os atalhos funcionam sem os números.
    }
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
    await refresh();
  }

  Future<void> _openSaga(Json saga) async {
    await openSaga(context, saga);
    await refresh();
  }

  List<T> _sorted<T>(List<T> items, Json Function(T) saga) {
    if (!_alfabetica) return items;
    String key(T e) => foldText((saga(e)['titulo'] as String?) ?? '');
    return [...items]..sort((a, b) => key(a).compareTo(key(b)));
  }

  List<_Item> _gridItems() {
    if (_tab == LibraryTab.lidos) {
      return [
        for (final p in _progresso!.where((p) => p.concluida))
          (
            saga: p.saga,
            subtitle:
                '${countLabel(p.lidas, 'edição', 'edições')}, '
                '${relativeDay(p.atualizadoEm.toIso8601String())}',
          ),
      ];
    }
    final querLer = _tab == LibraryTab.queroLer;
    return [
      for (final a in _avaliacoes)
        if (a['sagas'] is Map &&
            (querLer
                ? a['favorito'] == true
                : a['nota'] == 2 || a['nota'] == 1) &&
            (querLer || _nota == null || a['nota'] == _nota))
          (
            saga: Json.from(a['sagas'] as Map),
            subtitle: querLer
                ? ((a['sagas'] as Map)['autor'] as String?) ?? ''
                : a['nota'] == 2
                ? 'Amei'
                : 'Curti',
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWideLayout(context);
    final margin = pageMargin(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: refresh,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: LayoutBuilder(
                builder: (context, box) => CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.only(top: wide ? 32 : 8, bottom: 16),
                      sliver: SliverList.list(
                        children: [
                          if (wide)
                            Padding(
                              padding: EdgeInsets.symmetric(horizontal: margin),
                              child: Text(
                                'Biblioteca',
                                style: Theme.of(context).textTheme.headlineLarge
                                    ?.copyWith(fontSize: 32),
                              ),
                            )
                          else
                            PageHeader(
                              title: 'Biblioteca',
                              actions: [
                                IconButton(
                                  tooltip: 'Buscar no acervo',
                                  icon: const Icon(Icons.search_rounded),
                                  onPressed: widget.onSearch,
                                ),
                                BellButton(
                                  count: widget.unreadCount,
                                  onPressed: widget.onOpenNotifications,
                                ),
                              ],
                            ),
                          const SizedBox(height: 16),
                          _shortcuts(margin),
                          const SizedBox(height: 20),
                          PillRow<LibraryTab>(
                            options: {
                              for (final t in LibraryTab.values) t: t.label,
                            },
                            selected: _tab,
                            onSelected: (t) => setState(() => _tab = t),
                          ),
                          if (_tab == LibraryTab.favoritos) ...[
                            const SizedBox(height: 12),
                            PillRow<int?>(
                              options: const {
                                null: 'Todos',
                                2: 'Amei',
                                1: 'Curti',
                              },
                              selected: _nota,
                              onSelected: (n) => setState(() => _nota = n),
                            ),
                          ],
                        ],
                      ),
                    ),
                    ..._content(context, box.maxWidth - margin * 2),
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _shortcuts(double margin) {
    final a = _atalhos;
    final itens = [
      (
        Icons.menu_book_outlined,
        'Diário',
        a == null
            ? ''
            : a.meta > 0
            ? '${a.lidasNoAno} de ${a.meta}'
            : '${a.lidasNoAno} no ano',
        () => _push(const ReadingDiaryPage()),
      ),
      (
        Icons.format_list_bulleted_rounded,
        'Listas',
        a == null ? '' : '${a.listas} do clube',
        () => _push(const MemberListsPage()),
      ),
      (
        Icons.bookmark_border_rounded,
        'Momentos',
        a == null ? '' : countLabel(a.momentos, 'marcado', 'marcados'),
        () => showSavedMomentsSheet(context),
      ),
    ];
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: margin),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, (icon, titulo, detalhe, abrir))
                in itens.indexed) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(
                child: Material(
                  color: AppTheme.surfaceCard,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: abrir,
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(icon, size: 22, color: AppTheme.textMuted),
                          const SizedBox(height: 10),
                          Text(
                            titulo,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            detalhe,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context, double width) {
    if (_tab == LibraryTab.baixados) {
      return [
        SliverToBoxAdapter(
          child: DownloadsView(key: _downloads, onExplore: widget.onSearch),
        ),
      ];
    }
    if (_failed) {
      return [SliverToBoxAdapter(child: MessageState.error(onRetry: refresh))];
    }
    if (_progresso == null) {
      return const [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      ];
    }

    final margin = pageMargin(context);
    final padding = EdgeInsets.symmetric(horizontal: margin);
    if (_tab == LibraryTab.lendo) {
      final lendo = _sorted(
        _progresso!.where((p) => !p.concluida).toList(),
        (p) => p.saga,
      );
      if (lendo.isEmpty) return [_empty()];
      return [
        _sortBar(lendo.length),
        SliverPadding(
          padding: padding,
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: width >= 760 ? 2 : 1,
              crossAxisSpacing: 40,
              mainAxisSpacing: 18,
              mainAxisExtent: 90,
            ),
            itemCount: lendo.length,
            itemBuilder: (context, i) => _ReadingRow(
              progress: lendo[i],
              onOpen: () => _openSaga(lendo[i].saga),
              onRead: () => _push(ReaderPage(capitulo: lendo[i].atual!)),
            ),
          ),
        ),
      ];
    }

    final itens = _sorted(_gridItems(), (e) => e.saga);
    if (itens.isEmpty) return [_empty()];
    return [
      _sortBar(itens.length),
      SliverPadding(
        padding: padding,
        sliver: SliverGrid.builder(
          gridDelegate: sagaGridDelegate(context, width),
          itemCount: itens.length,
          itemBuilder: (context, i) => SagaCard(
            saga: itens[i].saga,
            subtitle: itens[i].subtitle,
            onTap: () => _openSaga(itens[i].saga),
          ),
        ),
      ),
    ];
  }

  Widget _sortBar(int count) => SliverToBoxAdapter(
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        pageMargin(context),
        0,
        pageMargin(context) - 12,
        4,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              countLabel(count, 'saga', 'sagas'),
              style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
            ),
          ),
          TextButton.icon(
            onPressed: () => setState(() => _alfabetica = !_alfabetica),
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.textPrimary,
              minimumSize: const Size(48, 48),
            ),
            icon: const Icon(Icons.sort_rounded, size: 20),
            label: Text(_alfabetica ? 'A a Z' : 'Mais recentes'),
          ),
        ],
      ),
    ),
  );

  Widget _empty() {
    final (titulo, texto) = switch (_tab) {
      LibraryTab.queroLer => (
        'Guarde aqui o que quer ler depois',
        'Toque em Quero Ler na página de uma saga e ela aparece nesta lista.',
      ),
      LibraryTab.lidos => (
        'Nenhuma saga terminada ainda',
        'Quando você ler todas as edições de uma saga, ela aparece aqui.',
      ),
      LibraryTab.favoritos => (
        'Seus favoritos ficam aqui',
        'Marque Amei ou Curti na página de uma saga.',
      ),
      _ => (
        'Nada em andamento',
        'Abra uma edição e ela aparece aqui, na página em que você parou.',
      ),
    };
    return SliverToBoxAdapter(
      child: MessageState(
        icon: Icons.bookmark_border_rounded,
        title: titulo,
        message: texto,
        action: 'Procurar uma leitura',
        onAction: widget.onSearch,
      ),
    );
  }
}

class _ReadingRow extends StatelessWidget {
  const _ReadingRow({
    required this.progress,
    required this.onOpen,
    required this.onRead,
  });

  final SagaProgress progress;
  final VoidCallback onOpen;
  final VoidCallback onRead;

  @override
  Widget build(BuildContext context) {
    final p = progress;
    return Row(
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onOpen,
            child: Row(
              children: [
                SagaCover(
                  saga: p.saga,
                  width: 60,
                  radius: 8,
                  chapterFileId: p.atual!['drive_file_id'] as String?,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(
                        child: Text(
                          (p.saga['titulo'] as String?) ?? 'Saga',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            height: 1.25,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        p.pagina == null
                            ? editionOfTotal(p)
                            : '${editionOfTotal(p)}, página ${p.pagina}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          color: AppTheme.textMuted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Semantics(
                        label: '${p.lidas} de ${p.total} lidas',
                        child: ThinProgress(
                          p.total == 0 ? 0 : p.lidas / p.total,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 14),
        OutlinedButton(
          onPressed: onRead,
          style: secondaryButtonStyle,
          child: const Text('Ler'),
        ),
      ],
    );
  }
}
