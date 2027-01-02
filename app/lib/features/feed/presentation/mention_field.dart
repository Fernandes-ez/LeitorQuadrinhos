import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../data/mentions.dart';
import 'mention_text.dart';

/// Texto com marcas: destaca as prontas e sabe qual está sendo escrita.
class MentionController extends TextEditingController {
  MentionController({Future<MentionSource> Function()? load})
    : _load = load ?? MentionSource.load;

  final Future<MentionSource> Function() _load;
  final _marcas = <Mention>[];
  Future<MentionSource>? _source;

  /// Pessoas e acervo, carregados no primeiro @.
  Future<MentionSource> get source => _source ??= _load();

  void retry() {
    _source = null;
    notifyListeners();
  }

  /// As marcas que estão no texto, prontas para gravar.
  List<Mention> get marcas => usedMentions(text.trim(), _marcas);

  ({int start, String query})? get active => selection.isCollapsed
      ? activeMention(text, selection.baseOffset, _marcas)
      : null;

  /// Abre as sugestões no ponto do cursor.
  void startMention() {
    final cursor = selection.isValid ? selection.end : text.length;
    if (activeMention(text, cursor, _marcas)?.query.isEmpty ?? false) return;
    final antes = text.substring(0, cursor);
    _replace(
      cursor,
      cursor,
      antes.isEmpty || RegExp(r'\s$').hasMatch(antes) ? '@' : ' @',
    );
  }

  /// Troca o "@..." em andamento por [m].
  void pick(Mention m) {
    final a = active;
    if (a == null) return;
    _replace(a.start, selection.baseOffset, '@${_add(m).nome} ');
  }

  /// Começa o texto com [m], como nas respostas.
  void prepend(Mention m) {
    final pronta = _add(m);
    if (text.startsWith('@${pronta.nome}')) return;
    _replace(0, 0, '@${pronta.nome} ', cursorAtEnd: true);
  }

  /// Abre um texto já publicado, com as [marcas] dele.
  void open(String texto, List<Mention> marcas) {
    _marcas
      ..clear()
      ..addAll(marcas);
    value = TextEditingValue(
      text: texto,
      selection: TextSelection.collapsed(offset: texto.length),
    );
  }

  /// Duas coisas com o mesmo nome ganham nomes diferentes no texto.
  Mention _add(Mention m) {
    final igual = _marcas.where((x) => x.sameTarget(m)).firstOrNull;
    if (igual != null) return igual;
    var nova = m;
    for (var n = 1; _marcas.any((x) => x.nome == nova.nome); n++) {
      nova = m.renamed(
        n == 1 && m.detalhe.isNotEmpty
            ? '${m.nome} (${m.detalhe})'
            : '${m.nome} ($n)',
      );
    }
    _marcas.add(nova);
    return nova;
  }

  void _replace(int de, int ate, String novo, {bool cursorAtEnd = false}) {
    // Sem dois espaços quando já há um depois do cursor.
    final resto = text.substring(ate);
    final depois = novo.endsWith(' ') && resto.startsWith(' ')
        ? resto.substring(1)
        : resto;
    final texto = text.substring(0, de) + novo + depois;
    value = TextEditingValue(
      text: texto,
      selection: TextSelection.collapsed(
        offset: cursorAtEnd ? texto.length : de + novo.length,
      ),
    );
  }

  @override
  void clear() {
    _marcas.clear();
    super.clear();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (_marcas.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    return TextSpan(
      style: style,
      children: [
        for (final p in splitMentions(text, _marcas))
          TextSpan(
            text: p.text,
            style: p.mention == null ? null : mentionStyle,
          ),
      ],
    );
  }
}

/// Sugestões para o @ que está sendo escrito em [controller]. Sem um, não
/// ocupa espaço.
class MentionSuggestions extends StatelessWidget {
  const MentionSuggestions({
    super.key,
    required this.controller,
    this.maxHeight = 260,
  });

  final MentionController controller;
  final double maxHeight;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final active = controller.active;
      if (active == null) return const SizedBox.shrink();
      return FutureBuilder(
        future: controller.source,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator(minHeight: 2);
          }
          if (snap.hasError) {
            return Row(
              children: [
                const SizedBox(width: 20),
                const Expanded(
                  child: Text(
                    'Não deu para carregar as sugestões.',
                    style: TextStyle(color: AppTheme.textMuted),
                  ),
                ),
                TextButton(
                  onPressed: controller.retry,
                  child: const Text('Tentar de novo'),
                ),
              ],
            );
          }
          final opcoes = snap.data!.search(active.query);
          if (opcoes.isEmpty && active.query.isNotEmpty) {
            return const SizedBox.shrink();
          }
          final dica = active.query.isEmpty;
          // Tocar aqui não conta como sair do campo.
          return TextFieldTapRegion(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: Material(
                color: AppTheme.surfaceCard,
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: opcoes.length + (dica ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (dica && i == 0) {
                      return const Padding(
                        padding: EdgeInsets.fromLTRB(20, 10, 20, 8),
                        child: Text(
                          'Escreva o nome de uma pessoa, personagem, saga, '
                          'editora ou pasta.',
                          style: TextStyle(
                            fontSize: 14,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      );
                    }
                    return _tile(opcoes[i - (dica ? 1 : 0)]);
                  },
                ),
              ),
            ),
          );
        },
      );
    },
  );

  Widget _tile(Mention m) => ListTile(
    dense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    leading: SizedBox(
      width: 36,
      child: Center(
        child: switch (m.kind) {
          MentionKind.pessoa => UserAvatar(
            name: m.nome,
            avatarUrl: m.row['avatar_url'] as String?,
            radius: 18,
          ),
          MentionKind.editora => Text(
            m.nome.substring(0, 1).toUpperCase(),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          _ => SagaCover(saga: m.row, width: 30, radius: 4),
        },
      ),
    ),
    title: Text(
      m.nome,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    ),
    subtitle: Text(
      m.detalhe,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
    ),
    onTap: () => controller.pick(m),
  );
}
