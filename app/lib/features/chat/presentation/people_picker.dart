import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../data/chat_service.dart';

/// Uma pessoa do clube em uma lista de escolha. Com [selected], mostra uma
/// caixa de marcar.
class PersonTile extends StatelessWidget {
  const PersonTile({
    super.key,
    required this.person,
    required this.onTap,
    this.selected,
  });

  final Json person;
  final VoidCallback onTap;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final nome = (person['nome'] as String?) ?? 'Membro';
    final avatar = UserAvatar(
      name: nome,
      avatarUrl: person['avatar_url'] as String?,
    );
    final detalhe = Text(
      person['_mutual'] == true ? 'Vocês se seguem' : 'Membro do clube',
      style: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
    );
    const nomeStyle = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);
    if (selected == null) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        minTileHeight: 60,
        leading: avatar,
        title: Text(nome, style: nomeStyle),
        subtitle: detalhe,
        onTap: onTap,
      );
    }
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      secondary: avatar,
      title: Text(nome, style: nomeStyle),
      subtitle: detalhe,
      value: selected,
      activeColor: AppTheme.textPrimary,
      checkColor: AppTheme.bgInk,
      onChanged: (_) => onTap(),
    );
  }
}

/// Lista de pessoas para uma folha: toque em uma para escolher.
class PeopleSheet extends StatefulWidget {
  const PeopleSheet({
    super.key,
    required this.title,
    required this.onPick,
    this.where,
    this.emptyMessage = 'Ainda não há outras pessoas no clube.',
  });

  final String title;
  final ValueChanged<Json> onPick;
  final bool Function(Json person)? where;
  final String emptyMessage;

  @override
  State<PeopleSheet> createState() => _PeopleSheetState();
}

class _PeopleSheetState extends State<PeopleSheet> {
  final Future<List<Json>> _people = ChatService().loadPeople();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        FutureBuilder(
          future: _people,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final pessoas = (snap.data ?? const <Json>[])
                .where(widget.where ?? (_) => true)
                .toList();
            if (pessoas.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  snap.hasError
                      ? 'Não deu para carregar. Confira a internet e tente de '
                            'novo.'
                      : widget.emptyMessage,
                  style: const TextStyle(color: AppTheme.textMuted),
                ),
              );
            }
            return Column(
              children: [
                for (final p in pessoas)
                  PersonTile(person: p, onTap: () => widget.onPick(p)),
              ],
            );
          },
        ),
      ],
    );
  }
}
