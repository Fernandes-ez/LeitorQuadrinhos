import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/sheets.dart';
import '../../auth/data/device_service.dart';
import '../../chat/presentation/chat_groups_page.dart';
import 'ban_sheet.dart';
import 'password_reset_sheet.dart';

typedef MemberAction = Future<void> Function(PerfilUsuario perfil);

/// Membros do clube: busca no servidor e carrega aos poucos, para a lista
/// continuar leve com muita gente.
class MembersTab extends StatefulWidget {
  const MembersTab({
    super.key,
    required this.onCreate,
    required this.onLimit,
    required this.onReset,
    required this.onRestore,
    this.onSetAdmin,
  });

  final Future<void> Function() onCreate;
  final MemberAction onLimit;
  final MemberAction onReset;
  final MemberAction onRestore;

  /// Dá ou tira a administração. Nulo para quem não é o dono do clube.
  final MemberAction? onSetAdmin;

  @override
  State<MembersTab> createState() => _MembersTabState();
}

class _MembersTabState extends State<MembersTab>
    with AutomaticKeepAliveClientMixin {
  static const _pageSize = 30;

  final _busca = TextEditingController();
  Timer? _debounce;
  List<PerfilUsuario>? _membros;
  int _total = 0;
  bool _carregando = false;
  bool _failed = false;

  /// Só a resposta da busca mais recente vale.
  int _pedido = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load(_pageSize);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _busca.dispose();
    super.dispose();
  }

  Future<void> _load(int quantos) async {
    final pedido = ++_pedido;
    setState(() => _carregando = true);
    try {
      var query = Supabase.instance.client
          .from('perfis')
          .select('*, banimentos(ate, motivo)');
      // % e _ são curingas na busca do banco.
      final texto = _busca.text.trim().replaceAllMapped(
        RegExp(r'[\\%_]'),
        (m) => '\\${m[0]}',
      );
      if (texto.isNotEmpty) query = query.ilike('nome', '%$texto%');
      final res = await query
          .order('nome', ascending: true)
          .order('id', ascending: true)
          .range(0, quantos - 1)
          .count();
      if (!mounted || pedido != _pedido) return;
      setState(() {
        _membros = res.data.map(PerfilUsuario.fromMap).toList();
        _total = res.count;
        _failed = false;
        _carregando = false;
      });
    } catch (_) {
      if (!mounted || pedido != _pedido) return;
      setState(() {
        _failed = true;
        _carregando = false;
      });
    }
  }

  Future<void> _reload() {
    final atual = _membros?.length ?? 0;
    return _load(atual < _pageSize ? _pageSize : atual);
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 300),
      () => _load(_pageSize),
    );
  }

  void _options(PerfilUsuario p) {
    VoidCallback run(MemberAction action) => () async {
      await action(p);
      if (mounted) await _reload();
    };
    final eu = Supabase.instance.client.auth.currentUser?.id;
    showActionSheet(
      context,
      title: p.nome,
      actions: [
        // Quem está sem acesso não leria a mensagem.
        if (p.id != eu && p.ativo && p.banimento == null)
          (
            icon: Icons.chat_bubble_outline_rounded,
            label: 'Enviar mensagem',
            detail: 'Abre a conversa privada com a pessoa',
            onTap: () => ChatGroupsPage.openDmWith(
              context,
              userId: p.id,
              userName: p.nome,
              avatarUrl: p.avatarUrl,
            ),
          ),
        (
          icon: Icons.devices_rounded,
          label: 'Mudar o limite de aparelhos',
          detail: null,
          onTap: run(widget.onLimit),
        ),
        if (p.aparelhos.isNotEmpty)
          (
            icon: Icons.phonelink_erase_rounded,
            label: 'Liberar os aparelhos',
            detail: 'Para quem trocou de celular',
            onTap: run(widget.onReset),
          ),
        (
          icon: Icons.key_rounded,
          label: 'Resetar a senha',
          detail: 'Envia um link ao e-mail cadastrado',
          onTap: () => showPasswordResetSheet(context, p),
        ),
        if (widget.onSetAdmin case final onSetAdmin?
            when !p.isOwner &&
                (p.isAdmin || (p.ativo && p.banimento == null)))
          (
            icon: p.isAdmin
                ? Icons.remove_moderator_outlined
                : Icons.add_moderator_outlined,
            label: p.isAdmin ? 'Tirar a administração' : 'Tornar administrador',
            detail: null,
            onTap: run(onSetAdmin),
          ),
        if (p.banimento != null || !p.ativo)
          (
            icon: Icons.lock_open_rounded,
            label: p.banimento == null
                ? 'Devolver o acesso'
                : 'Tirar o banimento',
            detail: null,
            onTap: run(widget.onRestore),
          )
        else if (!p.isAdmin)
          (
            icon: Icons.block_rounded,
            label: 'Banir',
            detail: 'Por um tempo ou para sempre',
            onTap: run((p) => showBanSheet(context, p)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final membros = _membros;
    final faltam = _total - (membros?.length ?? 0);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _busca,
                  onChanged: _onSearch,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    hintText: 'Buscar membro pelo nome',
                    prefixIcon: Icon(Icons.search_rounded, size: 20),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () async {
                  await widget.onCreate();
                  if (mounted) await _reload();
                },
                child: const Text('Criar conta'),
              ),
            ],
          ),
        ),
        Expanded(
          child: membros == null && !_failed
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                  itemCount: (membros?.length ?? 0) + 2,
                  itemBuilder: (context, i) {
                    if (i == 0) return _status();
                    if (i <= (membros?.length ?? 0)) {
                      return _tile(membros![i - 1]);
                    }
                    if (faltam <= 0 || _failed) return const SizedBox.shrink();
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: _carregando
                            ? null
                            : () => _load(membros!.length + _pageSize),
                        child: Text(
                          _carregando ? 'Carregando…' : 'Ver mais ($faltam)',
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _status() {
    if (_failed) {
      return Row(
        children: [
          const Expanded(child: Text('Não deu para carregar os membros.')),
          TextButton(onPressed: _reload, child: const Text('Tentar de novo')),
        ],
      );
    }
    final buscando = _busca.text.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        switch (_total) {
          0 => 'Ninguém com esse nome.',
          1 => buscando ? '1 pessoa encontrada' : '1 membro',
          _ => buscando ? '$_total pessoas encontradas' : '$_total membros',
        },
        style: TextStyle(
          fontSize: 15,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _tile(PerfilUsuario p) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(p.nome, style: const TextStyle(fontWeight: FontWeight.w600)),
    subtitle: Text(memberStatus(p)),
    trailing: const Icon(Icons.more_vert_rounded),
    onTap: () => _options(p),
  );
}

/// "Banido para sempre, 1 de 2 aparelhos" ou "Administrador, 3 aparelhos".
@visibleForTesting
String memberStatus(PerfilUsuario p) {
  final n = p.aparelhos.length;
  final aparelhos = p.hasUnlimitedDevices
      ? (n == 1 ? '1 aparelho' : '$n aparelhos')
      : '$n de ${p.limiteAparelhos} '
            '${p.limiteAparelhos == 1 ? 'aparelho' : 'aparelhos'}';
  return [
    if (p.banimento case final b?)
      'Banido ${b.prazo}'
    else if (!p.ativo)
      'Sem acesso',
    if (p.isAdmin) 'Administrador',
    aparelhos,
  ].join(', ');
}
