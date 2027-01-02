import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/sheets.dart';

/// Manda ao e-mail da pessoa o link para escolher uma senha nova.
Future<void> showForgotPasswordSheet(
  BuildContext context, {
  required String email,
}) => showAppSheet<void>(context, builder: (_) => _ForgotPassword(email));

class _ForgotPassword extends StatefulWidget {
  const _ForgotPassword(this.email);

  final String email;

  @override
  State<_ForgotPassword> createState() => _ForgotPasswordState();
}

class _ForgotPasswordState extends State<_ForgotPassword> {
  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  bool _sending = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    String? erro;
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(
        _email.text.trim(),
      );
    } on AuthException catch (e) {
      erro = e.statusCode == '429'
          ? 'Muitos pedidos seguidos. Espere um pouco e tente de novo.'
          : 'O e-mail não saiu. Tente de novo ou fale com o administrador.';
    } catch (_) {
      erro = 'Não deu para enviar. Confira a internet e tente de novo.';
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _sent = erro == null;
      _error = erro;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const corpo = TextStyle(fontSize: 16, height: 1.45);
    final tamanho = FilledButton.styleFrom(minimumSize: const Size(56, 48));
    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _sent ? 'Veja seu e-mail' : 'Esqueci minha senha',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          if (_sent) ...[
            // Não confirma se a conta existe: qualquer um pode perguntar.
            const Text(
              'Se este e-mail tem conta no clube, o link chega em alguns '
              'minutos. Olhe também no spam.',
              style: corpo,
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              style: tamanho,
              child: const Text('Entendi'),
            ),
          ] else ...[
            const Text(
              'Enviamos um link para você escolher uma senha nova.',
              style: corpo,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              onFieldSubmitted: (_) => _send(),
              decoration: const InputDecoration(labelText: 'E-mail'),
              validator: (v) => v == null || !v.contains('@')
                  ? 'Informe um e-mail válido.'
                  : null,
            ),
            if (_error case final erro?) ...[
              const SizedBox(height: 12),
              Text(erro, style: TextStyle(color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _sending ? null : _send,
              style: tamanho,
              child: Text(_sending ? 'Enviando…' : 'Enviar o link'),
            ),
          ],
        ],
      ),
    );
  }
}
