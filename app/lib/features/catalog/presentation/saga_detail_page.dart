import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/chapter_cover.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/sheets.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../chat/presentation/share_to_chat_sheet.dart';
import '../../home/presentation/inicio_page.dart' show secondaryButtonStyle;
import '../../library/data/library_service.dart';
import '../../profile/presentation/public_profile_page.dart';
import '../../reader/data/comic_reader_service.dart';
import '../../reader/presentation/chapter_comments_sheet.dart';
import '../../reader/presentation/edge_pull_layer.dart'
    show editionLabel, editionTitle;
import '../../reader/presentation/reader_page.dart';
import '../../requests/presentation/request_edition.dart';
import 'saga_review_sheet.dart';
import 'tag_sagas_page.dart';

/// Texto do botão principal da saga.
@visibleForTesting
String startReadingLabel({
  required Object? numero,
  required bool single,
  required bool hasStarted,
  required bool inProgress,
  required bool readAll,
}) {
  if (readAll) return 'Ler de novo';
  if (single) return inProgress ? 'Continuar' : 'Ler';
  return hasStarted ? 'Continuar na edição $numero' : 'Ler a edição $numero';
}

/// Separa o nome da pasta, como em "Anuais • Edição 1", do título da edição.
@visibleForTesting
({String? group, Json cap}) splitEditionGroup(Json cap) {
  final titulo = (cap['titulo'] as String?) ?? '';
  final i = titulo.lastIndexOf(' • ');
  if (i <= 0) return (group: null, cap: cap);
  return (
    group: titulo.substring(0, i),
    cap: {...cap, 'titulo': titulo.substring(i + 3)},
  );
}

/// Se a edição está em [pasta] ou em uma pasta dentro dela.
@visibleForTesting
bool inEditionGroup(Json cap, String pasta) {
  final grupo = splitEditionGroup(cap).group;
  return grupo == pasta || (grupo?.startsWith('$pasta • ') ?? false);
}

enum _Tab { edicoes, opinioes }

/// Página da saga: ler, guardar, avaliar, seguir, indicar e escolher a edição.
class SagaDetailPage extends StatefulWidget {
  const SagaDetailPage({super.key, required this.saga, this.pasta});

  final Json saga;

  /// Começa mostrando só as edições desta pasta da saga.
  final String? pasta;

  @override
  State<SagaDetailPage> createState() => _SagaDetailPageState();
}

class _SagaDetailPageState extends State<SagaDetailPage> {
  final _client = Supabase.instance.client;
  final _reader = ComicReaderService();
  final _scroll = ScrollController();

  /// O botão principal saiu da tela, no celular.
  final _pastHeader = ValueNotifier(false);

  late Json _saga = Json.from(widget.saga);
  List<Json>? _caps;
  bool _failed = false;
  Map<String, Json> _historico = {};
  List<Json> _reviews = const [];
  Map<String, int> _reviewLikes = {};
  Set<String> _reviewLikedByMe = {};

  final _downloading = <String, double>{};
  Set<String> _downloaded = {};

  /// Total de edições na fila de "Baixar todas"; nulo quando não há fila.
  int? _queueTotal;
  int _queueDone = 0;

  int? _nota;
  bool _queroLer = false;
  bool _segue = false;
  String _resenha = '';
  List<String> _climas = const [];
  bool _isAdmin = false;

  _Tab _tab = _Tab.edicoes;
  bool _desc = false;
  bool _soNaoLidas = false;
  late bool _soPasta = widget.pasta != null;
  bool _sinopseInteira = false;

