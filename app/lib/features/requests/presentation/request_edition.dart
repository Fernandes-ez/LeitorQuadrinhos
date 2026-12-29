import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sheets.dart';

/// Convite para pedir ou enviar o que falta no acervo, com a pergunta do momento.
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

  static final _botao = OutlinedButton.styleFrom(
    foregroundColor: AppTheme.textPrimary,
    side: const BorderSide(color: Color(0xFF474E63)),
    minimumSize: const Size(48, 44),
    textStyle: const TextStyle(
      fontFamily: 'Barlow',
      fontSize: 15,
      fontWeight: FontWeight.w600,
    ),
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(pergunta, style: Theme.of(context).textTheme.titleMedium),
        const Text(
          'Peça para a administração do clube ou envie a edição, se você tiver.',
          style: TextStyle(
            fontSize: 15,
            height: 1.4,
            color: AppTheme.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton(
              onPressed: () => showRequestEditionSheet(context, titulo: titulo),
              style: _botao,
              child: const Text('Pedir edição'),
            ),
            OutlinedButton(
              onPressed: () =>
                  showRequestEditionSheet(context, titulo: titulo, envio: true),
              style: _botao,
              child: const Text('Enviar edição'),
            ),
          ],
        ),
      ],
    ),
  );
}

Future<void> showRequestEditionSheet(
  BuildContext context, {
  String titulo = '',
  bool envio = false,
}) async {
  final enviado = await showAppSheet<bool>(
    context,
    builder: (_) => _RequestForm(titulo: titulo, envio: envio),
  );
  if (enviado == true && context.mounted) {
    showMessage(
      context,
      envio
          ? 'Recebido. A administração confere antes de pôr no acervo.'
          : 'Pedido enviado. A resposta chega nos seus Avisos.',
    );
  }
}

const maxUploadBytes = 50 * 1024 * 1024;
const _maxArquivos = 10;

/// Por que o arquivo não pode ser enviado, ou nulo se pode.
String? uploadProblem(String nome, int bytes) {
  if (!RegExp(r'\.(cbz|cbr|pdf|zip)$', caseSensitive: false).hasMatch(nome)) {
    return '$nome não é CBZ, CBR, PDF nem ZIP.';
  }
  if (bytes > maxUploadBytes) {
    return '$nome passa de 50 MB. Ponha no seu Drive e mande o link.';
  }
  return bytes == 0 ? '$nome está vazio.' : null;
}

/// Nome aceito pelo armazenamento, que não guarda acentos nem espaços. O número
/// evita que dois arquivos com nomes parecidos se misturem.
String uploadKey(int i, String nome) {
  final ponto = nome.lastIndexOf('.');
  final base = nome
      .substring(0, ponto)
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-');
  final curto = base.length > 80 ? base.substring(0, 80) : base;
  return '$i-$curto${nome.substring(ponto).toLowerCase()}';
}

/// Aceita o link colado sem "https://".
String? normalizeLink(String texto) {
  final t = texto.trim();
  if (t.isEmpty) return '';
  final uri = Uri.tryParse(t.contains('://') ? t : 'https://$t');
  final ok =
      uri != null &&
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.contains('.') &&
      !t.contains(' ');
  return ok ? uri.toString() : null;
}

class _RequestForm extends StatefulWidget {
  const _RequestForm({required this.titulo, required this.envio});

  final String titulo;

  /// Manda a edição, em vez de só pedir.
  final bool envio;

  @override
  State<_RequestForm> createState() => _RequestFormState();
}

class _RequestFormState extends State<_RequestForm> {
  final _client = Supabase.instance.client;
  late final _titulo = TextEditingController(text: widget.titulo);
  final _detalhe = TextEditingController();
  final _link = TextEditingController();
  final _arquivos = <XFile>[];
  bool _enviando = false;
  String? _andamento;
  String? _erro;

