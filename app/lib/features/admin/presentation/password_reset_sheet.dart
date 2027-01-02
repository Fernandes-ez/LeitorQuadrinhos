import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sheets.dart';
import '../../auth/data/device_service.dart';
import '../../home/presentation/inicio_page.dart' show secondaryButtonStyle;

/// E-mail pronto com o link, para o aplicativo de e-mail do administrador.
@visibleForTesting
Uri passwordResetEmail({
  required String email,
  required String nome,
  required String link,
}) {
  final texto =
      'Olá, $nome!\n\n'
      'Para escolher uma senha nova no Alexandria, abra este link:\n$link\n\n'
      'Ele funciona uma vez só e vale por pouco tempo. Se você não pediu uma '
      'senha nova, pode ignorar este e-mail.';
  return Uri(
    scheme: 'mailto',
    path: email,
    // queryParameters trocaria os espaços por "+", que aparece no e-mail.
    query:
        'subject=${Uri.encodeComponent('Sua nova senha no Alexandria')}'
        '&body=${Uri.encodeComponent(texto.replaceAll('\n', '\r\n'))}',
  );
}

/// Cria o link de senha nova de [perfil] e ajuda a mandar por e-mail.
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
  ({String email, String link})? _reset;
  String? _error;

  /// O que aconteceu com o último toque. Um aviso comum ficaria atrás da folha.
  String? _status;

  @override
  void initState() {
    super.initState();
    _create();
  }

  Future<void> _create() async {
    setState(() => _error = null);
    try {
      final res = await Supabase.instance.client.functions.invoke(
        'admin-reset-password',
        body: {'id': widget.perfil.id},
      );
      final data = res.data as Map;
      if (!mounted) return;
      setState(
        () => _reset = (
          email: data['email'] as String,
          link: data['link'] as String,
        ),
      );
    } catch (e) {
      final detalhe = e is FunctionException ? e.details : null;
      if (!mounted) return;
      setState(
        () => _error = detalhe is Map && detalhe['error'] is String
            ? detalhe['error'] as String
            : 'Não deu para criar o link. Confira a internet.',
      );
    }
  }

  Future<void> _send(({String email, String link}) r) async {
    final ok = await launchUrl(
      passwordResetEmail(
        email: r.email,
        nome: widget.perfil.nome,
        link: r.link,
      ),
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!mounted) return;
    setState(
      () => _status = ok
          ? 'Confira o e-mail que abriu e toque em enviar. Se nada abriu, '
                'copie o link.'
          : 'Não deu para abrir o e-mail. Copie o link e mande você mesmo.',
    );
  }

  Future<void> _copy(String link) async {
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) setState(() => _status = 'Link copiado.');
  }

  @override
  Widget build(BuildContext context) {
    final reset = _reset;
    const corpo = TextStyle(fontSize: 16, height: 1.45);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Senha nova para ${widget.perfil.nome}',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        if (_error case final erro?) ...[
          Text(erro, style: corpo),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: _create,
            style: secondaryButtonStyle,
            child: const Text('Tentar de novo'),
          ),
        ] else if (reset == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else ...[
          Text.rich(
            TextSpan(
              text: 'O link para escolher a senha vai para ',
              children: [
                TextSpan(
                  text: reset.email,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const TextSpan(
                  text:
                      '. Ele funciona uma vez só e vale por pouco tempo. A '
                      'senha atual continua valendo até a troca.',
                ),
              ],
            ),
            style: corpo,
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () => _send(reset),
            style: FilledButton.styleFrom(minimumSize: const Size(56, 48)),
            child: const Text('Enviar por e-mail'),
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: () => _copy(reset.link),
            style: secondaryButtonStyle,
            child: const Text('Copiar o link'),
          ),
          if (_status case final status?) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(
                status,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: AppTheme.textMuted,
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }
}