  String get _sagaId => _saga['id'] as String;
  String get _titulo => (_saga['titulo'] as String?) ?? 'Saga';
  String get _uid => _client.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final width = MediaQuery.sizeOf(context).width;
      _pastHeader.value = width < wideLayoutWidth && _scroll.offset > 300;
    });
    _refresh();
    _loadPersonal();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _pastHeader.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    unawaited(_loadSaga());
    unawaited(_loadReviews());
    try {
      final caps = await LibraryService.fetchAll(
        (from, to) => _client
            .from('capitulos')
            .select()
            .eq('saga_id', _sagaId)
            .order('numero', ascending: true)
            .order('id')
            .range(from, to),
      );
      await _loadHistorico();
      if (!mounted) return;
      setState(() {
        _caps = caps;
        _failed = false;
      });
      await _loadDownloaded();
    } catch (_) {
      if (mounted) setState(() => _failed = _caps == null);
    }
  }

  /// Editora e dados que a tela anterior pode não ter carregado.
  Future<void> _loadSaga() async {
    try {
      final row = await _client
          .from('sagas')
          .select('*, personagens(editoras(nome, tipo))')
          .eq('id', _sagaId)
          .maybeSingle();
      if (row != null && mounted) setState(() => _saga = {..._saga, ...row});
    } catch (_) {
      // A página funciona com os dados que já tinha.
    }
  }

  Future<void> _loadPersonal() async {
    if (_uid.isEmpty) return;
    try {
      final (perfil, avaliacao, seguida) = await (
        _client.from('perfis').select('is_admin').eq('id', _uid).maybeSingle(),
        _client
            .from('avaliacoes')
            .select()
            .eq('usuario_id', _uid)
            .eq('saga_id', _sagaId)
            .maybeSingle(),
        _client
            .from('sagas_seguidas')
            .select('saga_id')
            .eq('usuario_id', _uid)
            .eq('saga_id', _sagaId)
            .maybeSingle(),
      ).wait;
      if (!mounted) return;
      setState(() {
        _isAdmin = perfil?['is_admin'] == true;
        _segue = seguida != null;
        _nota = (avaliacao?['nota'] as num?)?.toInt();
        _queroLer = avaliacao?['favorito'] == true;
        _resenha = (avaliacao?['resenha'] as String?) ?? '';
        _climas = moodsOf(avaliacao?['climas']);
      });
    } catch (_) {
      // Sem rede, os botões ficam no estado inicial.
    }
  }

  Future<void> _loadHistorico() async {
    if (_uid.isEmpty) return;
    await ComicReaderService.syncProgress();
    final rows = await LibraryService.fetchAll(
      (from, to) => _client
          .from('historico_leitura')
          .select(
            'capitulo_id, pagina_atual, concluido, atualizado_em, '
            'capitulos!inner(saga_id)',
          )
          .eq('usuario_id', _uid)
          .eq('capitulos.saga_id', _sagaId)
          .order('capitulo_id')
          .range(from, to),
    );
    if (!mounted) return;
    setState(
      () => _historico = {for (final r in rows) r['capitulo_id'] as String: r},
    );
  }

  Future<void> _loadDownloaded() async {
    if (kIsWeb) return;
    final entries = await _reader.listOfflineComics();
    if (!mounted) return;
    setState(() => _downloaded = entries.map((e) => e.capituloId).toSet());
  }

  Future<void> _loadReviews() async {
    try {
      final (rows, likes) = await (
        _client
            .from('avaliacoes')
            .select(
              'usuario_id, nota, resenha, climas, atualizado_em, '
              'perfis(nome, avatar_url)',
            )
            .eq('saga_id', _sagaId)
            .order('atualizado_em', ascending: false)
            .limit(100),
        _client
            .from('avaliacoes_curtidas')
            .select('usuario_id, avaliacao_usuario_id')
            .eq('saga_id', _sagaId),
      ).wait;
      if (!mounted) return;
      final counts = <String, int>{};
      for (final l in likes) {
        final autor = l['avaliacao_usuario_id'] as String;
        counts[autor] = (counts[autor] ?? 0) + 1;
      }
      setState(() {
        _reviews = rows
            .where(
              (r) =>
                  ((r['resenha'] as String?) ?? '').trim().isNotEmpty ||
                  moodsOf(r['climas']).isNotEmpty,
            )
            .toList();
        _reviewLikes = counts;
        _reviewLikedByMe = likes
            .where((l) => l['usuario_id'] == _uid)
            .map((l) => l['avaliacao_usuario_id'] as String)
            .toSet();
      });
    } catch (_) {
      // As opiniões são complemento: a lista de edições segue funcionando.
    }
  }

  /// Aplica a mudança na tela e a desfaz se o servidor recusar.
  Future<bool> _change({
    required VoidCallback apply,
    required VoidCallback revert,
    required Future<void> Function() save,
  }) async {
    if (_uid.isEmpty) return false;
    setState(apply);
    try {
      await save();
      return true;
    } catch (_) {
      if (mounted) {
        setState(revert);
        showMessage(context, 'Não deu para salvar. Tente de novo.');
      }
      return false;
    }
  }

  Future<bool> _saveAvaliacao({
    required int? nota,
    required bool queroLer,
    required String resenha,
    required List<String> climas,
  }) {
    final antes = (
      nota: _nota,
      queroLer: _queroLer,
      resenha: _resenha,
      climas: _climas,
    );
    return _change(
      apply: () {
        _nota = nota;
        _queroLer = queroLer;
        _resenha = resenha;
        _climas = climas;
      },
      revert: () {
        _nota = antes.nota;
        _queroLer = antes.queroLer;
        _resenha = antes.resenha;
        _climas = antes.climas;
      },
      save: () => _client.from('avaliacoes').upsert({
        'usuario_id': _uid,
        'saga_id': _sagaId,
        'nota': nota,
        'favorito': queroLer,
        'resenha': resenha,
        'climas': climas,
        'atualizado_em': DateTime.now().toUtc().toIso8601String(),
      }),
    );
  }

  Future<void> _toggleQueroLer() async {
    final next = !_queroLer;
    final ok = await _saveAvaliacao(
      nota: _nota,
      queroLer: next,
      resenha: _resenha,
      climas: _climas,
    );
    if (ok && mounted) {
      showMessage(
        context,
        next ? 'Guardada em Quero ler, na Biblioteca.' : 'Tirada de Quero ler.',
      );
    }
  }

  Future<void> _toggleSeguir() async {
    final next = !_segue;
    final ok = await _change(
      apply: () => _segue = next,
      revert: () => _segue = !next,
      save: () => next
          ? _client.from('sagas_seguidas').upsert({
              'usuario_id': _uid,
              'saga_id': _sagaId,
            })
          : _client
                .from('sagas_seguidas')
                .delete()
                .eq('usuario_id', _uid)
                .eq('saga_id', _sagaId),
    );
    if (ok && mounted) {
      showMessage(
        context,
        next
            ? 'Edições novas desta saga vão aparecer nos seus avisos.'
            : 'Você deixou de seguir esta saga.',
      );
    }
  }

  Future<void> _avaliar() async {
    final result = await showSagaReviewSheet(
      context,
      nota: _nota,
      resenha: _resenha,
      climas: _climas,
    );
    if (result == null) return;
    final ok = await _saveAvaliacao(
      nota: result.nota,
      queroLer: _queroLer,
      resenha: result.resenha,
      climas: result.climas,
    );
    if (!ok) return;
    var message = 'Opinião salva.';
    if (result.publicar) {
      try {
        await _client.from('feed_posts').insert({
          'usuario_id': _uid,
          'tipo': 'resenha',
          'texto': reviewPostText(result),
          'saga_id': _sagaId,
        });
        message = 'Opinião salva e publicada no Feed.';
      } catch (_) {
        message = 'Opinião salva, mas não deu para publicar no Feed.';
      }
    }
    if (mounted) showMessage(context, message);
    await _loadReviews();
  }

  Future<void> _toggleReviewLike(String autor) async {
    final curtia = _reviewLikedByMe.contains(autor);
    void set(bool curtir) {
      curtir ? _reviewLikedByMe.add(autor) : _reviewLikedByMe.remove(autor);
      _reviewLikes[autor] = (_reviewLikes[autor] ?? 0) + (curtir ? 1 : -1);
    }

    await _change(
      apply: () => set(!curtia),
      revert: () => set(curtia),
      save: () => curtia
          ? _client
                .from('avaliacoes_curtidas')
                .delete()
                .eq('usuario_id', _uid)
                .eq('avaliacao_usuario_id', autor)
                .eq('saga_id', _sagaId)
          : _client.from('avaliacoes_curtidas').insert({
              'usuario_id': _uid,
              'avaliacao_usuario_id': autor,
              'saga_id': _sagaId,
            }),
    );
  }

  bool _lida(Json cap) => _historico[cap['id']]?['concluido'] == true;

  /// Marca como lidas só as que faltam, para não mudar a data das antigas.
  Future<void> _markRead(List<Json> caps) async {
    final novas = caps.where((c) => !_lida(c)).toList();
    if (novas.isEmpty) return;
    final antes = _historico;
    final agora = DateTime.now().toUtc().toIso8601String();
    final ok = await _change(
      apply: () => _historico = {
        ..._historico,
        for (final c in novas)
          c['id'] as String: {
            ...?_historico[c['id']],
            'capitulo_id': c['id'],
            'concluido': true,
            'atualizado_em': agora,
          },
      },
      revert: () => _historico = antes,
      save: () => _client.from('historico_leitura').upsert([
        for (final c in novas)
          {
            'usuario_id': _uid,
            'capitulo_id': c['id'],
            'concluido': true,
            'atualizado_em': agora,
          },
      ], onConflict: 'usuario_id,capitulo_id'),
    );
    if (ok && mounted) {
      showMessage(
        context,
        novas.length == 1
            ? 'Edição marcada como lida.'
            : '${novas.length} edições marcadas como lidas.',
      );
    }
  }

  Future<void> _markUnread(Json cap) async {
    final antes = _historico;
    final ok = await _change(
      apply: () => _historico = {..._historico}..remove(cap['id']),
      revert: () => _historico = antes,
      save: () => _client
          .from('historico_leitura')
          .delete()
          .eq('usuario_id', _uid)
          .eq('capitulo_id', cap['id'] as String),
    );
    if (ok && mounted) showMessage(context, 'Edição marcada como não lida.');
  }

  void _showEditionOptions(Json cap) {
    final caps = _caps!;
    final i = caps.indexOf(cap);
    final lida = _lida(cap);
    final label = editionLabel(cap);
    showActionSheet(
      context,
      title: label,
      actions: [
        (
          icon: lida ? Icons.remove_done_rounded : Icons.check_rounded,
          label: lida ? 'Marcar como não lida' : 'Marcar como lida',
          detail: null,
          onTap: () => lida ? _markUnread(cap) : _markRead([cap]),
        ),
        if (i > 0 && caps.take(i + 1).any((c) => !_lida(c)))
          (
            icon: Icons.done_all_rounded,
            label: 'Marcar até a ${label.toLowerCase()} como lidas',
            detail: null,
            onTap: () => _markRead(caps.take(i + 1).toList()),
          ),
        (
          icon: Icons.forum_outlined,
          label: 'Comentários da edição',
          detail: null,
          onTap: () => showChapterCommentsSheet(
            context,
            capituloId: cap['id'] as String,
            capituloTitulo: label,
            allowSpoilers: lida,
          ),
        ),
        (
          icon: Icons.send_rounded,
          label: 'Indicar no chat',
          detail: null,
          onTap: () => showShareToChatSheet(
            context,
            sagaId: _sagaId,
            capituloId: cap['id'] as String,
          ),
        ),
      ],
    );
  }

  Future<bool> _download(Json cap) async {
    final id = cap['id'] as String;
    final fileId = (cap['drive_file_id'] as String?) ?? '';
    if (fileId.isEmpty || _downloading.containsKey(id)) return false;
    setState(() => _downloading[id] = 0);
    try {
      await _reader.downloadChapter(
        capituloId: id,
        driveFileId: fileId,
        expectedBytes: (cap['tamanho_bytes'] as num?)?.toInt(),
        onProgress: (p) {
          if (mounted) setState(() => _downloading[id] = p);
        },
      );
      await _reader.rememberOffline({
        ...cap,
        'sagas': {'titulo': _titulo, 'capa_drive_id': _saga['capa_drive_id']},
      });
      if (mounted) setState(() => _downloaded = {..._downloaded, id});
      return true;
    } catch (_) {
      if (mounted) {
        showMessage(
          context,
          'Não deu para baixar a ${editionLabel(cap).toLowerCase()}. '
          'Tente de novo.',
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _downloading.remove(id));
    }
  }

  Future<void> _downloadAll() async {
    final fila = _caps!.where((c) => !_downloaded.contains(c['id'])).toList();
    final bytes = fila.fold<num>(
      0,
      (sum, c) => sum + ((c['tamanho_bytes'] as num?) ?? 0),
    );
    final ok = await confirmAction(
      context,
      title: fila.length == 1
          ? 'Baixar 1 edição?'
          : 'Baixar ${fila.length} edições?',
      message: bytes > 0
          ? 'Elas ocupam ${sizeLabel(bytes)} neste aparelho e ficam '
                'disponíveis sem internet.'
          : 'Elas ficam disponíveis sem internet.',
      confirmLabel: 'Baixar',
    );
    if (!ok || !mounted) return;
    setState(() {
      _queueTotal = fila.length;
      _queueDone = 0;
    });
    for (final cap in fila) {
      if (!await _download(cap)) break;
      if (!mounted || _queueTotal == null) break;
      setState(() => _queueDone++);
    }
    if (mounted) setState(() => _queueTotal = null);
  }

  Future<void> _deleteDownload(Json cap) async {
    final ok = await confirmAction(
      context,
      title: 'Apagar o download?',
      message:
          'A ${editionLabel(cap).toLowerCase()} sai deste aparelho. Seu '
          'progresso continua salvo.',
      confirmLabel: 'Apagar',
    );
    if (!ok) return;
    await _reader.deleteOfflineComic(cap['id'] as String);
    await _loadDownloaded();
  }

  Future<void> _read(Json cap) async {
    final caps = _caps!;
    final i = caps.indexWhere((c) => c['id'] == cap['id']);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderPage(
          capitulo: caps[i],
          nextCapitulo: i + 1 < caps.length ? caps[i + 1] : null,
        ),
      ),
    );
    try {
      await _loadHistorico();
    } catch (_) {
      // Sem rede ao voltar: o progresso aparece na próxima atualização.
    }
    await _loadDownloaded();
  }

  /// A edição para abrir agora, pela mesma regra de "Continuar lendo".
  SagaProgress? get _progress {
    final caps = _caps;
    if (caps == null || _historico.isEmpty) return null;
    final porId = {for (final c in caps) c['id']: c};
    final historico = [
      for (final h in _historico.values)
        if (porId[h['capitulo_id']] case final cap?)
          {
            ...h,
            'capitulos': {...cap, 'sagas': _saga},
          },
    ];
    num numero(Json h) => ((h['capitulos'] as Map)['numero'] as num?) ?? 0;
    historico.sort((a, b) {
      final data = ((b['atualizado_em'] as String?) ?? '').compareTo(
        (a['atualizado_em'] as String?) ?? '',
      );
      return data != 0 ? data : numero(b).compareTo(numero(a));
    });
    return buildProgress(historico, caps).firstOrNull;
  }

  Future<void> _showEditMetadataDialog() async {
    final autorCtrl = TextEditingController(
      text: (_saga['autor'] as String?) ?? '',
    );
    final sinopseCtrl = TextEditingController(
      text: (_saga['sinopse'] as String?) ?? '',
    );
    final tagsCtrl = TextEditingController(
      text: ((_saga['tags'] as List<dynamic>?) ?? const []).join(', '),
    );
    var saving = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Editar dados da saga'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: autorCtrl,
                  decoration: const InputDecoration(labelText: 'Autor(es)'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: sinopseCtrl,
                  decoration: const InputDecoration(labelText: 'Sinopse'),
                  maxLines: 4,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: tagsCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Tags (separadas por vírgula)',
                    hintText: 'acao, cyberpunk, batman',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      setDialogState(() => saving = true);
                      final parsedTags = tagsCtrl.text
                          .split(',')
                          .map((t) => t.trim())
                          .where((t) => t.isNotEmpty)
                          .toList();
                      try {
                        await _client
                            .from('sagas')
                            .update({
                              'autor': autorCtrl.text.trim().isEmpty
                                  ? null
                                  : autorCtrl.text.trim(),
                              'sinopse': sinopseCtrl.text.trim().isEmpty
                                  ? null
                                  : sinopseCtrl.text.trim(),
                              'tags': parsedTags,
                            })
                            .eq('id', _sagaId);
                        if (mounted) {
                          setState(() {
                            _saga['autor'] = autorCtrl.text.trim();
                            _saga['sinopse'] = sinopseCtrl.text.trim();
                            _saga['tags'] = parsedTags;
                          });
                        }
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (_) {
                        setDialogState(() => saving = false);
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Não deu para salvar. Tente de novo.',
                              ),
                            ),
                          );
                        }
                      }
                    },
              child: Text(saving ? 'Salvando...' : 'Salvar'),
            ),
          ],
        ),
      ),
    );
    autorCtrl.dispose();
    sinopseCtrl.dispose();
    tagsCtrl.dispose();
    if (saved == true && mounted) {
      showMessage(context, 'Dados da saga atualizados.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWideLayout(context);
    final caps = _caps;
    final progress = _progress;
    final alvo = caps == null || caps.isEmpty
        ? null
        : progress == null || progress.concluida
        ? caps.first
        : progress.atual!;
    final cta = alvo == null
        ? ''
        : startReadingLabel(
            numero: alvo['numero'],
            single: caps!.length == 1,
            hasStarted: progress != null,
            inProgress: progress?.pagina != null,
            readAll: progress?.concluida ?? false,
          );

    return Scaffold(
      appBar: AppBar(
        title: ValueListenableBuilder(
          valueListenable: _pastHeader,
          builder: (_, past, child) => AnimatedOpacity(
            opacity: past ? 1 : 0,
            duration: const Duration(milliseconds: 150),
            child: ExcludeSemantics(excluding: !past, child: child),
          ),
          child: Text(_titulo),
        ),
        actions: [
          if (_isAdmin)
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Editar dados da saga',
              onPressed: _showEditMetadataDialog,
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: wide
            ? Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1200),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 5,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(40, 8, 28, 40),
                          child: _header(alvo, cta, progress),
                        ),
                      ),
                      Expanded(
                        flex: 7,
                        child: CustomScrollView(
                          slivers: _content(
                            alvo,
                            const EdgeInsets.only(left: 28, right: 40),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : RefreshIndicator(
                onRefresh: _refresh,
                child: CustomScrollView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                      sliver: SliverToBoxAdapter(
                        child: _header(alvo, cta, progress),
                      ),
                    ),
                    ..._content(
                      alvo,
                      const EdgeInsets.symmetric(horizontal: 20),
                    ),
                  ],
                ),
              ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: alvo == null || _tab != _Tab.edicoes
          ? null
          : ValueListenableBuilder(
              valueListenable: _pastHeader,
              builder: (_, past, child) => past ? child! : const SizedBox(),
              child: FloatingActionButton.extended(
                heroTag: null,
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Colors.white,
                onPressed: () => _read(alvo),
                label: Text(
                  cta,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
    );
  }

  Widget _header(Json? alvo, String cta, SagaProgress? progress) {
    final caps = _caps;
    final autor = ((_saga['autor'] as String?) ?? '').trim();
    final sinopse = ((_saga['sinopse'] as String?) ?? '').trim();
    final tags = ((_saga['tags'] as List<dynamic>?) ?? const [])
        .map((t) => '$t'.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    final editora = (_saga['personagens'] as Map?)?['editoras'] as Map?;
    final origem = [
      ?editora?['nome'] as String?,
      if (editora != null) editora['tipo'] == 'manga' ? 'Mangá' : 'HQ',
    ].join(', ');
    final single = caps?.length == 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Hero(
              tag: 'saga_cover_$_sagaId',
              child: SagaCover(
                saga: _saga,
                width: 132,
                radius: 14,
                chapterFileId: caps?.firstOrNull?['drive_file_id'] as String?,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 198),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _titulo,
                          style: Theme.of(context).textTheme.headlineMedium
                              ?.copyWith(height: 1.15),
                        ),
                        const SizedBox(height: 8),
                        if (autor.isNotEmpty)
                          Text(autor, style: const TextStyle(fontSize: 15)),
                        if (origem.isNotEmpty)
                          Text(
                            origem,
                            style: const TextStyle(
                              fontSize: 14,
                              color: AppTheme.textMuted,
                            ),
                          ),
                      ],
                    ),
                    if (caps != null && caps.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: single
                            ? Text(
                                [
                                  'Edição única',
                                  if (caps.first['tamanho_bytes']
                                      case final num b when b > 0)
                                    sizeLabel(b),
                                ].join(', '),
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: AppTheme.textMuted,
                                ),
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${progress?.lidas ?? 0} de '
                                    '${caps.length} lidas',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  ThinProgress(
                                    (progress?.lidas ?? 0) / caps.length,
                                  ),
                                ],
                              ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: alvo == null ? null : () => _read(alvo),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: Text(
            alvo == null
                ? (caps == null && !_failed ? 'Carregando' : 'Sem edições')
                : cta,
            style: const TextStyle(fontSize: 16),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Action(
              icon: _queroLer
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
              label: _queroLer ? 'Guardada' : 'Quero ler',
              selected: _queroLer,
              onTap: _toggleQueroLer,
            ),
            _Action(
              icon: _nota == null
                  ? Icons.favorite_border_rounded
                  : Icons.favorite_rounded,
              label: ratingLabel(_nota) ?? 'Avaliar',
              selected: _nota != null,
              onTap: _avaliar,
            ),
            _Action(
              icon: _segue
                  ? Icons.notifications_rounded
                  : Icons.notifications_none_rounded,
              label: _segue ? 'Seguindo' : 'Seguir',
              selected: _segue,
              onTap: _toggleSeguir,
            ),
            _Action(
              icon: Icons.send_outlined,
              label: 'Indicar',
              onTap: () => showShareToChatSheet(context, sagaId: _sagaId),
            ),
          ],
        ),
        if (sinopse.isNotEmpty) ...[
          const SizedBox(height: 14),
          _Synopsis(
            text: sinopse,
            expanded: _sinopseInteira,
            onToggle: () => setState(() => _sinopseInteira = !_sinopseInteira),
          ),
        ],
        if (tags.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in tags)
                OutlinedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => TagSagasPage(tag: t),
                    ),
                  ),
                  style: secondaryButtonStyle.copyWith(
                    minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
                    padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 14),
                    ),
                    shape: const WidgetStatePropertyAll(StadiumBorder()),
                    textStyle: const WidgetStatePropertyAll(
                      TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                  ),
                  child: Text(t),
                ),
            ],
          ),
        ],
        const SizedBox(height: 14),
      ],
    );
  }

  List<Widget> _content(Json? alvo, EdgeInsets margin) {
    final caps = _caps;
    Widget box(Widget child) => SliverPadding(
      padding: margin,
      sliver: SliverToBoxAdapter(child: child),
    );
    if (caps == null) {
      return [
        SliverToBoxAdapter(
          child: _failed
              ? MessageState.error(
                  onRetry: () {
                    setState(() => _failed = false);
                    _refresh();
                    _loadPersonal();
                  },
                )
              : const Padding(
                  padding: EdgeInsets.all(48),
                  child: Center(child: CircularProgressIndicator()),
                ),
        ),
      ];
    }
    const end = SliverToBoxAdapter(child: SizedBox(height: 96));
    // Com uma edição só não há lista para escolher.
    if (caps.length == 1) {
      return [
        if (!kIsWeb) box(_singleDownload(caps.first)),
        box(_missing),
        box(
          Padding(
            padding: const EdgeInsets.only(top: 20),
            child: Text(
              'Opiniões do clube',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ),
        box(_opinions()),
        end,
      ];
    }

    return [
      box(
        DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppTheme.borderHairline)),
          ),
          child: Row(
            children: [
              _tabButton(_Tab.edicoes, 'Edições', caps.length),
              const SizedBox(width: 24),
              _tabButton(_Tab.opinioes, 'Opiniões', _reviews.length),
            ],
          ),
        ),
      ),
      if (_tab == _Tab.opinioes)
        box(_opinions())
      else ...[
        box(_listControls(caps)),
        _editions(caps, alvo, margin),
        box(_missing),
      ],
      end,
    ];
  }

  Widget _tabButton(_Tab tab, String label, int count) {
    final on = _tab == tab;
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        onTap: () => setState(() => _tab = tab),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 3,
                color: on ? AppTheme.textPrimary : Colors.transparent,
              ),
            ),
          ),
          child: Text.rich(
            TextSpan(
              text: label,
              children: [
                TextSpan(
                  text: ' $count',
                  style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textMuted,
                  ),
                ),
              ],
            ),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: on ? AppTheme.textPrimary : AppTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }

  Widget _listControls(List<Json> caps) {
    final todas = caps.every((c) => _downloaded.contains(c['id']));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TextButton.icon(
            onPressed: () => setState(() => _desc = !_desc),
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.textPrimary,
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.only(right: 12),
            ),
            icon: const Icon(Icons.swap_vert_rounded, size: 20),
            label: Text(_desc ? 'Mais novas' : 'Mais antigas'),
          ),
          if (widget.pasta case final pasta?)
            _SmallPill(
              label: 'Só $pasta',
              selected: _soPasta,
              onTap: () => setState(() => _soPasta = !_soPasta),
            ),
          _SmallPill(
            label: 'Não lidas',
            selected: _soNaoLidas,
            onTap: () => setState(() => _soNaoLidas = !_soNaoLidas),
          ),
          if (!kIsWeb && !todas)
            _SmallPill(
              icon: _queueTotal == null
                  ? Icons.download_rounded
                  : Icons.close_rounded,
              label: _queueTotal == null
                  ? 'Baixar todas'
                  : 'Parar, $_queueDone de $_queueTotal',
              onTap: _queueTotal == null
                  ? _downloadAll
                  : () => setState(() => _queueTotal = null),
            ),
        ],
      ),
    );
  }

  Widget _singleDownload(Json cap) {
    final id = cap['id'] as String;
    final progresso = _downloading[id];
    final baixada = _downloaded.contains(id);
    return OutlinedButton.icon(
      onPressed: progresso != null
          ? null
          : () => baixada ? _deleteDownload(cap) : _download(cap),
      style: secondaryButtonStyle.copyWith(
        minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
      ),
      icon: Icon(
        baixada ? Icons.delete_outline_rounded : Icons.download_rounded,
        size: 20,
      ),
      label: Text(
        progresso != null
            ? 'Baixando, ${(progresso * 100).round()}%'
            : baixada
            ? 'Apagar deste aparelho'
            : 'Baixar para ler sem internet',
      ),
    );
  }

  Widget get _missing => RequestEditionPrompt(
    'Falta alguma edição desta saga?',
    titulo: _titulo,
    padding: const EdgeInsets.only(top: 28),
  );

  Widget _editions(List<Json> caps, Json? alvo, EdgeInsets margin) {
    var lista = _soNaoLidas ? caps.where((c) => !_lida(c)).toList() : caps;
    if (_soPasta) {
      lista = lista.where((c) => inEditionGroup(c, widget.pasta!)).toList();
    }
    if (_desc) lista = lista.reversed.toList();
    if (lista.isEmpty) {
      return SliverPadding(
        padding: margin,
        sliver: SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              caps.isEmpty
                  ? 'Esta saga ainda não tem edições.'
                  : _soPasta && !_soNaoLidas
                  ? 'Esta pasta não está mais na saga.'
                  : 'Você já leu todas as edições.',
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 15),
            ),
          ),
        ),
      );
    }
    final itens = lista.map(splitEditionGroup).toList();
    return SliverPadding(
      // O destaque da edição atual passa um pouco da margem do texto.
      padding: margin.copyWith(
        left: margin.left - 10,
        right: margin.right - 12,
      ),
      sliver: SliverList.builder(
        itemCount: lista.length,
        itemBuilder: (context, i) {
          final grupo = itens[i].group;
          final tile = _EditionTile(
            cap: itens[i].cap,
            lida: _lida(lista[i]),
            atual: lista[i]['id'] == alvo?['id'] && _historico.isNotEmpty,
            pagina: (_historico[lista[i]['id']]?['pagina_atual'] as num?)
                ?.toInt(),
            download: _downloading[lista[i]['id']],
            baixada: _downloaded.contains(lista[i]['id']),
            onRead: () => _read(lista[i]),
            onOptions: () => _showEditionOptions(lista[i]),
            onDownload: kIsWeb
                ? null
                : () => _downloaded.contains(lista[i]['id'])
                      ? _deleteDownload(lista[i])
                      : _download(lista[i]),
          );
          if (grupo == null || (i > 0 && itens[i - 1].group == grupo)) {
            return tile;
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(10, i == 0 ? 4 : 20, 10, 6),
                child: Text(
                  grupo,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              tile,
            ],
          );
        },
      ),
    );
  }

  Widget _opinions() {
    final temOpiniao =
        _nota != null || _resenha.isNotEmpty || _climas.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.surfaceCard,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Sua opinião',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                switch (ratingLabel(_nota)) {
                  final nota? => 'Você marcou $nota.',
                  _ when temOpiniao => 'Você já escreveu sobre esta saga.',
                  _ => 'Conte ao clube o que achou, em poucas linhas.',
                },
                style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: _avaliar,
                style: secondaryButtonStyle,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(
                  temOpiniao ? 'Mudar sua opinião' : 'Avaliar ou escrever',
                ),
              ),
            ],
          ),
        ),
        if (_reviews.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text(
              'Ninguém escreveu sobre esta saga ainda.',
              style: TextStyle(fontSize: 15, color: AppTheme.textMuted),
            ),
          ),
        for (final r in _reviews)
          _ReviewTile(
            review: r,
            isMine: r['usuario_id'] == _uid,
            likes: _reviewLikes[r['usuario_id']] ?? 0,
            liked: _reviewLikedByMe.contains(r['usuario_id']),
            onLike: () => _toggleReviewLike(r['usuario_id'] as String),
          ),
      ],
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 25),
                const SizedBox(height: 5),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Três linhas da sinopse; "Ler mais" só aparece quando há mais texto.
