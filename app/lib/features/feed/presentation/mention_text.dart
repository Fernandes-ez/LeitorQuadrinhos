import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/sheets.dart';
import '../../catalog/presentation/personagens_page.dart';
import '../../catalog/presentation/saga_detail_page.dart';
import '../../catalog/presentation/sagas_page.dart';
import '../../library/data/library_service.dart' show Json;
import '../../profile/presentation/public_profile_page.dart';
import '../data/mentions.dart';

/// As marcas ficam no branco do texto, mais fortes e sublinhadas.
const mentionStyle = TextStyle(
  fontWeight: FontWeight.w700,
  decoration: TextDecoration.underline,
  decorationColor: Color(0xFF6B7390),
);

/// Abre a página do que foi marcado.
Future<void> openMention(BuildContext context, Mention m) async {
  Future<void> abrir(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  if (m.kind == MentionKind.pessoa) {
    return abrir(PublicProfilePage(userId: m.id, initialName: m.nome));
  }
  final Json? row;
  try {
    row = await Supabase.instance.client
        .from(switch (m.kind) {
          MentionKind.editora => 'editoras',
          MentionKind.personagem => 'personagens',
          _ => 'sagas',
        })
        .select()
        .eq('id', m.id)
        .maybeSingle();
  } catch (_) {
    if (context.mounted) {
      showMessage(context, 'Não deu para abrir. Tente de novo.');
    }
    return;
  }
  if (!context.mounted) return;
  if (row == null) {
    return showMessage(context, '${m.nome} não está mais no acervo.');
  }
  await abrir(switch (m.kind) {
    MentionKind.editora => PersonagensPage(editora: row),
    MentionKind.personagem => SagasPage(personagem: row),
    _ => SagaDetailPage(saga: row, pasta: m.pasta),
  });
}

/// Texto em que cada marca abre a página dela.
class MentionText extends StatefulWidget {
  const MentionText(this.text, {super.key, required this.marcas, this.style});

  final String text;
  final List<Mention> marcas;
  final TextStyle? style;

  @override
  State<MentionText> createState() => _MentionTextState();
}

class _MentionTextState extends State<MentionText> {
  final _toques = <TapGestureRecognizer>[];
  late List<InlineSpan> _spans;

  @override
  void initState() {
    super.initState();
    _build();
  }

  @override
  void didUpdateWidget(MentionText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text || old.marcas != widget.marcas) _build();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  void _clear() {
    for (final t in _toques) {
      t.dispose();
    }
    _toques.clear();
  }

  void _build() {
    _clear();
    _spans = [
      for (final p in splitMentions(widget.text, widget.marcas))
        if (p.mention case final m?)
          TextSpan(
            text: p.text,
            style: mentionStyle,
            recognizer: () {
              final toque = TapGestureRecognizer()
                ..onTap = () => openMention(context, m);
              _toques.add(toque);
              return toque;
            }(),
          )
        else
          TextSpan(text: p.text),
    ];
  }

  @override
  Widget build(BuildContext context) =>
      Text.rich(TextSpan(children: _spans), style: widget.style);
}
