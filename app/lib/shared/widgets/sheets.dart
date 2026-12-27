import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Folha que sobe da base da tela, acompanha o teclado e rola quando o
/// conteúdo não cabe.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surfaceCard,
    constraints: const BoxConstraints(maxWidth: 560),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: builder(ctx),
        ),
      ),
    ),
  );
}

typedef SheetAction = ({
  IconData icon,
  String label,
  String? detail,
  VoidCallback onTap,
});

/// Folha com um título e uma lista de ações.
Future<void> showActionSheet(
  BuildContext context, {
  String? title,
  Widget? header,
  required List<SheetAction> actions,
}) async {
  final action = await showAppSheet<VoidCallback>(
    context,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Text(title, style: Theme.of(ctx).textTheme.titleLarge),
        ?header,
        const SizedBox(height: 8),
        for (final a in actions)
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: 52,
            leading: Icon(a.icon),
            title: Text(a.label),
            subtitle: a.detail == null
                ? null
                : Text(
                    a.detail!,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.textMuted,
                    ),
                  ),
            onTap: () => Navigator.pop(ctx, a.onTap),
          ),
      ],
    ),
  );
  action?.call();
}

/// Aviso curto na base da tela, no lugar de qualquer outro que esteja aberto.
void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
