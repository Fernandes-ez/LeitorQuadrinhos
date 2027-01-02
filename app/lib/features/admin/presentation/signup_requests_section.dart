import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/text_utils.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/sheets.dart';

/// Pedidos de cadastro que o administrador aceita ou recusa.
class SignupRequestsSection extends StatefulWidget {
  const SignupRequestsSection({super.key, required this.onAccepted});

  /// Um pedido aceito virou membro.
  final VoidCallback onAccepted;

  @override
  State<SignupRequestsSection> createState() => _SignupRequestsSectionState();
}

class _SignupRequestsSectionState extends State<SignupRequestsSection> {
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
          .from('solicitacoes_cadastro')
          .select(
            'id, nome, email, mensagem, status, criado_em, '
            'email_confirmado_em',
          )
          .neq('status', 'aceita')
          .order('criado_em', ascending: true);
      if (!mounted) return;
      setState(() {
        _pedidos = rows;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _responder(
    Map<String, dynamic> pedido, {
    required bool aceitar,
  }) async {
    final id = pedido['id'] as String;
    final nome = pedido['nome'] as String;
    if (!aceitar) {
      final ok = await confirmAction(
        context,
        title: 'Recusar $nome?',
        message:
            'A pessoa fica sem acesso. Você ainda pode aceitar depois, '
            'na lista de recusados.',
        confirmLabel: 'Recusar',
      );
      if (!ok || !mounted) return;
    }
    if (aceitar && pedido['email_confirmado_em'] == null) {
      final ok = await confirmAction(
        context,
        title: 'Aceitar $nome sem confirmar o e-mail?',
        message:
            'A pessoa ainda não abriu o link que mandamos. Se o endereço '
            'estiver errado, ela não recebe a resposta nem recupera a senha.',
        confirmLabel: 'Aceitar',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _respondendo.add(id));
    try {
      await _client.rpc(
        'responder_solicitacao_cadastro',
        params: {'p_id': id, 'p_aceitar': aceitar},
      );
      if (!mounted) return;
      if (aceitar) widget.onAccepted();
      showMessage(
        context,
        aceitar ? '$nome agora faz parte do clube.' : 'Pedido recusado.',
      );
    } on PostgrestException catch (e) {
      if (mounted) showMessage(context, e.message);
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
    final theme = Theme.of(context);
    final pedidos = _pedidos;
    final pendentes = [...?pedidos?.where((p) => p['status'] == 'pendente')];
    final recusados = [...?pedidos?.where((p) => p['status'] == 'recusada')];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          pendentes.isEmpty
              ? 'Pedidos de cadastro'
              : 'Pedidos de cadastro (${pendentes.length})',
          style: theme.textTheme.titleLarge,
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
        else if (pendentes.isEmpty)
          Text(
            'Ninguém esperando resposta.',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
        for (final p in pendentes) _card(p),
        if (recusados.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            title: Text('Recusados (${recusados.length})'),
            children: [for (final p in recusados) _card(p)],
          ),
      ],
    );
  }

  Widget _card(Map<String, dynamic> p) {
    final theme = Theme.of(context);
    final mensagem = (p['mensagem'] as String?) ?? '';
    final ocupado = _respondendo.contains(p['id']);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              p['nome'] as String,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            Text(
              '${p['email']}, ${relativeTime(p['criado_em'] as String?)}',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            Text(
              p['email_confirmado_em'] == null
                  ? 'E-mail ainda não confirmado'
                  : 'E-mail confirmado',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (mensagem.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(mensagem, style: const TextStyle(fontSize: 16)),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: ocupado
                      ? null
                      : () => _responder(p, aceitar: true),
                  child: const Text('Aceitar'),
                ),
                if (p['status'] == 'pendente')
                  TextButton(
                    onPressed: ocupado
                        ? null
                        : () => _responder(p, aceitar: false),
                    child: const Text('Recusar'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
