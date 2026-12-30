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

/// "48 MB", "1,2 GB".
String sizeLabel(num bytes) {
  final mb = bytes / (1024 * 1024);
  if (mb >= 1024) {
    return '${(mb / 1024).toStringAsFixed(1).replaceAll('.', ',')} GB';
  }
  return mb >= 1 ? '${mb.round()} MB' : 'menos de 1 MB';
}

/// "agora", "há 12 min", "há 2 h", "ontem" ou a data, para [iso].
String relativeTime(String? iso, {DateTime? now}) {
  final date = DateTime.tryParse(iso ?? '')?.toLocal();
  if (date == null) return '';
  final diff = (now ?? DateTime.now()).difference(date);
  final day = relativeDay(iso, now: now);
  if (day != 'hoje') return day;
  if (diff.inMinutes < 1) return 'agora';
  if (diff.inHours < 1) return 'há ${diff.inMinutes} min';
  return 'há ${diff.inHours} h';
}

/// "Ana", "Ana e Bruno", "Ana, Bruno e Carla".
String joinNames(List<String> names) => names.length < 2
    ? names.join()
    : '${names.take(names.length - 1).join(', ')} e ${names.last}';

/// Hora de [iso] no aparelho, como "14:05".
String clockTime(String? iso) {
  final date = DateTime.tryParse(iso ?? '')?.toLocal();
  if (date == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.hour)}:${two(date.minute)}';
}

/// Data de [iso] no aparelho, com o ano, como "29/12/2026".
String fullDate(String? iso) {
  final date = DateTime.tryParse(iso ?? '')?.toLocal();
  if (date == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.day)}/${two(date.month)}/${date.year}';
}
