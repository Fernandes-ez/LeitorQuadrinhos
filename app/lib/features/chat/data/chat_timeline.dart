import '../../../shared/text_utils.dart';

/// O que aparece em uma conversa, do mais antigo para o mais novo.
sealed class ChatEntry {
  const ChatEntry();
}

class ChatDay extends ChatEntry {
  const ChatDay(this.label);

  final String label;
}

/// Linha antes da primeira mensagem que a pessoa ainda não viu.
class ChatNewLine extends ChatEntry {
  const ChatNewLine(this.count);

  final int count;
}

class ChatMessage extends ChatEntry {
  const ChatMessage(this.data, {required this.showName});

  final Map<String, dynamic> data;

  /// Falso quando a mensagem anterior é da mesma pessoa.
  final bool showName;
}

/// Separa [messages], da mais antiga para a mais nova, por dia. A linha de
/// novas entra antes de [firstNewId].
List<ChatEntry> buildTimeline(
  List<Map<String, dynamic>> messages, {
  String? firstNewId,
  int newCount = 0,
  DateTime? now,
}) {
  final entries = <ChatEntry>[];
  DateTime? dia;
  String? autor;
  for (final m in messages) {
    final data =
        DateTime.tryParse((m['criado_em'] as String?) ?? '')?.toLocal() ??
        DateTime.now();
    final d = DateTime(data.year, data.month, data.day);
    if (d != dia) {
      final label = relativeDay(m['criado_em'] as String?, now: now);
      entries.add(
        ChatDay(
          label.isEmpty
              ? 'Hoje'
              : '${label[0].toUpperCase()}${label.substring(1)}',
        ),
      );
      dia = d;
      autor = null;
    }
    if (m['id'] == firstNewId) {
      entries.add(ChatNewLine(newCount));
      autor = null;
    }
    entries.add(ChatMessage(m, showName: m['usuario_id'] != autor));
    autor = m['usuario_id'] as String?;
  }
  return entries;
}
