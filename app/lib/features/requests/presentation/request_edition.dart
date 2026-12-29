import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sheets.dart';

/// Convite para pedir o que falta no acervo, com a pergunta do momento.
class RequestEditionPrompt extends StatelessWidget {
  const RequestEditionPrompt(
    this.pergunta, {
    super.key,
    this.titulo = '',
    this.padding = EdgeInsets.zero,
  });

  final String pergunta;

  /// Já preenche o pedido, com a busca ou a saga aberta.
  final String titulo;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(pergunta, style: Theme.of(context).textTheme.titleMedium),
        const Text(
          'Peça, e a administração do clube tenta trazer.',
          style: TextStyle(
            fontSize: 15,
            height: 1.4,
            color: AppTheme.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () => showRequestEditionSheet(context, titulo: titulo),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppTheme.textPrimary,
            side: const BorderSide(color: Color(0xFF474E63)),
            minimumSize: const Size(48, 44),
            textStyle: const TextStyle(
              fontFamily: 'Barlow',
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: const Text('Pedir edição'),
        ),
      ],
    ),
  );
}

Future<void> showRequestEditionSheet(
  BuildContext context, {
  String titulo = '',
}) async {
  final enviado = await showAppSheet<bool>(
    context,
    builder: (_) => _RequestForm(titulo: titulo),
  );
  if (enviado == true && context.mounted) {
    showMessage(context, 'Pedido enviado. A resposta chega nos seus Avisos.');
  }
}

class _RequestForm extends StatefulWidget {
  const _RequestForm({required this.titulo});

  final String titulo;

  @override
  State<_RequestForm> createState() => _RequestFormState();
}

class _RequestFormState extends State<_RequestForm> {
  late final _titulo = TextEditingController(text: widget.titulo);
  final _detalhe = TextEditingController();
  bool _enviando = false;
  String? _erro;

  @override
  void dispose() {
    _titulo.dispose();
    _detalhe.dispose();
    super.dispose();
  }

  Future<void> _enviar() async {
    final titulo = _titulo.text.trim();
    if (titulo.length < 2) {
      setState(() => _erro = 'Diga qual quadrinho está faltando.');
      return;
    }
    setState(() {
      _enviando = true;
      _erro = null;
    });
    try {
      await Supabase.instance.client.from('pedidos_acervo').insert({
        'titulo': titulo,
        'detalhe': _detalhe.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _enviando = false;
        _erro = 'Não deu para enviar. Tente de novo.';
      });
    }
  }

  static const _rotulo = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'O que está faltando?',
        style: Theme.of(context).textTheme.headlineMedium,
      ),
      const SizedBox(height: 18),
      const Text('Quadrinho ou mangá', style: _rotulo),
      const SizedBox(height: 8),
      TextField(
        controller: _titulo,
        maxLength: 120,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(
          hintText: 'Título da saga ou da edição',
          counterText: '',
        ),
      ),
      const SizedBox(height: 18),
      const Text('Detalhes (opcional)', style: _rotulo),
      const SizedBox(height: 8),
      TextField(
        controller: _detalhe,
        maxLength: 500,
        minLines: 2,
        maxLines: 5,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          hintText: 'Números que faltam, ano, editora ou um link',
          counterText: '',
        ),
      ),
      if (_erro != null) ...[
        const SizedBox(height: 12),
        Text(
          _erro!,
          style: TextStyle(
            fontSize: 15,
            color: Theme.of(context).colorScheme.error,
          ),
        ),
      ],
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _enviando ? null : _enviar,
        style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
        child: Text(_enviando ? 'Enviando…' : 'Enviar pedido'),
      ),
    ],
  );
}
