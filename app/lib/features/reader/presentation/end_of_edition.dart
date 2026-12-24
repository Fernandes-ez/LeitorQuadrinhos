import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/chapter_cover.dart';
import 'chapter_comments_sheet.dart';
import 'edge_pull_layer.dart';
import 'reader_controls.dart';

/// O que vem depois da última página: a próxima edição, a reação à saga e os
/// comentários do clube. Também fecha a leitura contínua.
class EndOfEdition extends StatefulWidget {
  const EndOfEdition({
    super.key,
    required this.capitulo,
    required this.sagaTitle,
    required this.next,
    required this.nextOffline,
    required this.isGuide,
    required this.onNext,
    required this.onExit,
  });

  final Map<String, dynamic> capitulo;
  final String? sagaTitle;
  final Map<String, dynamic>? next;

  /// A próxima edição já está guardada no aparelho.
  final bool nextOffline;

  /// Leitura vinda de um guia, e não da ordem da saga.
  final bool isGuide;
  final VoidCallback onNext;
  final VoidCallback onExit;

  @override
  State<EndOfEdition> createState() => _EndOfEditionState();
}

class _EndOfEditionState extends State<EndOfEdition> {
  final _client = Supabase.instance.client;
  int? _reaction;
  List<Map<String, dynamic>> _comments = const [];

  String get _capituloId => widget.capitulo['id'] as String;
  String? get _sagaId => widget.capitulo['saga_id'] as String?;

  @override
  void initState() {
    super.initState();
    _loadReaction();
    _loadComments();
  }

  Future<void> _loadReaction() async {
    final uid = _client.auth.currentUser?.id;
    final sagaId = _sagaId;
    if (uid == null || sagaId == null) return;
    try {
      final row = await _client
          .from('avaliacoes')
          .select('nota')
          .eq('usuario_id', uid)
          .eq('saga_id', sagaId)
          .maybeSingle();
      final nota = (row?['nota'] as num?)?.toInt();
      if (mounted && _reaction == null) setState(() => _reaction = nota);
    } catch (_) {
      // Sem conexão, nenhuma opção aparece marcada.
    }
  }

  Future<void> _loadComments() async {
    try {
      final rows = await _client
          .from('comentarios')
          .select(
            'id, texto, contem_spoiler, perfis!comentarios_usuario_id_fkey(nome)',
          )
          .eq('capitulo_id', _capituloId)
          .isFilter('parent_id', null)
          .order('criado_em', ascending: false)
          .limit(2);
      if (mounted) {
        setState(() => _comments = [
              for (final r in rows as List<dynamic>)
                Map<String, dynamic>.from(r as Map),
            ]);
      }
    } catch (_) {
      // Sem conexão, só não há prévia.
    }
  }

