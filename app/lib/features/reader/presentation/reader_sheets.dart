import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../data/comic_book.dart';
import 'reader_controls.dart';

enum ReaderMode { single, doublePage, webtoon }

enum ReaderDirection { western, manga, automatic }

Future<void> showReaderSheet(BuildContext context, WidgetBuilder builder) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surfaceCard,
    constraints: const BoxConstraints(maxWidth: 560),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: builder,
  );
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        IconButton(
          tooltip: 'Fechar',
          style: IconButton.styleFrom(
            backgroundColor: AppTheme.surfaceElevated,
            fixedSize: const Size(44, 44),
          ),
          icon: const Icon(Icons.close_rounded, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// Grade de páginas. As que ainda não chegaram aparecem como espaço vazio, em
/// vez de baixar o capítulo inteiro só para montar as miniaturas.
class PagesSheet extends StatefulWidget {
  const PagesSheet({
    super.key,
    required this.book,
    required this.pageCount,
    required this.currentPage,
    required this.bookmarks,
    required this.onSelected,
  });

  /// Nulo em PDF, que não tem miniaturas.
  final ComicBook? book;
  final int pageCount;
  final int currentPage;
  final List<int> bookmarks;
  final ValueChanged<int> onSelected;

  @override
  State<PagesSheet> createState() => _PagesSheetState();
}

class _PagesSheetState extends State<PagesSheet> {
  static const _spacing = 10.0;
  static const _labelHeight = 24.0;

  bool _onlyBookmarked = false;
  ScrollController? _scroll;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  bool _isReady(int index) {
    final book = widget.book;
    return book != null &&
        (!book.isRemote || book.getCachedPage(index) != null);
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final String subtitle;
    if (book != null && book.isRemote) {
      var ready = 0;
      for (var i = 0; i < widget.pageCount; i++) {
        if (_isReady(i)) ready++;
      }
      subtitle = '$ready de ${widget.pageCount} prontas para ler';
    } else {
      subtitle = widget.pageCount == 1 ? '1 página' : '${widget.pageCount} páginas';
    }
    final pages = _onlyBookmarked
        ? widget.bookmarks
        : [for (var i = 1; i <= widget.pageCount; i++) i];

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.82,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _SheetHeader(title: 'Páginas', subtitle: subtitle),
            if (widget.bookmarks.isNotEmpty) ...[
              const SizedBox(height: 10),
              FilterChip(
                label: Text('Só marcadas (${widget.bookmarks.length})'),
                selected: _onlyBookmarked,
                onSelected: (v) => setState(() {
                  _onlyBookmarked = v;
                  if (_scroll?.hasClients ?? false) _scroll!.jumpTo(0);
                }),
              ),
            ],
            const SizedBox(height: 14),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final columns = box.maxWidth >= 480 ? 5 : 4;
                  final width =
                      (box.maxWidth - _spacing * (columns - 1)) / columns;
                  final height = width * 1.5 + _labelHeight;
                  // Abre já na linha da página atual, com uma linha acima.
                  _scroll ??= ScrollController(
                    initialScrollOffset:
                        (((widget.currentPage - 1) ~/ columns) - 1)
                                .clamp(0, 1 << 30) *
                            (height + _spacing),
                  );
                  return GridView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.only(bottom: 24),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: _spacing,
                      mainAxisSpacing: _spacing,
                      mainAxisExtent: height,
                    ),
                    itemCount: pages.length,
                    itemBuilder: (_, i) => _buildTile(pages[i], width),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTile(int page, double width) {
    final book = widget.book;
    final current = page == widget.currentPage;
    final marked = widget.bookmarks.contains(page);
    final accent = Theme.of(context).colorScheme.primary;
    final ready = _isReady(page - 1);
    return Semantics(
      button: true,
      selected: current,
      label: 'Ir para a página $page${marked ? ', marcada' : ''}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          Navigator.of(context).pop();
          widget.onSelected(page);
        },
        child: Column(
          children: [
            Expanded(
              child: Container(
                width: width,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(8),
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: current ? accent : Colors.transparent,
                    width: 3,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (book != null && ready)
                      _Thumbnail(book: book, index: page - 1)
                    else if (book != null)
                      const Icon(
                        Icons.download_rounded,
                        size: 20,
                        color: AppTheme.textMuted,
                      ),
                    if (marked)
                      Positioned(
                        top: -4,
                        right: 4,
                        child: Icon(
                          Icons.bookmark_rounded,
                          size: 26,
                          color: accent,
                          shadows: const [
                            Shadow(color: Colors.black54, blurRadius: 4),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SizedBox(
              height: _labelHeight,
              child: Center(
                child: Text(
                  '$page',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color:
                        current ? AppTheme.textPrimary : AppTheme.textMuted,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Thumbnail extends StatefulWidget {
  const _Thumbnail({required this.book, required this.index});

  final ComicBook book;
  final int index;

  @override
  State<_Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<_Thumbnail> {
  late final Future<Uint8List> _bytes = _load();

  Future<Uint8List> _load() async =>
      widget.book.getCachedPage(widget.index) ??
      await widget.book.getPage(widget.index);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) return const SizedBox.shrink();
        return Image.memory(
          bytes,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          cacheWidth: 240,
          gaplessPlayback: true,
        );
      },
    );
  }
}

class ReaderSettingsSheet extends StatelessWidget {
  const ReaderSettingsSheet({
    super.key,
    required this.sagaTitle,
    required this.isPdf,
    required this.mode,
    required this.onMode,
    required this.direction,
    required this.onDirection,
    required this.dimmer,
    required this.onDimmer,
    required this.onDimmerEnd,
    required this.tapZones,
    required this.onTapZones,
    required this.volumeKeys,
    required this.onVolumeKeys,
    required this.keepScreenOn,
    required this.onKeepScreenOn,
    required this.splitDouble,
    required this.onSplitDouble,
    required this.onUseEverywhere,
    required this.onShare,
  });

  final String? sagaTitle;
  final bool isPdf;
  final ReaderMode mode;
  final ValueChanged<ReaderMode> onMode;
  final ReaderDirection direction;
  final ValueChanged<ReaderDirection> onDirection;
  final double dimmer;
  final ValueChanged<double> onDimmer;
  final ValueChanged<double> onDimmerEnd;
  final bool tapZones;
  final ValueChanged<bool> onTapZones;
  final bool volumeKeys;
  final ValueChanged<bool> onVolumeKeys;
  final bool keepScreenOn;
  final ValueChanged<bool> onKeepScreenOn;
  final bool splitDouble;
  final ValueChanged<bool> onSplitDouble;
  final VoidCallback? onUseEverywhere;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final webtoon = mode == ReaderMode.webtoon;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _SheetHeader(
            title: 'Ajustes de leitura',
            subtitle: sagaTitle == null
                ? 'Páginas e sentido valem para esta saga'
                : 'Páginas e sentido valem para $sagaTitle',
          ),
          const SizedBox(height: 18),
          _Choice<ReaderMode>(
            label: 'Como ver as páginas',
            options: {
              ReaderMode.single: 'Uma',
              if (!isPdf) ReaderMode.doublePage: 'Duas',
              ReaderMode.webtoon: 'Contínua',
            },
            selected: mode,
            onSelected: onMode,
          ),
          if (!isPdf && !webtoon) ...[
            const SizedBox(height: 18),
            _Choice<ReaderDirection>(
              label: 'Sentido da leitura',
              options: const {
                ReaderDirection.western: 'Ocidental',
                ReaderDirection.manga: 'Mangá',
                ReaderDirection.automatic: 'Automático',
              },
              selected: direction,
              onSelected: onDirection,
            ),
          ],
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Escurecer a tela', style: _labelStyle),
              Text(
                '${(dimmer * 100).round()}%',
                style: _labelStyle.copyWith(color: AppTheme.textMuted),
              ),
            ],
          ),
          Slider(
            value: dimmer,
            max: 0.8,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            inactiveColor: const Color(0xFF474E63),
            semanticFormatterCallback: (v) => '${(v * 100).round()}%',
            onChanged: onDimmer,
            onChangeEnd: onDimmerEnd,
          ),
          const SizedBox(height: 8),
          if (!webtoon && !isPdf)
            _Toggle('Tocar nas laterais vira a página', tapZones, onTapZones),
          if (isAndroid) ...[
            _Toggle(
              'Botões de volume viram a página',
              volumeKeys,
              onVolumeKeys,
            ),
            _Toggle(
              'Manter a tela ligada',
              keepScreenOn,
              onKeepScreenOn,
              hint: 'Pode apagar depois de 5 minutos sem toque',
            ),
          ],
          if (!isPdf && mode == ReaderMode.single)
            _Toggle(
              'Dividir páginas duplas em duas',
              splitDouble,
              onSplitDouble,
            ),
          const Divider(height: 1),
          const SizedBox(height: 18),
          OutlinedButton(
            onPressed: onUseEverywhere,
            style: readerSecondaryButton,
            child: const Text('Usar em todas as sagas'),
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: onShare,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 48),
              foregroundColor: AppTheme.textPrimary,
            ),
            icon: const Icon(Icons.share_rounded, size: 18),
            label: const Text('Compartilhar esta página'),
          ),
        ],
      ),
    );
  }
}

const _labelStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);

class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: _labelStyle),
        const SizedBox(height: 8),
        Row(
          spacing: 8,
          children: [
            for (final MapEntry(key: value, value: text) in options.entries)
              Expanded(
                child: Semantics(
                  button: true,
                  inMutuallyExclusiveGroup: true,
                  selected: value == selected,
                  child: Material(
                    color: AppTheme.surfaceElevated,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        width: 2,
                        color: value == selected
                            ? accent
                            : AppTheme.borderHairline,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => onSelected(value),
                      child: Container(
                        height: 48,
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            text,
                            style: _labelStyle.copyWith(
                              color: value == selected
                                  ? AppTheme.textPrimary
                                  : AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle(this.label, this.value, this.onChanged, {this.hint});

  final String label;
  final String? hint;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const Divider(height: 1),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(label, style: const TextStyle(fontSize: 15)),
          subtitle: hint == null
              ? null
              : Text(
                  hint!,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppTheme.textMuted,
                  ),
                ),
          value: value,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
