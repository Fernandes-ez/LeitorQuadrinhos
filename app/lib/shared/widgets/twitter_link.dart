import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'sheets.dart' show showMessage;

/// Perfil do Alexandria no Twitter. A página de divulgação
/// (web/conhecer/index.html) usa o mesmo endereço.
final twitterUrl = Uri.parse('https://x.com/AlexandriaComic');

/// Abre o perfil do Alexandria no Twitter, no app dele ou no navegador.
class TwitterLink extends StatelessWidget {
  const TwitterLink({super.key});

  Future<void> _open(BuildContext context) async {
    final ok = await launchUrl(
      twitterUrl,
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!ok && context.mounted) {
      showMessage(context, 'Não deu para abrir o Twitter.');
    }
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => _open(context),
    child: const Text('Siga o Alexandria no Twitter'),
  );
}
