import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

typedef WebtoonPageBuilder = Widget Function(
  BuildContext context,
  int index,
  double placeholderHeight,
  VoidCallback onReady,
);

/// Rolagem contínua de páginas com altura desconhecida até a imagem abrir.
///
/// A lista cresce para cima e para baixo a partir de uma página âncora. Assim,
/// abrir na página salva ou pular para outra não depende de estimar a altura
/// total, que muda enquanto as imagens carregam.
class WebtoonView extends StatefulWidget {
  const WebtoonView({
    super.key,
    required this.pageCount,
    required this.initialPage,
    required this.pageBuilder,
    required this.footer,
    required this.onPageChanged,
    required this.onReachedEnd,
    this.maxPageWidth = 800,
  });

  final int pageCount;

  /// Página inicial, contada a partir de 1.
  final int initialPage;
  final WebtoonPageBuilder pageBuilder;
  final Widget footer;
  final ValueChanged<int> onPageChanged;

  /// Chamado quando a pessoa rola até o fim da última página já carregada.
  final VoidCallback onReachedEnd;
  final double maxPageWidth;

  @override
  State<WebtoonView> createState() => WebtoonViewState();
}

class WebtoonViewState extends State<WebtoonView> {
  final _controller = ScrollController();
  final Map<int, BuildContext> _mounted = {};
  final Map<int, double> _heights = {};
  final Set<int> _ready = {};
  late int _anchor;
  late int _page;
  double _pageWidth = 0;
  bool _userScrolled = false;
  bool _checkScheduled = false;

  @override
  void initState() {
    super.initState();
    _anchor = (widget.initialPage - 1).clamp(0, widget.pageCount - 1);
    _page = _anchor + 1;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void jumpToPage(int page) {
    setState(() {
      _anchor = (page - 1).clamp(0, widget.pageCount - 1);
      _page = _anchor + 1;
      _userScrolled = false;
    });
    if (_controller.hasClients) _controller.jumpTo(0);
  }

  /// Rola uma fração da altura visível; negativo volta.
  void scrollByViewport(double fraction) {
    if (!_controller.hasClients) return;
    final pos = _controller.position;
    _userScrolled = true;
    _controller.animateTo(
      (pos.pixels + pos.viewportDimension * fraction).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      ),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      _userScrolled = true;
    }
    _scheduleCheck();
    return false;
  }

  void _scheduleCheck() {
    if (_checkScheduled) return;
    _checkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      if (mounted) _checkPosition();
    });
  }

  void _checkPosition() {
    final viewport = context.findRenderObject() as RenderBox?;
    if (viewport == null || !viewport.hasSize || !_userScrolled) return;

    final readingLine = viewport.size.height * 0.35;
    var page = _page;
    var reachedEnd = false;
    for (final MapEntry(key: index, value: ctx) in _mounted.entries) {
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      final bottom = top + box.size.height;
      if (top <= readingLine && bottom > readingLine) page = index + 1;
      if (index == widget.pageCount - 1 &&
          _ready.contains(index) &&
          bottom <= viewport.size.height + 8) {
        reachedEnd = true;
      }
    }
    if (reachedEnd) page = widget.pageCount;

    if (page != _page) {
      _page = page;
      widget.onPageChanged(page);
    }
    if (reachedEnd) widget.onReachedEnd();
  }

  void _onPageReady(int index) {
    if (!mounted || !_ready.add(index)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _mounted[index]?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) _heights[index] = box.size.height;
    });
    _scheduleCheck();
  }

  double _placeholderHeight(int index) {
    final known = _heights[index];
    if (known != null) return known;
    if (_heights.isEmpty) return _pageWidth * 1.5;
    return _heights.values.reduce((a, b) => a + b) / _heights.length;
  }

  Widget _buildPage(BuildContext context, int index) {
    return Center(
      key: ValueKey('webtoon_page_$index'),
      child: SizedBox(
        width: _pageWidth,
        child: _MountedPage(
          onMount: (ctx) => _mounted[index] = ctx,
          onUnmount: (ctx) {
            if (_mounted[index] == ctx) _mounted.remove(index);
          },
          child: Builder(
            builder: (context) => widget.pageBuilder(
              context,
              index,
              _placeholderHeight(index),
              () => _onPageReady(index),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(constraints.maxWidth, widget.maxPageWidth);
        if (width != _pageWidth) {
          _pageWidth = width;
          _heights.clear();
        }
        final anchorKey = ValueKey('webtoon_from_$_anchor');
        return NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: CustomScrollView(
            controller: _controller,
            center: anchorKey,
            // ignore: deprecated_member_use
            cacheExtent: 1500,
            slivers: [
              SliverList.builder(
                key: ValueKey('webtoon_before_$_anchor'),
                itemCount: _anchor,
                itemBuilder: (context, i) =>
                    _buildPage(context, _anchor - 1 - i),
              ),
              SliverList.builder(
                key: anchorKey,
                itemCount: widget.pageCount - _anchor,
                itemBuilder: (context, i) => _buildPage(context, _anchor + i),
              ),
              SliverToBoxAdapter(
                child: Center(
                  child: SizedBox(width: _pageWidth, child: widget.footer),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MountedPage extends StatefulWidget {
  const _MountedPage({
    required this.onMount,
    required this.onUnmount,
    required this.child,
  });

  final ValueChanged<BuildContext> onMount;
  final ValueChanged<BuildContext> onUnmount;
  final Widget child;

  @override
  State<_MountedPage> createState() => _MountedPageState();
}

class _MountedPageState extends State<_MountedPage> {
  @override
  void initState() {
    super.initState();
    widget.onMount(context);
  }

  @override
  void dispose() {
    widget.onUnmount(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
