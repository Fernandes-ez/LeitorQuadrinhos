import 'package:flutter/material.dart';

import '../../../shared/widgets/sheets.dart';
import '../data/profile_service.dart';

/// Abre a edição do perfil. Devolve o que foi salvo ou nulo, se nada mudou.
Future<({String nome, String bio})?> showEditProfileSheet(
  BuildContext context, {
  required String nome,
  required String bio,
}) => showAppSheet(context, builder: (_) => _EditProfile(nome, bio));

class _EditProfile extends StatefulWidget {
  const _EditProfile(this.nome, this.bio);

  final String nome;
  final String bio;

  @override
  State<_EditProfile> createState() => _EditProfileState();
}

class _EditProfileState extends State<_EditProfile> {
  final _formKey = GlobalKey<FormState>();
  late final _nome = TextEditingController(text: widget.nome);
  late final _bio = TextEditingController(text: widget.bio);
  bool _saving = false;
  bool _failed = false;

  @override
  void dispose() {
    _nome.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !(_formKey.currentState?.validate() ?? false)) return;
    final novo = (
      nome: _nome.text.trim().replaceAll(RegExp(r'\s+'), ' '),
      bio: _bio.text.trim(),
    );
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await ProfileService().saveProfile(nome: novo.nome, bio: novo.bio);
      if (mounted) Navigator.pop(context, novo);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Form(
    key: _formKey,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Editar perfil', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 16),
        TextFormField(
          controller: _nome,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          maxLength: 60,
          decoration: const InputDecoration(labelText: 'Nome', counterText: ''),
          validator: (v) =>
              (v?.trim().length ?? 0) < 2 ? 'Informe seu nome.' : null,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _bio,
          textCapitalization: TextCapitalization.sentences,
          maxLength: 160,
          minLines: 3,
          maxLines: 5,
          decoration: const InputDecoration(
            labelText: 'Bio',
            alignLabelWithHint: true,
            hintText: 'O que você gosta de ler?',
          ),
        ),
        if (_failed) ...[
          const SizedBox(height: 4),
          Text(
            'Não deu para salvar. Confira a internet e tente de novo.',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _saving ? null : _save,
          style: FilledButton.styleFrom(minimumSize: const Size(56, 48)),
          child: Text(_saving ? 'Salvando…' : 'Salvar'),
        ),
      ],
    ),
  );
}
