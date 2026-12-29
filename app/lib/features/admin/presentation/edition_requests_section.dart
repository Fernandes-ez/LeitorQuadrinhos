import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/text_utils.dart';
import '../../../shared/widgets/sheets.dart';

/// Edições que os membros pediram e ainda esperam resposta.
class EditionRequestsSection extends StatefulWidget {
  const EditionRequestsSection({super.key});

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
            'id, titulo, detalhe, criado_em, '
            'perfis!pedidos_acervo_usuario_id_fkey(nome)',
          )
          .eq('status', 'aberto')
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

  Future<void> _responder(String id, String status) async {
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

  @override
  Widget build(BuildContext context) {
    final pedidos = _pedidos;
    final muted = TextStyle(
      fontSize: 15,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          pedidos == null || pedidos.isEmpty
              ? 'Edições pedidas'
              : 'Edições pedidas (${pedidos.length}'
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
          Text('Nenhum pedido em aberto.', style: muted),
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
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _respondendo.contains(p['id'])
                          ? null
                          : () => _responder(p['id'] as String, 'adicionado'),
                      child: const Text('Já está no acervo'),
                    ),
                    TextButton(
                      onPressed: _respondendo.contains(p['id'])
                          ? null
                          : () => _responder(p['id'] as String, 'recusado'),
                      child: const Text('Não vai entrar'),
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
