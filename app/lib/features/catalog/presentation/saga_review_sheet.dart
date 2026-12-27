import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sheets.dart';

typedef SagaReview = ({
  int? nota,
  String resenha,
  List<String> climas,
  bool publicar,
});

const _notas = {2: 'Amei', 1: 'Curti', -1: 'Não curti'};
const _climas = [
  'Sombrio',
  'Ação rápida',
  'Emocionante',
  'Reviravolta',
  'Divertido',
  'Épico',
];

/// "Amei", "Curti" ou "Não curti"; nulo sem nota.
String? ratingLabel(int? nota) => _notas[nota];

/// Climas de uma avaliação, com o nome atual dos que já mudaram.
List<String> moodsOf(Object? raw) => [
  for (final c in (raw as List<dynamic>?) ?? const [])
    c == 'Plot twist' ? 'Reviravolta' : '$c',
];

/// O texto de uma opinião no Feed. A nota e os climas vão entre colchetes, no
/// formato que as versões anteriores do app já mostram.
String reviewPostText(SagaReview r) {
  final detalhes = [?ratingLabel(r.nota), ...r.climas].join(' • ');
  return [r.resenha, if (detalhes.isNotEmpty) '[$detalhes]'].join(' ').trim();
}

/// Separa o que [reviewPostText] juntou.
({String texto, List<String> detalhes}) parseReviewPost(String post) {
  final m = RegExp(r'^(.*?)\s*\[([^\[\]]+)\]$', dotAll: true).firstMatch(post);
  if (m == null) return (texto: post, detalhes: const []);
  return (texto: m[1]!, detalhes: moodsOf(m[2]!.split(' • ')));
}

/// Nota, texto e clima da saga. Devolve nulo quando a pessoa fecha sem salvar.
Future<SagaReview?> showSagaReviewSheet(
  BuildContext context, {
  required int? nota,
  required String resenha,
  required List<String> climas,
}) => showAppSheet<SagaReview>(
  context,
  builder: (_) => _ReviewForm(nota: nota, resenha: resenha, climas: climas),
);

class _ReviewForm extends StatefulWidget {
  const _ReviewForm({
    required this.nota,
    required this.resenha,
    required this.climas,
  });

  final int? nota;
  final String resenha;
  final List<String> climas;

  @override
  State<_ReviewForm> createState() => _ReviewFormState();
}

class _ReviewFormState extends State<_ReviewForm> {
  late final _texto = TextEditingController(text: widget.resenha);
  late int? _nota = widget.nota;
  late final _escolhidos = widget.climas.toSet();

  /// Quem só ajusta uma opinião antiga não publica de novo sem querer.
  late bool _publicar = widget.resenha.isEmpty && widget.climas.isEmpty;

  @override
  void dispose() {
    _texto.dispose();
    super.dispose();
  }

  void _save() {
    final resenha = _texto.text.trim();
    final climas = _climas.where(_escolhidos.contains).toList();
    Navigator.pop(context, (
      nota: _nota,
      resenha: resenha,
      climas: climas,
      publicar: _publicar && (resenha.isNotEmpty || climas.isNotEmpty),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final temConteudo = _texto.text.trim().isNotEmpty || _escolhidos.isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'O que você achou?',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              if (_nota != null)
                TextButton(
                  onPressed: () => setState(() => _nota = null),
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.textMuted,
                    minimumSize: const Size(44, 48),
                  ),
                  child: const Text('Tirar a nota'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            for (final (i, e) in _notas.entries.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                child: _Choice(
                  label: e.value,
                  selected: _nota == e.key,
                  height: 52,
                  radius: 14,
                  onTap: () =>
                      setState(() => _nota = _nota == e.key ? null : e.key),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 18),
        const Text(
          'Escreva, se quiser',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _texto,
          minLines: 3,
          maxLines: 6,
          maxLength: 280,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'Sem spoilers, em até 280 letras',
            fillColor: AppTheme.surfaceElevated,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Clima da história',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in _climas)
              _Choice(
                label: c,
                selected: _escolhidos.contains(c),
                onTap: () => setState(() {
                  if (!_escolhidos.remove(c)) _escolhidos.add(c);
                }),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (temConteudo)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Publicar também no Feed'),
            value: _publicar,
            onChanged: (v) => setState(() => _publicar = v),
          ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _save,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
    this.height = 44,
    this.radius = 22,
  });

  final String label;
  final bool selected;
  final double height;
  final double radius;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? AppTheme.textPrimary : AppTheme.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(
            color: selected ? AppTheme.textPrimary : const Color(0xFF474E63),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: selected ? AppTheme.bgInk : AppTheme.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