  @override
  void dispose() {
    _titulo.dispose();
    _detalhe.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _escolher() async {
    try {
      // Sem filtro: o Android não reconhece .cbz e deixaria o arquivo apagado.
      final novos = await openFiles();
      String? problema;
      for (final f in novos) {
        final p = _arquivos.length >= _maxArquivos
            ? 'Mande até $_maxArquivos arquivos por vez, ou o link de uma pasta.'
            : uploadProblem(f.name, await f.length());
        if (p == null) {
          _arquivos.add(f);
        } else {
          problema = p;
        }
      }
      if (mounted) setState(() => _erro = problema);
    } catch (_) {
      if (mounted) setState(() => _erro = 'Não deu para abrir o arquivo.');
    }
  }

  Future<void> _enviar() async {
    final titulo = _titulo.text.trim();
    final link = normalizeLink(_link.text);
    final erro = titulo.length < 2
        ? (widget.envio
              ? 'Diga qual quadrinho você está enviando.'
              : 'Diga qual quadrinho está faltando.')
        : link == null
        ? 'Este link não parece certo. Copie de novo e cole aqui.'
        : widget.envio && link.isEmpty && _arquivos.isEmpty
        ? 'Escolha um arquivo ou cole um link.'
        : null;
    if (erro != null) {
      setState(() => _erro = erro);
      return;
    }
    setState(() {
      _enviando = true;
      _erro = null;
    });
    final bucket = _client.storage.from('envios');
    final enviados = <Map<String, String>>[];
    try {
      final pasta =
          '${_client.auth.currentUser!.id}/'
          '${DateTime.now().millisecondsSinceEpoch}';
      for (final (i, f) in _arquivos.indexed) {
        if (mounted) {
          setState(
            () => _andamento = 'Enviando ${i + 1} de ${_arquivos.length}…',
          );
        }
        final path = '$pasta/${uploadKey(i + 1, f.name)}';
        await bucket.uploadBinary(path, await f.readAsBytes());
        enviados.add({'nome': f.name, 'path': path});
      }
      await _client.from('pedidos_acervo').insert({
        'tipo': widget.envio ? 'envio' : 'pedido',
        'titulo': titulo,
        'detalhe': _detalhe.text.trim(),
        'link': link,
        'arquivos': enviados,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (enviados.isNotEmpty) {
        // Sem o registro, ninguém veria estes arquivos.
        await bucket
            .remove([for (final a in enviados) a['path']!])
            .then((_) {}, onError: (_) {});
      }
      if (!mounted) return;
      setState(() {
        _enviando = false;
        _andamento = null;
        _erro = e is StorageException && e.statusCode == '403'
            ? 'Você já tem 10 arquivos esperando resposta. Mande um link ou '
                  'espere a administração conferir.'
            : 'Não deu para enviar. Tente de novo.';
      });
    }
  }

  static const _rotulo = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);

  @override
  Widget build(BuildContext context) => PopScope(
    // Fechar no meio deixaria a pessoa sem saber se foi.
    canPop: !_enviando,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.envio ? 'Enviar para o acervo' : 'O que está faltando?',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        if (widget.envio) ...[
          const SizedBox(height: 4),
          const Text(
            'A administração confere tudo antes de entrar no acervo.',
            style: TextStyle(fontSize: 16, height: 1.4),
          ),
        ],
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
        if (widget.envio) ...[
          const SizedBox(height: 18),
          const Text('Link do Drive', style: _rotulo),
          const SizedBox(height: 8),
          TextField(
            controller: _link,
            maxLength: 500,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              hintText: 'Pasta ou arquivo aberto a quem tem o link',
              counterText: '',
            ),
          ),
          const SizedBox(height: 18),
          const Text('Ou arquivos, até 50 MB cada', style: _rotulo),
          for (final f in _arquivos)
            Row(
              children: [
                Expanded(
                  child: Text(
                    f.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
                IconButton(
                  tooltip: 'Tirar ${f.name}',
                  onPressed: _enviando
                      ? null
                      : () => setState(() => _arquivos.remove(f)),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: _enviando ? null : _escolher,
              style: RequestEditionPrompt._botao,
              child: const Text('Escolher arquivos'),
            ),
          ),
        ],
        const SizedBox(height: 18),
        const Text('Detalhes (opcional)', style: _rotulo),
        const SizedBox(height: 8),
        TextField(
          controller: _detalhe,
          maxLength: 500,
          minLines: 2,
          maxLines: 5,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: widget.envio
                ? 'Números das edições, ano ou editora'
                : 'Números que faltam, ano ou editora',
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
          child: Text(
            _enviando
                ? _andamento ?? 'Enviando…'
                : widget.envio
                ? 'Enviar para aprovação'
                : 'Enviar pedido',
          ),
        ),
      ],
    ),
  );
}
