import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../features/catalog/presentation/saga_detail_page.dart';
import 'smart_cover.dart';

/// A partir desta largura o app usa o menu lateral.
const wideLayoutWidth = 900.0;

bool isWideLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= wideLayoutWidth;

/// Margem lateral das telas principais.
double pageMargin(BuildContext context) => isWideLayout(context) ? 40 : 20;

/// Arquivo do primeiro capítulo, usado quando a saga não tem capa própria.
String? firstChapterFileId(Map<String, dynamic> saga) {
  final caps = (saga['capitulos'] as List<dynamic>?) ?? const [];
  if (caps.isEmpty) return null;
  return (caps.first as Map)['drive_file_id'] as String?;
}

Future<void> openSaga(BuildContext context, Map<String, dynamic> saga) =>
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => SagaDetailPage(saga: saga)));

class SagaCover extends StatelessWidget {
  const SagaCover({
    super.key,
    required this.saga,
    this.width,
    this.radius = 12,
    this.chapterFileId,
  });

  final Map<String, dynamic> saga;
  final double? width;
  final double radius;

  /// Capítulo que serve de capa quando a saga não tem uma.
  final String? chapterFileId;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: SmartCover(
            imageDriveId: saga['capa_drive_id'] as String?,
            fallbackChapterFileId: firstChapterFileId(saga) ?? chapterFileId,
          ),
        ),
      ),
    );
  }
}

/// Capa com título e uma linha de apoio embaixo.
class SagaCard extends StatelessWidget {
  const SagaCard({
    super.key,
    required this.saga,
    this.subtitle = '',
    this.chapterFileId,
    this.onTap,
  });

  final Map<String, dynamic> saga;
  final String subtitle;
  final String? chapterFileId;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap ?? () => openSaga(context, saga),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SagaCover(saga: saga, chapterFileId: chapterFileId),
          const SizedBox(height: 8),
          Text(
            (saga['titulo'] as String?) ?? 'Saga',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 14,
              height: 1.3,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (subtitle.isNotEmpty)
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
            ),
        ],
      ),
    );
  }
}

/// Altura do texto de um [SagaCard], com o tamanho de letra do aparelho.
double sagaCardTextHeight(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  return 12 + scaler.scale(14) * 1.3 * 2 + scaler.scale(13) * 1.6;
}

/// Fileira horizontal de capas. No computador, o número de capas acompanha a
/// largura da tela.
class SagaShelf extends StatelessWidget {
  const SagaShelf({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    const gap = 14.0;
    final margin = pageMargin(context);
    return LayoutBuilder(
      builder: (context, box) {
        var width = 124.0;
        if (isWideLayout(context)) {
          final inner = box.maxWidth - margin * 2;
          final columns = ((inner + gap) / (150 + gap)).floor().clamp(1, 12);
          width = (inner - gap * (columns - 1)) / columns;
        }
        return SizedBox(
          height: width * 1.5 + sagaCardTextHeight(context),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: margin),
            itemCount: itemCount,
            separatorBuilder: (_, _) => const SizedBox(width: gap),
            itemBuilder: (context, i) =>
                SizedBox(width: width, child: itemBuilder(context, i)),
          ),
        );
      },
    );
  }
}

/// Grade de [SagaCard] com três colunas no celular.
SliverGridDelegate sagaGridDelegate(BuildContext context, double width) {
  const gap = 14.0;
  final columns = isWideLayout(context)
      ? ((width + gap) / (150 + gap)).floor().clamp(2, 12)
      : (width / 110).floor().clamp(2, 6);
  final cell = (width - gap * (columns - 1)) / columns;
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    crossAxisSpacing: gap,
    mainAxisSpacing: 14,
    mainAxisExtent: cell * 1.5 + sagaCardTextHeight(context),
  );
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.action, this.onAction});

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: pageMargin(context)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontSize: 23, height: 1.25),
                ),
              ),
            ),
            if (action != null)
              TextButton(
                onPressed: onAction,
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.textMuted,
                  minimumSize: const Size(48, 48),
                ),
                child: Text(action!),
              ),
          ],
        ),
      ),
    );
  }
}

/// Opções em fileira; a escolhida fica clara.
class PillRow<T> extends StatelessWidget {
  const PillRow({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.margin,
  });

  /// Espaço nas laterais; por padrão, o da página.
  final double? margin;
  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: margin ?? pageMargin(context)),
      child: Row(
        children: [
          for (final (i, e) in options.entries.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            _Pill(
              label: e.value,
              selected: e.key == selected,
              onTap: () => onSelected(e.key),
            ),
          ],
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? AppTheme.textPrimary : AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            // Traz a opção escolhida para dentro da tela.
            Scrollable.ensureVisible(
              context,
              alignment: 0.5,
              duration: const Duration(milliseconds: 200),
            );
            onTap();
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.center,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: selected ? AppTheme.bgInk : AppTheme.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Mensagem para lista vazia ou falha, com uma ação.
class MessageState extends StatelessWidget {
  const MessageState({
    super.key,
    required this.title,
    required this.message,
    this.icon,
    this.action,
    this.onAction,
  });

  const MessageState.error({super.key, required VoidCallback onRetry})
    : title = 'Não deu para carregar',
      message = 'Confira a internet e tente de novo.',
      icon = Icons.wifi_off_rounded,
      action = 'Tentar de novo',
      onAction = onRetry;

  final String title;
  final String message;
  final IconData? icon;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        pageMargin(context),
        20,
        pageMargin(context),
        20,
      ),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 36, color: AppTheme.textMuted),
                const SizedBox(height: 12),
              ],
              Text(
                title,
                style: Theme.of(context).textTheme.headlineMedium
                    ?.copyWith(height: 1.2),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                style: const TextStyle(fontSize: 16, color: AppTheme.textMuted),
              ),
              if (action != null) ...[
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: onAction,
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  child: Text(action!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Barra de progresso neutra, sem usar a cor de ação.
class ThinProgress extends StatelessWidget {
  const ThinProgress(this.value, {super.key, this.strong = true});

  final double value;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: LinearProgressIndicator(
        value: value.clamp(0, 1).toDouble(),
        minHeight: 6,
        backgroundColor: const Color(0xFF2B3040),
        color: strong ? AppTheme.textPrimary : const Color(0xFF8088A0),
      ),
    );
  }
}

/// Sino com o número de avisos novos.
class BellButton extends StatelessWidget {
  const BellButton({super.key, required this.count, required this.onPressed});

  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: count == 0 ? 'Avisos' : 'Avisos, $count novos',
      onPressed: onPressed,
      icon: Badge.count(
        count: count,
        isLabelVisible: count > 0,
        backgroundColor: AppTheme.textPrimary,
        textColor: AppTheme.bgInk,
        child: const Icon(Icons.notifications_outlined),
      ),
    );
  }
}

/// Coração com o número de curtidas.
class LikeButton extends StatelessWidget {
  const LikeButton({
    super.key,
    required this.count,
    required this.liked,
    required this.label,
    required this.onTap,
  });

  final int count;
  final bool liked;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CountButton(
    icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
    count: count,
    label: label,
    selected: liked,
    onTap: onTap,
  );
}

/// Ícone seguido de um número, para curtidas e comentários.
class CountButton extends StatelessWidget {
  const CountButton({
    super.key,
    required this.icon,
    required this.count,
    required this.label,
    required this.onTap,
    this.selected,
  });

  final IconData icon;
  final int count;
  final String label;
  final bool? selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22),
              const SizedBox(width: 8),
              Text(
                '$count',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
