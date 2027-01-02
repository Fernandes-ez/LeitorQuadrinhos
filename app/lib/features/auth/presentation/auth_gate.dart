import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import '../../home/presentation/home_page.dart';
import '../../reader/presentation/downloads_page.dart';
import '../../../shared/widgets/club_emblem.dart';
import '../../../shared/widgets/sheets.dart';
import '../../notifications/data/push_service.dart';
import '../../notifications/presentation/push_settings.dart';
import '../data/device_service.dart';
import 'confirm_email_page.dart';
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

  /// Vem no link do e-mail de quem pediu para entrar no clube.
  String? _confirmCode = Uri.base.queryParameters['confirmar'];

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

    if (_confirmCode case final code? when code.isNotEmpty) {
      return ConfirmEmailPage(
        code: code,
        onDone: () => setState(() => _confirmCode = null),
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
          return BlockedScreen(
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
          case DeviceBlocked(
            :final title,
            :final message,
            :final aguardando,
            :final emailAConfirmar,
          ):
            return BlockedScreen(
              title: title,
              message: message,
              aguardando: aguardando,
              emailAConfirmar: emailAConfirmar,
              onRetry: _retry,
            );
        }
      },
    );
  }
}

/// Quem tem conta, mas não pode entrar agora, lê aqui o porquê.
@visibleForTesting
class BlockedScreen extends StatelessWidget {
  const BlockedScreen({
    super.key,
    required this.title,
    required this.message,
    required this.onRetry,
    this.aguardando = false,
    this.emailAConfirmar,
  });

  final String title;
  final String message;
  final VoidCallback onRetry;
  final bool aguardando;
  final String? emailAConfirmar;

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
                if (emailAConfirmar case final email?)
                  _ConfirmEmail(email: email),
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

/// Lembra de abrir o link de confirmação e manda outro se ele não chegou.
class _ConfirmEmail extends StatefulWidget {
  const _ConfirmEmail({required this.email});

  final String email;

  @override
  State<_ConfirmEmail> createState() => _ConfirmEmailState();
}

class _ConfirmEmailState extends State<_ConfirmEmail> {
  bool _sending = false;

  Future<void> _resend() async {
    setState(() => _sending = true);
    String message;
    try {
      await Supabase.instance.client.rpc('reenviar_confirmacao_cadastro');
      message = 'Link enviado para ${widget.email}.';
    } on PostgrestException catch (e) {
      message = e.message;
    } catch (_) {
      message = 'Não deu para enviar. Tente de novo.';
    }
    if (!mounted) return;
    setState(() => _sending = false);
    showMessage(context, message);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Falta confirmar seu e-mail. Abra o link que mandamos para '
          '${widget.email} e olhe também no spam. Se o endereço estiver '
          'errado, saia e faça o pedido com o certo.',
          style: const TextStyle(fontSize: 17, height: 1.45),
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: _sending ? null : _resend,
          child: const Text('Mandar o link de novo'),
        ),
      ],
    ),
  );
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
