import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

/// A partir desta largura, o leitor usa a disposição de computador.
const readerWideBreakpoint = 840.0;

/// Botão de contorno, para a ação que não é a principal.
final readerSecondaryButton = OutlinedButton.styleFrom(
  minimumSize: const Size(0, 48),
  foregroundColor: AppTheme.textPrimary,
  side: const BorderSide(color: Color(0xFF474E63)),
);

class ReaderAction {
  const ReaderAction({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.active = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool active;
}

class ReaderTopBar extends StatelessWidget {
  const ReaderTopBar({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onBack,
    this.actions = const [],
  });

  final String title;
  final String subtitle;
  final VoidCallback onBack;

  /// Só na disposição de computador; no celular, elas ficam embaixo.
  final List<ReaderAction> actions;

  @override
  Widget build(BuildContext context) {
    final titleText = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 20),
    );
    final subtitleText = Text(
      subtitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
    );
    // Em telas estreitas demais para os nomes, sobram os ícones com dica.
    final labels = MediaQuery.sizeOf(context).width >= 1080;

    return Material(
      color: AppTheme.bgInk,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Voltar',
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 22),
                onPressed: onBack,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleText,
                    if (subtitle.isNotEmpty) subtitleText,
                  ],
                ),
              ),
              for (final action in actions)
                if (labels)
                  TextButton.icon(
                    onPressed: action.onPressed,
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.textPrimary,
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    icon: Icon(
                      action.icon,
                      size: 20,
                      color: action.active
                          ? Theme.of(context).colorScheme.primary
                          : null,
                    ),
                    label: Text(action.label),
                  )
                else
                  IconButton(
                    tooltip: action.label,
                    onPressed: action.onPressed,
                    icon: Icon(
                      action.icon,
                      color: action.active
                          ? Theme.of(context).colorScheme.primary
                          : null,
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class ReaderBottomBar extends StatefulWidget {
  const ReaderBottomBar({
    super.key,
    required this.position,
    required this.currentPage,
    required this.totalPages,
    required this.rtl,
    required this.onSeek,
    this.actions = const [],
    this.showKeyHints = false,
  });

  /// Texto como "3 de 12" ou "2 e 3 de 12".
  final String position;
  final int currentPage;
  final int totalPages;
  final bool rtl;
  final ValueChanged<int> onSeek;
  final List<ReaderAction> actions;
  final bool showKeyHints;

  @override
  State<ReaderBottomBar> createState() => _ReaderBottomBarState();
}

class _ReaderBottomBarState extends State<ReaderBottomBar> {
  /// Página sob o dedo. Só a página solta é aberta, para não buscar pela
  /// internet todas as que ficam no caminho.
  int? _dragPage;

  @override
  Widget build(BuildContext context) {
    final page = (_dragPage ?? widget.currentPage).clamp(1, widget.totalPages);
    final slider = Directionality(
      textDirection: widget.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Slider(
        value: page.toDouble(),
        min: 1,
        max: widget.totalPages.toDouble(),
        divisions: widget.totalPages > 1 ? widget.totalPages - 1 : null,
        label: '$page',
        inactiveColor: const Color(0xFF474E63),
        semanticFormatterCallback: (v) =>
            'Página ${v.round()} de ${widget.totalPages}',
        onChanged: widget.totalPages > 1
            ? (v) => setState(() => _dragPage = v.round())
            : null,
        onChangeEnd: (v) {
          setState(() => _dragPage = null);
          widget.onSeek(v.round());
        },
      ),
    );
    final position = Text(
      _dragPage == null ? widget.position : '$page de ${widget.totalPages}',
      maxLines: 1,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 17),
    );

    return Material(
      color: AppTheme.bgInk,
      child: SafeArea(
        top: false,
        child: widget.actions.isEmpty
            ? Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                child: Row(
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 110),
                      child: position,
                    ),
                    Expanded(child: slider),
                    if (widget.showKeyHints) const _KeyHints(),
                  ],
                ),
              )
            : Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 58),
                          child: position,
                        ),
                        Expanded(child: slider),
                      ],
                    ),
                    Row(
                      children: [
                        for (final action in widget.actions)
                          Expanded(child: _ActionButton(action)),
                      ],
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton(this.action);

  final ReaderAction action;

  @override
  Widget build(BuildContext context) {
    final color = action.active ? AppTheme.textPrimary : AppTheme.textMuted;
    return Semantics(
      button: true,
      toggled: action.active ? true : null,
      child: InkWell(
        onTap: action.onPressed,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                action.icon,
                size: 23,
                color:
                    action.active ? Theme.of(context).colorScheme.primary : color,
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  action.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KeyHints extends StatelessWidget {
  const _KeyHints();

  @override
  Widget build(BuildContext context) {
    Widget key(String label) => Container(
          constraints: const BoxConstraints(minWidth: 24),
          margin: const EdgeInsets.only(right: 6),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFF474E63)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        );
    Widget text(String label) => Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Text(
            label,
            style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
          ),
        );
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 12),
          key('←'),
          key('→'),
          text('virar'),
          key('F'),
          text('tela cheia'),
          key('Esc'),
          text('sair'),
        ],
      ),
    );
  }
}

class ReaderSideButton extends StatelessWidget {
  const ReaderSideButton({
    super.key,
    required this.left,
    required this.forward,
    required this.onPressed,
  });

  final bool left;
  final bool forward;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: forward ? 'Próxima página' : 'Página anterior',
      style: IconButton.styleFrom(
        backgroundColor: AppTheme.surfaceElevated,
        foregroundColor: AppTheme.textPrimary,
        fixedSize: const Size(56, 56),
      ),
      icon: Icon(
        left ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
        size: 32,
      ),
      onPressed: onPressed,
    );
  }
}
