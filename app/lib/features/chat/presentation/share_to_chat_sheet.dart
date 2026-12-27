import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sheets.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../data/chat_service.dart';

/// Pergunta em qual conversa indicar uma saga ou edição e envia.
Future<void> showShareToChatSheet(
  BuildContext context, {
  required String sagaId,
  String? capituloId,
}) async {
  final service = ChatService();
  final conversas = service.load(withActivity: false);
  // Quem trata a falha é a própria folha.
  conversas.ignore();
  final enviada = await showAppSheet<Conversation>(
    context,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Indicar para quem?', style: Theme.of(ctx).textTheme.titleLarge),
        const SizedBox(height: 8),
        FutureBuilder(
          future: conversas,
          builder: (ctx, snap) {
            if (snap.hasError) {
              return const _Note(
                'Não deu para carregar suas conversas. Confira a internet e '
                'tente de novo.',
              );
            }
            if (!snap.hasData) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final minhas = snap.data!.minhas;
            if (minhas.isEmpty) {
              return const _Note(
                'Você ainda não tem conversas. Comece uma na aba Chat.',
              );
            }
            return Column(
              children: [
                for (final c in minhas)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    minTileHeight: 60,
                    leading: UserAvatar(name: c.name, avatarUrl: c.avatarUrl),
                    title: Text(c.name),
                    subtitle: Text(
                      c.isDm ? 'Conversa' : 'Grupo',
                      style: const TextStyle(color: AppTheme.textMuted),
                    ),
                    trailing: const Text(
                      'Enviar',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onTap: () => Navigator.pop(ctx, c),
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );
  if (enviada == null) return;
  String message;
  try {
    await service.shareWork(enviada.id, sagaId: sagaId, capituloId: capituloId);
    message = 'Indicação enviada para ${enviada.name}.';
  } catch (_) {
    message = 'Não deu para enviar. Tente de novo.';
  }
  if (context.mounted) showMessage(context, message);
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Text(
      text,
      style: const TextStyle(fontSize: 15, color: AppTheme.textMuted),
    ),
  );
}
