import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/sheets.dart';
import '../data/chat_service.dart';
import 'people_picker.dart';

/// Criar um grupo. Devolve o grupo criado.
class NewGroupPage extends StatefulWidget {
  const NewGroupPage({super.key});

  @override
  State<NewGroupPage> createState() => _NewGroupPageState();
}

class _NewGroupPageState extends State<NewGroupPage> {
  final _service = ChatService();
  final _nome = TextEditingController();
  final _sobre = TextEditingController();
  final _escolhidas = <String>{};
  late final Future<List<Json>> _pessoas = _service.loadPeople();
  bool _privado = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nome.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _nome.dispose();
    _sobre.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() => _saving = true);
    final Json grupo;
    try {
      grupo = await _service.createGroup(
        nome: _nome.text.trim(),
        descricao: _sobre.text.trim(),
        privado: _privado,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      showMessage(context, 'Não deu para criar o grupo. Tente de novo.');
      return;
    }
    try {
      if (_escolhidas.isNotEmpty) {
        await _service.addMembers(grupo['id'] as String, _escolhidas.toList());
      }
    } catch (_) {
      // O grupo já existe: repetir criaria outro igual.
      if (mounted) {
        showMessage(
          context,
          'O grupo foi criado, mas não deu para chamar as pessoas. Chame-as '
          'pelas opções do grupo.',
        );
      }
    }
    if (mounted) Navigator.pop(context, grupo);
  }

  static const _label = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Novo grupo')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  children: [
                    const Text('Nome do grupo', style: _label),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _nome,
                      autofocus: true,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        hintText: 'Por exemplo, Clube de quinta',
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text('Sobre o quê?', style: _label),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _sobre,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'Opcional'),
                    ),
                    const SizedBox(height: 20),
                    const Text('Quem pode entrar', style: _label),
                    const SizedBox(height: 8),
                    _option(
                      true,
                      'Só convidados',
                      'O grupo não aparece para o resto do clube.',
                    ),
                    const SizedBox(height: 8),
                    _option(
                      false,
                      'Aberto ao clube',
                      'Qualquer membro vê e pode entrar.',
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        const Expanded(
                          child: Text('Chamar pessoas', style: _label),
                        ),
                        Text(
                          countLabel(_escolhidas.length, 'pessoa', 'pessoas'),
                          style: const TextStyle(
                            fontSize: 14,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    FutureBuilder(
                      future: _pessoas,
                      builder: (context, snap) => snap.hasError
                          ? const Text(
                              'Não deu para carregar as pessoas. Você pode '
                              'criar o grupo e chamar depois.',
                              style: TextStyle(color: AppTheme.textMuted),
                            )
                          : Column(
                              children: [
                                for (final p in snap.data ?? const <Json>[])
                                  _person(p),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  child: FilledButton(
                    onPressed: _nome.text.trim().isEmpty || _saving
                        ? null
                        : _create,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    child: Text(_saving ? 'Criando' : 'Criar grupo'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _person(Json p) {
    final id = p['id'] as String;
    final marcada = _escolhidas.contains(id);
    return PersonTile(
      person: p,
      selected: marcada,
      onTap: () => setState(
        () => marcada ? _escolhidas.remove(id) : _escolhidas.add(id),
      ),
    );
  }

  Widget _option(bool privado, String titulo, String detalhe) {
    final ativo = _privado == privado;
    return Semantics(
      button: true,
      selected: ativo,
      child: Material(
        color: AppTheme.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            width: 2,
            color: ativo ? AppTheme.textPrimary : const Color(0xFF2B3040),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _privado = privado),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  titulo,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  detalhe,
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppTheme.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