class _Synopsis extends StatelessWidget {
  const _Synopsis({
    required this.text,
    required this.expanded,
    required this.onToggle,
  });

  final String text;
  final bool expanded;
  final VoidCallback onToggle;

  static const _style = TextStyle(
    fontSize: 15,
    height: 1.45,
    color: Color(0xFFD5D9E4),
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: DefaultTextStyle.of(context).style.merge(_style),
          ),
          maxLines: 3,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: box.maxWidth);
        final cortada = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text,
              style: _style,
              maxLines: expanded ? null : 3,
              overflow: expanded ? null : TextOverflow.ellipsis,
            ),
            if (cortada)
              TextButton(
                onPressed: onToggle,
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.textPrimary,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 44),
                ),
                child: Text(expanded ? 'Mostrar menos' : 'Ler mais'),
              ),
          ],
        );
      },
    );
  }
}

class _SmallPill extends StatelessWidget {
  const _SmallPill({
    required this.label,
    required this.onTap,
    this.icon,
    this.selected,
  });

  final String label;
  final IconData? icon;
  final bool? selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final on = selected ?? false;
    final color = on ? AppTheme.bgInk : AppTheme.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: on ? AppTheme.textPrimary : AppTheme.surfaceElevated,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditionTile extends StatelessWidget {
  const _EditionTile({
    required this.cap,
    required this.lida,
    required this.atual,
    required this.pagina,
    required this.download,
    required this.baixada,
    required this.onRead,
    required this.onOptions,
    required this.onDownload,
  });

  final Json cap;
  final bool lida;
  final bool atual;
  final int? pagina;

  /// Quanto já baixou, de 0 a 1; nulo quando não está baixando.
  final double? download;
  final bool baixada;
  final VoidCallback onRead;
  final VoidCallback onOptions;
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context) {
    final label = editionLabel(cap);
    final titulo = cap['numero'] == null ? null : editionTitle(cap);
    final bytes = (cap['tamanho_bytes'] as num?) ?? 0;
    final detalhe = lida
        ? 'Lida'
        : pagina != null
        ? 'Página $pagina'
        : bytes > 0
        ? sizeLabel(bytes)
        : '';
    return Material(
      color: atual ? AppTheme.surfaceElevated : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onRead,
        onLongPress: onOptions,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
          child: Row(
            children: [
              Opacity(
                opacity: lida ? 0.55 : 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: SizedBox(
                    width: 48,
                    height: 72,
                    child: ChapterCover(
                      driveFileId: (cap['drive_file_id'] as String?) ?? '',
                      numero: cap['numero'],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (titulo != null)
                      Text(
                        titulo,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, height: 1.35),
                      ),
                    if (detalhe.isNotEmpty)
                      Row(
                        children: [
                          if (lida) ...[
                            const Icon(
                              Icons.check_rounded,
                              size: 15,
                              color: AppTheme.textMuted,
                            ),
                            const SizedBox(width: 5),
                          ],
                          Text(
                            detalhe,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              if (onDownload != null) _downloadButton(label),
              IconButton(
                tooltip: 'Opções da ${label.toLowerCase()}',
                icon: const Icon(Icons.more_vert_rounded, size: 20),
                color: AppTheme.textMuted,
                onPressed: onOptions,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _downloadButton(String label) {
    if (download case final p?) {
      return SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              value: p > 0 ? p : null,
              strokeWidth: 2.5,
              color: AppTheme.textPrimary,
              semanticsLabel: 'Baixando a ${label.toLowerCase()}',
            ),
          ),
        ),
      );
    }
    return IconButton(
      tooltip: baixada
          ? 'Apagar deste aparelho a ${label.toLowerCase()}'
          : 'Baixar a ${label.toLowerCase()}',
      onPressed: onDownload,
      color: AppTheme.textMuted,
      icon: baixada
          ? const CircleAvatar(
              radius: 13,
              backgroundColor: AppTheme.textPrimary,
              child: Icon(
                Icons.smartphone_rounded,
                size: 16,
                color: AppTheme.bgInk,
              ),
            )
          : const Icon(Icons.download_rounded, size: 20),
    );
  }
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({
    required this.review,
    required this.isMine,
    required this.likes,
    required this.liked,
    required this.onLike,
  });

  final Json review;
  final bool isMine;
  final int likes;
  final bool liked;
  final VoidCallback onLike;

  @override
  Widget build(BuildContext context) {
    final perfil = review['perfis'] as Map?;
    final nome = (perfil?['nome'] as String?) ?? 'Membro';
    final texto = ((review['resenha'] as String?) ?? '').trim();
    final climas = moodsOf(review['climas']);
    return Container(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.borderHairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PublicProfilePage(
                  userId: review['usuario_id'] as String,
                  initialName: nome,
                ),
              ),
            ),
            child: Row(
              children: [
                UserAvatar(
                  name: nome,
                  avatarUrl: perfil?['avatar_url'] as String?,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isMine ? 'Você' : nome,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        [
                          ?ratingLabel((review['nota'] as num?)?.toInt()),
                          relativeDay(review['atualizado_em'] as String?),
                        ].join(', '),
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (texto.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(texto, style: const TextStyle(fontSize: 15, height: 1.45)),
          ],
          if (climas.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              climas.join(', '),
              style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
            ),
          ],
          LikeButton(
            count: likes,
            liked: liked,
            label: 'Curtir a opinião de $nome',
            onTap: onLike,
          ),
        ],
      ),
    );
  }
}
