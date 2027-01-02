import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/club_emblem.dart';

/// Aberta pelo link que chega no e-mail de quem pediu para entrar no clube.
/// Não exige login: o código do link já diz de quem é o cadastro.
class ConfirmEmailPage extends StatefulWidget {
  const ConfirmEmailPage({super.key, required this.code, required this.onDone});

  final String code;
  final VoidCallback onDone;

  @override
  State<ConfirmEmailPage> createState() => _ConfirmEmailPageState();
}

class _ConfirmEmailPageState extends State<ConfirmEmailPage> {
  late Future<bool> _confirmado = _confirmar();

  Future<bool> _confirmar() async {
    try {
      return await Supabase.instance.client.rpc<bool>(
        'confirmar_email_cadastro',
        params: {'p_codigo': widget.code},
      );
    } on PostgrestException catch (e) {
      // O link foi cortado e o que sobrou não é um código.
      if (e.code == '22P02') return false;
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppTheme.bgInk,
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: FutureBuilder<bool>(
            future: _confirmado,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _aviso(
                  'Não deu para confirmar',
                  'Confira a internet e tente de novo.',
                  'Tentar de novo',
                  () => setState(() => _confirmado = _confirmar()),
                );
              }
              return snapshot.data!
                  ? _aviso(
                      'E-mail confirmado',
                      'Quando o administrador responder ao seu pedido, você '
                          'recebe um e-mail neste endereço.',
                      'Continuar',
                      widget.onDone,
                    )
                  : _aviso(
                      'Este link não vale mais',
                      'Entre na sua conta para pedir outro.',
                      'Ir para a entrada',
                      widget.onDone,
                    );
            },
          ),
        ),
      ),
    ),
  );

  Widget _aviso(
    String titulo,
    String texto,
    String botao,
    VoidCallback onPressed,
  ) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.all(24),
    children: [
      const Center(child: ClubEmblem(size: 96)),
      const SizedBox(height: 32),
      Text(titulo, style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 6),
      Text(
        texto,
        style: const TextStyle(
          fontSize: 16,
          height: 1.4,
          color: AppTheme.textMuted,
        ),
      ),
      const SizedBox(height: 24),
      SizedBox(
        height: 50,
        child: FilledButton(onPressed: onPressed, child: Text(botao)),
      ),
    ],
  );
}
