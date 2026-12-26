const _accents = {
  'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', //
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
  'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
  'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
  'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
  'ç': 'c', 'ñ': 'n',
};

/// Minúsculas e sem acentos, para comparar textos digitados.
String foldText(String text) =>
    text.toLowerCase().split('').map((c) => _accents[c] ?? c).join();

/// A pasta "Sagas" de uma editora ocupa o lugar de um personagem, mas reúne
/// sagas e eventos de vários.
bool isSagaCollection(Map<dynamic, dynamic>? personagem) =>
    foldText((personagem?['nome'] as String?) ?? '').trim() == 'sagas';

/// "hoje", "ontem", o dia da semana ou a data, para [iso].
String relativeDay(String? iso, {DateTime? now}) {
  final date = DateTime.tryParse(iso ?? '')?.toLocal();
  if (date == null) return '';
  final today = now ?? DateTime.now();
  final days = DateTime.utc(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime.utc(date.year, date.month, date.day)).inDays;
  if (days <= 0) return 'hoje';
  if (days == 1) return 'ontem';
  if (days < 7) {
    const names = [
      'segunda', 'terça', 'quarta', 'quinta', 'sexta', 'sábado', 'domingo', //
    ];
    return names[date.weekday - 1];
  }
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.day)}/${two(date.month)}';
}

/// "1 saga", "3 sagas".
String countLabel(int n, String one, String many) =>
    '$n ${n == 1 ? one : many}';
