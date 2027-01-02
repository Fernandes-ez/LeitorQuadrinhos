import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import '../../home/presentation/home_page.dart';
import '../../reader/presentation/downloads_page.dart';
import '../../../shared/widgets/club_emblem.dart';
import '../../notifications/data/push_service.dart';
import '../../notifications/presentation/push_settings.dart';
import '../data/device_service.dart';
import 'login_page.dart';
import 'new_password_page.dart';

/// Controla a navegação pós-login e valida a trava de aparelhos.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.onAccentColorChanged});

  final ValueChanged<Color> onAccentColorChanged;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  /// Vem no link de senha nova que o administrador envia.
  String? _resetCode = Uri.base.queryParameters['senha'];

  @override
  Widget build(BuildContext context) {
    if (!AppConfig.hasSupabaseConfig) {
      return const LoginPage();
    }
    if (_resetCode case final code? when code.isNotEmpty) {
      return NewPasswordPage(
        code: code,
        onDone: () => setState(() => _resetCode = null),
      );
    }

    return StreamBuilder<AuthState>(
      stream: Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session =
            snapshot.data?.session ??
            Supabase.instance.client.auth.currentSession;

        if (session == null) {
          return const LoginPage();
        }

        return _DeviceValidationView(
          key: ValueKey(session.user.id),
          onAccentColorChanged: widget.onAccentColorChanged,
        );
      },
    );
  }
}

class _DeviceValidationView extends StatefulWidget {
  const _DeviceValidationView({super.key, required this.onAccentColorChanged});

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
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(20),
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: ClubEmblem(size: 72),
                ),
                const SizedBox(height: 24),
                Text(title, style: theme.textTheme.headlineLarge),
                const SizedBox(height: 8),
                Text(
                  message,
                  style: const TextStyle(fontSize: 17, height: 1.45),
                ),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: onRetry,
                      child: Text(
                        aguardando
                            ? 'Ver se já foi aceita'
                            : 'Tentar novamente',
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        await PushService.instance.forgetDevice();
                        await Supabase.instance.client.auth.signOut();
                      },
                      child: const Text('Sair'),
                    ),
                  ],
                ),
                if (aguardando) const _NotifyWhenAccepted(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Quem espera a aprovação pode pedir para ser avisado da resposta.
class _NotifyWhenAccepted extends StatefulWidget {
  const _NotifyWhenAccepted();

  @override
  State<_NotifyWhenAccepted> createState() => _NotifyWhenAcceptedState();
}

class _NotifyWhenAcceptedState extends State<_NotifyWhenAccepted> {
  bool _available = false;
  bool _on = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final service = PushService.instance;
    final (support, on) = await (service.support(), service.isOn()).wait;
    if (!mounted) return;
    setState(() {
      _available =
          support == PushSupport.canAsk || support == PushSupport.allowed;
      _on = on;
    });
  }

  Future<void> _turnOn() async {
    setState(() => _busy = true);
    await turnOnPush(context);
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => !_available
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 16),
          child: _on
              ? const Text('Você vai receber uma notificação com a resposta.')
              : Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _busy ? null : _turnOn,
                    child: const Text('Me avise quando responderem'),
                  ),
                ),
        );
}
