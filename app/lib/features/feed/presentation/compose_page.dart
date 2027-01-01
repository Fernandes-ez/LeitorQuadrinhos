import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/sheets.dart';
import '../../catalog/presentation/saga_picker_page.dart';
import '../../home/presentation/inicio_page.dart' show secondaryButtonStyle;
import '../../library/data/library_service.dart';
import '../../reader/presentation/edge_pull_layer.dart' show editionLabel;
import '../data/feed_service.dart' show FeedService;
import 'mention_field.dart';

/// Escrever no Feed. Devolve `true` depois de publicar.
class ComposePage extends StatefulWidget {
  const ComposePage({super.key});

  @override
  State<ComposePage> createState() => _ComposePageState();
}

class _ComposePageState extends State<ComposePage> {
  final _texto = MentionController();
  final _foco = FocusNode();
  Json? _saga;
  Json? _capitulo;
  bool _spoiler = false;
  bool _sending = false;

  /// O que a pessoa está lendo, para marcar com um toque.
  List<SagaProgress> _lendo = const [];

  @override
  void initState() {
    super.initState();
    _texto.addListener(() => setState(() {}));
    _loadReading();
  }

  @override
  void dispose() {
    _texto.dispose();
    _foco.dispose();
    super.dispose();
  }

  Future<void> _loadReading() async {
    try {
      final lendo = await LibraryService().loadProgress(recentes: true);
      if (mounted) setState(() => _lendo = lendo.take(3).toList());
    } catch (_) {
      // Resta a busca.
    }
  }

  Future<void> _search() async {
    final saga = await pickSaga(context, title: 'Sobre qual saga?');
    if (saga != null && mounted) {
      setState(() {
        _saga = saga;
        _capitulo = null;
      });
    }
  }

  Future<void> _publish() async {
    setState(() => _sending = true);
    try {
      await FeedService().publish(
        texto: _texto.text.trim(),
        sagaId: _saga?['id'] as String?,
        capituloId: _capitulo?['id'] as String?,
        spoiler: _spoiler,
        marcas: _texto.marcas,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _sending = false);
      showMessage(context, 'Não deu para publicar. Tente de novo.');
    }
  }

  Future<void> _leave() async {
    final ok = await confirmAction(
      context,
      title: 'Descartar o post?',
      message: 'O que você escreveu não fica guardado.',
      confirmLabel: 'Descartar',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  static const _label = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);

  @override
  Widget build(BuildContext context) {
    final vazio = _texto.text.trim().isEmpty;
    return PopScope(
      canPop: vazio || _sending,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Publicar')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    children: [
                      const Text('Para o clube todo', style: _label),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _texto,
                        focusNode: _foco,
                        autofocus: true,
                        minLines: 5,
                        maxLines: 10,
                        maxLength: 280,
                        textCapitalization: TextCapitalization.sentences,
                        style: const TextStyle(fontSize: 17, height: 1.45),
                        decoration: const InputDecoration(
                          hintText: 'O que você está lendo ou achando?',
                          fillColor: AppTheme.surfaceElevated,
                        ),
                      ),
                      MentionSuggestions(controller: _texto),
                      if (_texto.active == null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () {
                              _foco.requestFocus();
                              _texto.startMention();
                            },
                            style: TextButton.styleFrom(
                              foregroundColor: AppTheme.textPrimary,
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(48, 48),
                            ),
                            child: const Text('@ Marcar alguém ou uma saga'),
                          ),
                        ),
                      const SizedBox(height: 14),
                      const Text('Sobre qual saga?', style: _label),
                      const SizedBox(height: 8),
                      if (_saga case final saga?)
                        _chosen(saga)
                      else ...[
                        for (final p in _lendo) _reading(p),
                        OutlinedButton.icon(
                          onPressed: _search,
                          style: secondaryButtonStyle,
                          icon: const Icon(Icons.search_rounded, size: 18),
                          label: Text(
                            _lendo.isEmpty ? 'Buscar saga' : 'Buscar outra',
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Tem spoiler',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: const Text(
                          'O texto e a saga ficam cobertos até a pessoa tocar.',
                          style: TextStyle(color: AppTheme.textMuted),
                        ),
                        value: _spoiler,
                        onChanged: (v) => setState(() => _spoiler = v),
                      ),
                    ],
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    child: FilledButton(
                      onPressed: vazio || _sending ? null : _publish,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                      ),
                      child: Text(_sending ? 'Publicando' : 'Publicar'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _reading(SagaProgress p) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: OutlinedButton(
      onPressed: () => setState(() {
        _saga = p.saga;
        _capitulo = p.pagina == null ? null : p.atual;
      }),
      style: secondaryButtonStyle.copyWith(alignment: Alignment.centerLeft),
      child: Text(
        [
          (p.saga['titulo'] as String?) ?? 'Saga',
          if (p.pagina != null) editionLabel(p.atual!).toLowerCase(),
        ].join(', '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
  );

  Widget _chosen(Json saga) => Container(
    padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
    decoration: BoxDecoration(
      color: AppTheme.surfaceCard,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      children: [
        SagaCover(
          saga: saga,
          width: 44,
          radius: 7,
          chapterFileId: _capitulo?['drive_file_id'] as String?,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                (saga['titulo'] as String?) ?? 'Saga',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (_capitulo != null)
                Text(
                  editionLabel(_capitulo!),
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppTheme.textMuted,
                  ),
                ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Tirar a saga',
          icon: const Icon(Icons.close_rounded, size: 20),
          onPressed: () => setState(() {
            _saga = null;
            _capitulo = null;
          }),
        ),
      ],
    ),
  );
}
