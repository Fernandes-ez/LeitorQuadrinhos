import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../library/presentation/downloads_view.dart';

/// Tela inicial quando o app abre sem internet: o que dá para ler agora.
class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key, required this.onReconnect});

  final VoidCallback onReconnect;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Baixados'),
        actions: [
          TextButton.icon(
            onPressed: onReconnect,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Reconectar'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.only(top: 8, bottom: 24),
              children: [
                Container(
                  margin: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.wifi_off_rounded),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            text: 'Você está sem internet. ',
                            style: TextStyle(fontWeight: FontWeight.w700),
                            children: [
                              TextSpan(
                                text:
                                    'O que está aqui abre normalmente, e seu '
                                    'progresso é enviado depois.',
                                style: TextStyle(fontWeight: FontWeight.w400),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const DownloadsView(offline: true),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
