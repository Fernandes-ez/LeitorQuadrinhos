import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import '../../home/presentation/home_page.dart';
import '../../reader/presentation/downloads_page.dart';
import '../data/device_service.dart';
import 'login_page.dart';

/// Controla a navegação pós-login e valida a trava de aparelhos.
class AuthGate extends StatelessWidget {
  const AuthGate({
    super.key,
    required this.onAccentColorChanged,
  });

  final ValueChanged<Color> onAccentColorChanged;

  @override
  Widget build(BuildContext context) {
    if (!AppConfig.hasSupabaseConfig) {
      return const LoginPage();
    }

    return StreamBuilder<AuthState>(
      stream: Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session =
            snapshot.data?.session ?? Supabase.instance.client.auth.currentSession;

        if (session == null) {
          return const LoginPage();
        }

        return _DeviceValidationView(
          key: ValueKey(session.user.id),
          onAccentColorChanged: onAccentColorChanged,
        );
      },
    );
  }
}

class _DeviceValidationView extends StatefulWidget {
  const _DeviceValidationView({
    super.key,
    required this.onAccentColorChanged,
  });

  final ValueChanged<Color> onAccentColorChanged;

  @override
  State<_DeviceValidationView> createState() => _DeviceValidationViewState();
}

class _DeviceValidationViewState extends State<_DeviceValidationView> {
  late Future<DeviceCheckResult> _checkFuture;

  @override
  void initState() {
    super.initState();
    _checkFuture = DeviceService().checkAccess();
  }

  void _retry() {
    setState(() {
      _checkFuture = DeviceService().checkAccess();
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<DeviceCheckResult>(
      future: _checkFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (snapshot.hasError) {
          return _BlockedScreen(
            title: 'Não deu para entrar',
            message: 'Confira a internet e tente de novo.',
            onRetry: _retry,
          );
        }

        final result = snapshot.data!;
        switch (result) {
          case DeviceAuthorized(:final perfil):
            return HomePage(
              perfil: perfil,
              onAccentColorChanged: widget.onAccentColorChanged,
            );
          case DeviceOffline():
            return DownloadsPage(onReconnect: _retry);
          case DeviceBlocked(:final title, :final message, :final aguardando):
            return _BlockedScreen(
              title: title,
              message: message,
              aguardando: aguardando,
              onRetry: _retry,
            );
        }
      },
    );
  }
}

class _BlockedScreen extends StatelessWidget {
  const _BlockedScreen({
    required this.title,
    required this.message,
    required this.onRetry,
    this.aguardando = false,
  });

  final String title;
  final String message;
  final VoidCallback onRetry;
  final bool aguardando;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  aguardando
                      ? Icons.hourglass_top_rounded
                      : Icons.devices_other_rounded,
                  size: 56,
                  color: aguardando
                      ? theme.colorScheme.primary
                      : theme.colorScheme.error,
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton(
                      onPressed: onRetry,
                      child: Text(
                        aguardando ? 'Ver se já foi aceita' : 'Tentar novamente',
                      ),
                    ),
                    FilledButton(
                      onPressed: () =>
                          Supabase.instance.client.auth.signOut(),
                      child: const Text('Sair'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