  Future<void> _react(int nota) async {
    final uid = _client.auth.currentUser?.id;
    final sagaId = _sagaId;
    if (uid == null || sagaId == null) return;
    final before = _reaction;
    setState(() => _reaction = nota);
    try {
      await _client.from('avaliacoes').upsert({
        'usuario_id': uid,
        'saga_id': sagaId,
        'nota': nota,
        'atualizado_em': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _reaction = before);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível salvar. Confira a internet.'),
        ),
      );
    }
  }

  Future<void> _openComments() async {
    await showChapterCommentsSheet(
      context,
      capituloId: _capituloId,
      capituloTitulo: editionLabel(widget.capitulo, withTitle: true),
    );
    _loadComments();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const sectionStyle = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildNext(theme),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: widget.next == null ? widget.onExit : widget.onNext,
          style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
          child: Text(
            widget.next == null ? 'Encerrar a leitura' : 'Ler a próxima',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
        if (_sagaId != null) ...[
          const SizedBox(height: 28),
          const Text('O que está achando da saga?', style: sectionStyle),
          const SizedBox(height: 10),
          Row(
            spacing: 8,
            children: [
              for (final (nota, label) in const [
                (2, 'Amei'),
                (1, 'Curti'),
                (-1, 'Não curti'),
              ])
                Expanded(
                  child: Semantics(
                    selected: _reaction == nota,
                    child: OutlinedButton(
                      onPressed: () => _react(nota),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        foregroundColor: AppTheme.textPrimary,
                        backgroundColor: _reaction == nota
                            ? theme.colorScheme.primaryContainer
                            : null,
                        side: BorderSide(
                          width: _reaction == nota ? 2 : 1,
                          color: _reaction == nota
                              ? theme.colorScheme.primary
                              : const Color(0xFF474E63),
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(label),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 28),
        const Divider(height: 1),
        const SizedBox(height: 10),
        if (_comments.isNotEmpty) ...[
          Row(
            children: [
              const Expanded(
                child: Text('Comentários do clube', style: sectionStyle),
              ),
              TextButton(
                onPressed: _openComments,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  foregroundColor: AppTheme.textPrimary,
                ),
                child: const Text('Ver todos'),
              ),
            ],
          ),
          for (final c in _comments) _buildComment(c),
          const SizedBox(height: 12),
        ] else
          const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _openComments,
          style: readerSecondaryButton,
          icon: const Icon(Icons.forum_outlined, size: 20),
          label: const Text('Comentar esta edição'),
        ),
      ],
    );
  }

  Widget _buildComment(Map<String, dynamic> comment) {
    final author = ((comment['perfis'] as Map?)?['nome'] as String?) ?? 'Membro';
    final spoiler = comment['contem_spoiler'] == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$author  ',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            TextSpan(
              text: spoiler
                  ? 'Comentário com spoiler'
                  : (comment['texto'] as String? ?? ''),
              style: TextStyle(
                color: AppTheme.textMuted,
                fontStyle: spoiler ? FontStyle.italic : null,
              ),
            ),
          ],
        ),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 15, height: 1.45),
      ),
    );
  }

  Widget _buildNext(ThemeData theme) {
    final next = widget.next;
    if (next == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.isGuide ? 'Fim do guia' : 'Você está em dia',
            style: theme.textTheme.headlineLarge,
          ),
          const SizedBox(height: 8),
          Text(
            widget.isGuide
                ? 'Esta era a última edição do guia de leitura.'
                : widget.sagaTitle == null
                    ? 'Não há outra edição depois desta no acervo.'
                    : 'Não há outra edição de ${widget.sagaTitle} no acervo.',
            style: const TextStyle(fontSize: 15, color: AppTheme.textMuted),
          ),
        ],
      );
    }

    final fileId = (next['drive_file_id'] as String?) ?? '';
    final title = editionTitle(next);
    return LayoutBuilder(
      builder: (context, box) {
        final coverWidth = (box.maxWidth * 0.5).clamp(110.0, 176.0);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 18,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: coverWidth,
                height: coverWidth * 1.5,
                child: ChapterCover(driveFileId: fileId, numero: next['numero']),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'A seguir',
                    style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    editionLabel(next),
                    style: theme.textTheme.headlineLarge?.copyWith(height: 1.05),
                  ),
                  if (title != null && next['numero'] != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15),
                    ),
                  ],
                  if (widget.nextOffline) ...[
                    const SizedBox(height: 14),
                    const Row(
                      spacing: 6,
                      children: [
                        Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: AppTheme.textMuted,
                        ),
                        Expanded(
                          child: Text(
                            'Pronta para ler, mesmo sem internet',
                            style: TextStyle(
                              fontSize: 14,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Tela cheia mostrada quando a pessoa avança a partir da última página.
class EndOfEditionScreen extends StatelessWidget {
  const EndOfEditionScreen({
    super.key,
    required this.label,
    required this.onClose,
    required this.child,
  });

  final String label;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.bgInk,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Fechar',
                        style: IconButton.styleFrom(
                          backgroundColor: AppTheme.surfaceElevated,
                          fixedSize: const Size(44, 44),
                        ),
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: onClose,
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
