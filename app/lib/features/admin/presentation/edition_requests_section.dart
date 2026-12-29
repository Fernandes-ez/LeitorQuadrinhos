import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../shared/text_utils.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/sheets.dart';

/// Edições que os membros pediram ou enviaram e ainda esperam resposta.
class EditionRequestsSection extends StatefulWidget {
  const EditionRequestsSection({super.key, this.envios = false});

  /// Mostra o que foi enviado, em vez do que foi pedido.
  final bool envios;

  @override
  State<EditionRequestsSection> createState() => _EditionRequestsSectionState();
}

class _EditionRequestsSectionState extends State<EditionRequestsSection> {
  /// Os mais antigos primeiro; ao responder, entram os seguintes.
  static const _limite = 30;

  final _client = Supabase.instance.client;
  List<Map<String, dynamic>>? _pedidos;
  bool _failed = false;
  final _respondendo = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await _client
          .from('pedidos_acervo')
          .select(
            'id, titulo, detalhe, link, arquivos, status, criado_em, '
            'perfis!pedidos_acervo_usuario_id_fkey(nome)',
          )
          .eq('tipo', widget.envios ? 'envio' : 'pedido')
          .inFilter('status', ['aberto', 'aprovado'])
          .order('criado_em', ascending: true)
          .limit(_limite);
      if (!mounted) return;
      setState(() {
        _pedidos = rows;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _abrir(String url) async {
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!ok && mounted) showMessage(context, 'Não deu para abrir.');
  }

  Future<void> _baixar(Map arquivo) async {
    try {
      final url = await _client.storage
          .from('envios')
          .createSignedUrl(arquivo['path'] as String, 600);
      await _abrir(url);
    } catch (_) {
      if (mounted) showMessage(context, 'Não deu para abrir o arquivo.');
    }
  }

  Future<void> _responder(Map<String, dynamic> pedido, String status) async {
    final id = pedido['id'] as String;
    final paths = [
      for (final a in pedido['arquivos'] as List) (a as Map)['path'] as String,
    ];
    final apaga = paths.isNotEmpty && status != 'aprovado';
    if (apaga) {
      final ok = await confirmAction(
        context,
        title: status == 'recusado'
            ? 'Recusar este envio?'
            : 'Já copiou para o Drive?',
        message: 'Os arquivos enviados são apagados daqui para liberar espaço.',
        confirmLabel: status == 'recusado' ? 'Recusar' : 'Já copiei',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _respondendo.add(id));
    try {
      await _client
          .from('pedidos_acervo')
          .update({
            'status': status,
            'respondido_em': DateTime.now().toUtc().toIso8601String(),
            'respondido_por': _client.auth.currentUser?.id,
          })
          .eq('id', id);
      if (apaga) await _client.storage.from('envios').remove(paths);
      if (mounted) {
        showMessage(context, 'Quem pediu vai ver a resposta nos Avisos.');
      }
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Não deu para salvar. Tente de novo.');
      }
    }
    await _load();
    if (mounted) setState(() => _respondendo.remove(id));
  }

  static final _anexo = TextButton.styleFrom(padding: EdgeInsets.zero);

  @override
  Widget build(BuildContext context) {
    final pedidos = _pedidos;
    final titulo = widget.envios ? 'Edições enviadas' : 'Edições pedidas';
    final muted = TextStyle(
      fontSize: 15,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          pedidos == null || pedidos.isEmpty
              ? titulo
              : '$titulo (${pedidos.length}'
                    '${pedidos.length == _limite ? ' mais antigas' : ''})',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        if (_failed)
          Row(
            children: [
              const Expanded(child: Text('Não deu para carregar os pedidos.')),
              TextButton(onPressed: _load, child: const Text('Tentar de novo')),
            ],
          )
        else if (pedidos == null)
          const LinearProgressIndicator()
        else if (pedidos.isEmpty)
          Text(
            widget.envios
                ? 'Nenhum envio esperando.'
                : 'Nenhum pedido em aberto.',
            style: muted,
          ),
        for (final p in pedidos ?? const <Map<String, dynamic>>[])
          Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p['titulo'] as String,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if ((p['detalhe'] as String).isNotEmpty)
                  Text(
                    p['detalhe'] as String,
                    style: const TextStyle(fontSize: 16, height: 1.4),
                  ),
                Text(
                  '${(p['perfis'] as Map?)?['nome'] ?? 'Membro'}, '
                  '${relativeTime(p['criado_em'] as String?)}',
                  style: muted,
                ),
                if (p['status'] == 'aprovado')
                  const Text(
                    'Aprovado. Falta copiar para o Drive.',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                if ((p['link'] as String).isNotEmpty)
                  TextButton.icon(
                    onPressed: () => _abrir(p['link'] as String),
                    style: _anexo,
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    label: Text(
                      Uri.parse(p['link'] as String).host,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                for (final Map a in p['arquivos'] as List)
                  TextButton.icon(
                    onPressed: () => _baixar(a),
                    style: _anexo,
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: Text(
                      '${a['nome']}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    if (widget.envios && p['status'] == 'aberto')
                      FilledButton(
                        onPressed: _respondendo.contains(p['id'])
                            ? null
                            : () => _responder(p, 'aprovado'),
                        child: const Text('Aprovar'),
                      )
                    else
                      FilledButton(
                        onPressed: _respondendo.contains(p['id'])
                            ? null
                            : () => _responder(p, 'adicionado'),
                        child: const Text('Já está no acervo'),
                      ),
                    TextButton(
                      onPressed: _respondendo.contains(p['id'])
                          ? null
                          : () => _responder(p, 'recusado'),
                      child: Text(widget.envios ? 'Recusar' : 'Não vai entrar'),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}
