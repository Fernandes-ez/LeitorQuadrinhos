import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/sheets.dart';
import '../../auth/data/device_service.dart';
import '../../home/presentation/inicio_page.dart' show secondaryButtonStyle;

/// Manda a [perfil] o link de senha nova, por e-mail ou copiado.
Future<void> showPasswordResetSheet(
  BuildContext context,
  PerfilUsuario perfil,
) => showAppSheet<void>(context, builder: (_) => _PasswordReset(perfil));

class _PasswordReset extends StatefulWidget {
  const _PasswordReset(this.perfil);

  final PerfilUsuario perfil;

  @override
  State<_PasswordReset> createState() => _PasswordResetState();
}

class _PasswordResetState extends State<_PasswordReset> {
  bool _busy = false;

  /// O resultado do último toque. Um aviso comum ficaria atrás da folha.
  String? _status;
  bool _failed = false;

  Future<void> _run({required bool copiar}) async {
    setState(() {
      _busy = true;
      _status = null;
    });
    String status;
    var failed = false;
    try {
      final res = await Supabase.instance.client.functions.invoke(
        'admin-reset-password',
        body: {'id': widget.perfil.id, 'acao': copiar ? 'link' : 'email'},
      );
      final data = res.data as Map;
      if (copiar) {
        await Clipboard.setData(ClipboardData(text: data['link'] as String));
        status = 'Link copiado. Ele substitui os que já foram enviados.';
      } else {
        status =
            'Link enviado para ${data['email']}. Se não chegar, peça para '
            'olhar no spam.';
      }
    } catch (e) {
      final detalhe = e is FunctionException ? e.details : null;
      failed = true;
      status = detalhe is Map && detalhe['error'] is String
          ? detalhe['error'] as String
          : 'Não deu certo. Confira a internet e tente de novo.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = status;
      _failed = failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Senha nova para ${widget.perfil.nome}',
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text(
          'A pessoa recebe um link para escolher a senha. Ele funciona uma vez '
          'só, e a senha atual continua valendo até a troca.',
          style: TextStyle(fontSize: 16, height: 1.45),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _busy ? null : () => _run(copiar: false),
          style: FilledButton.styleFrom(minimumSize: const Size(56, 48)),
          child: const Text('Enviar por e-mail'),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: _busy ? null : () => _run(copiar: true),
          style: secondaryButtonStyle,
          child: const Text('Copiar um link'),
        ),
        if (_status case final status?) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              status,
              style: TextStyle(
                fontSize: 15,
                height: 1.4,
                color: _failed ? theme.colorScheme.error : null,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
