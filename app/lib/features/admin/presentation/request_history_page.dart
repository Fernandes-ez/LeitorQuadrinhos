import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/text_utils.dart';

/// Tudo o que a administração já respondeu, do mais recente ao mais antigo.
class RequestHistoryPage extends StatelessWidget {
  const RequestHistoryPage({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Histórico de pedidos'),
        bottom: const TabBar(
          tabs: [
            Tab(text: 'Pedidas'),
            Tab(text: 'Enviadas'),
            Tab(text: 'Cadastros'),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: const TabBarView(
              children: [
                _HistoryList(_Tipo.pedido),
                _HistoryList(_Tipo.envio),
                _HistoryList(_Tipo.cadastro),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

enum _Tipo { pedido, envio, cadastro }

class _HistoryList extends StatefulWidget {
  const _HistoryList(this.tipo);

  final _Tipo tipo;

  @override
  State<_HistoryList> createState() => _HistoryListState();
}

class _HistoryListState extends State<_HistoryList>
    with AutomaticKeepAliveClientMixin {
  static const _porVez = 30;

  final _client = Supabase.instance.client;
  final _itens = <Map<String, dynamic>>[];
  bool _temMais = false;
  bool _carregando = false;
  bool _falhou = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _carregando = true;
      _falhou = false;
    });
    try {
      final consulta = widget.tipo == _Tipo.cadastro
          ? _client
                .from('solicitacoes_cadastro')
                .select(
                  'id, nome, email, mensagem, status, criado_em, respondido_em, '
                  'quem:perfis!solicitacoes_cadastro_respondido_por_fkey(nome)',
                )
                .inFilter('status', ['aceita', 'recusada'])
          : _client
                .from('pedidos_acervo')
                .select(
                  'id, titulo, detalhe, status, criado_em, respondido_em, '
                  'autor:perfis!pedidos_acervo_usuario_id_fkey(nome), '
                  'quem:perfis!pedidos_acervo_respondido_por_fkey(nome)',
                )
                .eq('tipo', widget.tipo.name)
                .inFilter('status', ['adicionado', 'recusado']);
      // Um a mais, só para saber se há outra página.
      final rows = await consulta
          .order('respondido_em', ascending: false)
          .order('id', ascending: true)
          .range(_itens.length, _itens.length + _porVez);
      if (!mounted) return;
      setState(() {
        _itens.addAll(rows.take(_porVez));
        _temMais = rows.length > _porVez;
      });
    } catch (_) {
      if (mounted) setState(() => _falhou = true);
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      itemCount: _itens.length + 1,
      itemBuilder: (context, i) =>
          i < _itens.length ? _item(_itens[i]) : _rodape(),
    );
  }

  Widget _rodape() {
    if (_falhou) {
      return Row(
        children: [
          const Expanded(child: Text('Não deu para carregar o histórico.')),
          TextButton(onPressed: _load, child: const Text('Tentar de novo')),
        ],
      );
    }
    if (_carregando) return const LinearProgressIndicator();
    if (_temMais) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton(onPressed: _load, child: const Text('Ver mais')),
      );
    }
    if (_itens.isNotEmpty) return const SizedBox.shrink();
    return Text(switch (widget.tipo) {
      _Tipo.pedido => 'Nenhum pedido respondido ainda.',
      _Tipo.envio => 'Nenhum envio respondido ainda.',
      _Tipo.cadastro => 'Nenhum cadastro respondido ainda.',
    }, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant));
  }

  Widget _item(Map<String, dynamic> p) {
    final cores = Theme.of(context).colorScheme;
    final cadastro = widget.tipo == _Tipo.cadastro;
    final muted = TextStyle(fontSize: 15, color: cores.onSurfaceVariant);
    final texto = (p[cadastro ? 'mensagem' : 'detalhe'] as String?) ?? '';
    final autor = cadastro
        ? p['email'] as String
        : (p['autor'] as Map?)?['nome'] as String? ?? 'Membro';
    final quem = (p['quem'] as Map?)?['nome'] as String?;
    final negado = p['status'] == 'recusado' || p['status'] == 'recusada';
    final resposta = switch (p['status']) {
      'adicionado' => 'Entrou no acervo',
      'aceita' => 'Aceito',
      'recusado' when widget.tipo == _Tipo.pedido => 'Não vai entrar',
      _ => 'Recusado',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            p[cadastro ? 'nome' : 'titulo'] as String,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          if (texto.isNotEmpty)
            Text(texto, style: const TextStyle(fontSize: 16, height: 1.4)),
          Text('$autor, ${fullDate(p['criado_em'] as String?)}', style: muted),
          Text.rich(
            TextSpan(
              text: resposta,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: negado ? cores.error : cores.onSurface,
              ),
              children: [
                TextSpan(
                  text:
                      ' em ${fullDate(p['respondido_em'] as String?)}'
                      '${quem == null ? '' : ', por $quem'}',
                  style: muted.copyWith(fontWeight: FontWeight.w400),
                ),
              ],
            ),
            style: const TextStyle(fontSize: 15),
          ),
        ],
      ),
    );
  }
}
