import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/chapter_cover.dart';
import '../../../shared/widgets/smart_cover.dart';
import '../../reader/data/comic_reader_service.dart';
import '../../reader/presentation/chapter_comments_sheet.dart';
import '../../reader/presentation/reader_page.dart';

/// Detalhes da saga: sinopse, reações/favorito e lista de capítulos com marcador de leitura.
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
  return hasStarted ? 'Continuar Cap. #$numero' : 'Começar a ler (Cap. #$numero)';
}

class SagaDetailPage extends StatefulWidget {
  const SagaDetailPage({
    super.key,
    required this.saga,
  });

  final Map<String, dynamic> saga;

  @override
  State<SagaDetailPage> createState() => _SagaDetailPageState();
}

class _SagaDetailPageState extends State<SagaDetailPage> {
  final _client = Supabase.instance.client;
  final _readerService = ComicReaderService();
  late Map<String, dynamic> _saga;
  late Future<List<Map<String, dynamic>>> _capitulosFuture;
  Map<String, Map<String, dynamic>> _historico = {};
  final Map<String, double> _downloadProgress = {};
  final Set<String> _downloadedIds = {};
  bool _downloadingAll = false;
  int? _nota;
  bool _favorito = false;
  bool _followingSaga = false;
  String _resenha = '';
  List<String> _climas = const [];
  Map<String, int> _reviewLikeCounts = {};
  Set<String> _reviewLikedByMe = {};
  late Future<List<Map<String, dynamic>>> _reviewsFuture;
  bool _isAdmin = false;

  String get _sagaId => _saga['id'] as String;

  @override
  void initState() {
    super.initState();
    _saga = Map<String, dynamic>.from(widget.saga);
    _capitulosFuture = _loadCapitulos();
    _loadAvaliacao();
    _loadFollowingSaga();
    _reviewsFuture = _loadReviews();
    _loadAdminStatus();
  }

  Future<void> _loadAdminStatus() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    try {
      final row = await _client
          .from('perfis')
          .select('is_admin')
          .eq('id', userId)
          .maybeSingle();
      if (mounted && row?['is_admin'] == true) {
        setState(() => _isAdmin = true);
      }
    } catch (_) {}
  }

  Future<void> _showShareToGroupSheet() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return;

    final rows = await _client
        .from('chat_membros')
        .select('grupo_id, chat_grupos(id, nome, privado)')
        .eq('usuario_id', uid);
    final groups = (rows as List<dynamic>)
        .map((e) => (e as Map)['chat_grupos'] as Map?)
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        top: false,
        child: groups.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Você ainda não participa de nenhum grupo de chat.',
                  textAlign: TextAlign.center,
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Text(
                      'Indicar "${_saga['titulo']}" em:',
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: groups.length,
                      itemBuilder: (_, i) {
                        final g = groups[i];
                        return ListTile(
                          leading: Icon(
                            g['privado'] == true
                                ? Icons.lock_rounded
                                : Icons.public_rounded,
                          ),
                          title: Text((g['nome'] as String?) ?? 'Grupo'),
                          onTap: () async {
                            Navigator.of(ctx).pop();
                            await _client.from('chat_mensagens').insert({
                              'grupo_id': g['id'],
                              'usuario_id': uid,
                              'saga_id': _sagaId,
                            });
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Saga indicada em "${g['nome']}"!',
                                  ),
                                ),
                              );
                            }
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
      ),
    );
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
          title: const Text('Editar metadados da saga'),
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
                        await _client.from('sagas').update({
                          'autor': autorCtrl.text.trim().isEmpty
                              ? null
                              : autorCtrl.text.trim(),
                          'sinopse': sinopseCtrl.text.trim().isEmpty
                              ? null
                              : sinopseCtrl.text.trim(),
                          'tags': parsedTags,
                        }).eq('id', _sagaId);
                        if (mounted) {
                          setState(() {
                            _saga['autor'] = autorCtrl.text.trim();
                            _saga['sinopse'] = sinopseCtrl.text.trim();
                            _saga['tags'] = parsedTags;
                          });
                        }
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (e) {
                        setDialogState(() => saving = false);
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text('Erro ao salvar: $e')),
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Metadados atualizados!')),
      );
    }
  }

  Future<List<Map<String, dynamic>>> _loadCapitulos() async {
    final rows = await _client
        .from('capitulos')
        .select()
        .eq('saga_id', _sagaId)
        .order('numero', ascending: true);
    final caps = (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    await _loadHistorico(caps.map((c) => c['id'] as String).toList());
    await _loadDownloadedStatus(caps);
    return caps;
  }

  Future<void> _loadDownloadedStatus(List<Map<String, dynamic>> caps) async {
    final downloaded = <String>{};
    for (final c in caps) {
      final id = c['id'] as String;
      if (await _readerService.isDownloadedOffline(id)) {
        downloaded.add(id);
      }
    }
    if (mounted) {
      setState(() {
        _downloadedIds
          ..clear()
          ..addAll(downloaded);
      });
    }
  }

  Future<void> _downloadChapter(Map<String, dynamic> cap) async {
    final id = cap['id'] as String;
    final fileId = (cap['drive_file_id'] as String?) ?? '';
    if (fileId.isEmpty || _downloadProgress.containsKey(id)) return;

    setState(() => _downloadProgress[id] = 0.0);
    try {
      await _readerService.downloadChapter(
        capituloId: id,
        driveFileId: fileId,
        expectedBytes: (cap['tamanho_bytes'] as num?)?.toInt(),
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress[id] = p);
        },
      );
      await _readerService.rememberOffline({
        ...cap,
        'sagas': {'titulo': _saga['titulo']},
      });
      if (mounted) setState(() => _downloadedIds.add(id));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao baixar: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _downloadProgress.remove(id));
    }
  }

  Future<void> _downloadAllChapters(List<Map<String, dynamic>> caps) async {
    if (_downloadingAll) return;
    setState(() => _downloadingAll = true);
    try {
      for (final cap in caps) {
        if (!mounted) break;
        final id = cap['id'] as String?;
        if (id == null || _downloadedIds.contains(id)) continue;
        await _downloadChapter(cap);
      }
    } finally {
      if (mounted) setState(() => _downloadingAll = false);
    }
  }

  Future<void> _markUpToHereAsRead(
    List<Map<String, dynamic>> capitulos,
    int targetIdx,
  ) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    final now = DateTime.now().toUtc().toIso8601String();
    final rows = capitulos
        .take(targetIdx + 1)
        .map((c) => {
              'usuario_id': userId,
              'capitulo_id': c['id'],
              'concluido': true,
              'atualizado_em': now,
            })
        .toList();
    await _client
        .from('historico_leitura')
        .upsert(rows, onConflict: 'usuario_id,capitulo_id');
    await _loadHistorico(capitulos.map((c) => c['id'] as String).toList());
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${rows.length} capítulo(s) marcado(s) como lido(s)!'),
        ),
      );
    }
  }

  Future<void> _toggleChapterRead(
    List<Map<String, dynamic>> capitulos,
    Map<String, dynamic> cap,
    bool concluido,
  ) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    await _client.from('historico_leitura').upsert(
      {
        'usuario_id': userId,
        'capitulo_id': cap['id'],
        'concluido': concluido,
        'atualizado_em': DateTime.now().toUtc().toIso8601String(),
      },
      onConflict: 'usuario_id,capitulo_id',
    );
    await _loadHistorico(capitulos.map((c) => c['id'] as String).toList());
  }

  void _showChapterActionsSheet(
    List<Map<String, dynamic>> capitulos,
    int idx,
    bool isDone,
  ) {
    final cap = capitulos[idx];
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.done_all_rounded),
              title: Text('Marcar até aqui como lido (${idx + 1} cap.)'),
              subtitle: const Text(
                'Marca este e todos os capítulos anteriores como concluídos.',
              ),
              onTap: () {
                Navigator.pop(ctx);
                _markUpToHereAsRead(capitulos, idx);
              },
            ),
            ListTile(
              leading: Icon(
                isDone
                    ? Icons.remove_done_rounded
                    : Icons.check_circle_outline_rounded,
              ),
              title: Text(
                isDone
                    ? 'Desmarcar este capítulo como lido'
                    : 'Marcar apenas este como lido',
              ),
              onTap: () {
                Navigator.pop(ctx);
                _toggleChapterRead(capitulos, cap, !isDone);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _loadHistorico(List<String> capituloIds) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null || capituloIds.isEmpty) return;
    await ComicReaderService.syncProgress();
    final rows = await _client
        .from('historico_leitura')
        .select()
        .eq('usuario_id', userId)
        .inFilter('capitulo_id', capituloIds);
    final map = <String, Map<String, dynamic>>{};
    for (final r in rows as List<dynamic>) {
      final m = Map<String, dynamic>.from(r as Map);
      map[m['capitulo_id'] as String] = m;
    }
    if (mounted) setState(() => _historico = map);
  }

  Future<void> _loadAvaliacao() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    final row = await _client
        .from('avaliacoes')
        .select()
        .eq('usuario_id', userId)
        .eq('saga_id', _sagaId)
        .maybeSingle();
    if (row != null && mounted) {
      setState(() {
        _nota = row['nota'] as int?;
        _favorito = (row['favorito'] as bool?) ?? false;
        _resenha = (row['resenha'] as String?) ?? '';
        _climas = ((row['climas'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString())
            .toList();
      });
    }
  }

  Future<void> _loadFollowingSaga() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final row = await _client
          .from('sagas_seguidas')
          .select('saga_id')
          .eq('usuario_id', uid)
          .eq('saga_id', _sagaId)
          .maybeSingle();
      if (mounted) setState(() => _followingSaga = row != null);
    } catch (_) {}
  }

  Future<void> _toggleFollowSaga() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return;
    final next = !_followingSaga;
    setState(() => _followingSaga = next);
    if (next) {
      await _client
          .from('sagas_seguidas')
          .upsert({'usuario_id': uid, 'saga_id': _sagaId});
    } else {
      await _client
          .from('sagas_seguidas')
          .delete()
          .eq('usuario_id', uid)
          .eq('saga_id', _sagaId);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            next
                ? 'Você receberá avisos de novos capítulos desta saga!'
                : 'Deixou de seguir esta saga.',
          ),
        ),
      );
    }
  }

  Future<List<Map<String, dynamic>>> _loadReviews() async {
    try {
      final rows = await _client
          .from('avaliacoes')
          .select('usuario_id, nota, resenha, climas, atualizado_em, perfis(nome)')
          .eq('saga_id', _sagaId)
          .order('atualizado_em', ascending: false)
          .limit(20);
      final list = (rows as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where((r) =>
              ((r['resenha'] as String?) ?? '').trim().isNotEmpty ||
              ((r['climas'] as List<dynamic>?) ?? const []).isNotEmpty)
          .toList();

      final uid = _client.auth.currentUser?.id;
      final likes = await _client
          .from('avaliacoes_curtidas')
          .select('usuario_id, avaliacao_usuario_id')
          .eq('saga_id', _sagaId);
      final counts = <String, int>{};
      final byMe = <String>{};
      for (final l in likes as List<dynamic>) {
        final authorId = l['avaliacao_usuario_id'] as String;
        counts[authorId] = (counts[authorId] ?? 0) + 1;
        if (l['usuario_id'] == uid) byMe.add(authorId);
      }
      _reviewLikeCounts = counts;
      _reviewLikedByMe = byMe;
      return list;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _toggleReviewLike(String authorId) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return;
    final liked = _reviewLikedByMe.contains(authorId);
    setState(() {
      if (liked) {
        _reviewLikedByMe.remove(authorId);
        _reviewLikeCounts[authorId] =
            ((_reviewLikeCounts[authorId] ?? 1) - 1).clamp(0, 99999);
      } else {
        _reviewLikedByMe.add(authorId);
        _reviewLikeCounts[authorId] = (_reviewLikeCounts[authorId] ?? 0) + 1;
      }
    });
    if (liked) {
      await _client
          .from('avaliacoes_curtidas')
          .delete()
          .eq('usuario_id', uid)
          .eq('avaliacao_usuario_id', authorId)
          .eq('saga_id', _sagaId);
    } else {
      await _client.from('avaliacoes_curtidas').insert({
        'usuario_id': uid,
        'avaliacao_usuario_id': authorId,
        'saga_id': _sagaId,
      });
    }
  }

  Future<void> _saveAvaliacao({
    int? nota,
    bool? favorito,
    String? resenha,
    List<String>? climas,
  }) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;

    final nextNota = nota ?? _nota;
    final nextFav = favorito ?? _favorito;
    final nextResenha = resenha ?? _resenha;
    final nextClimas = climas ?? _climas;

    setState(() {
      _nota = nextNota;
      _favorito = nextFav;
      _resenha = nextResenha;
      _climas = nextClimas;
    });

    final row = {
      'usuario_id': userId,
      'saga_id': _sagaId,
      'nota': nextNota,
      'favorito': nextFav,
      'resenha': nextResenha,
      'climas': nextClimas,
      'atualizado_em': DateTime.now().toUtc().toIso8601String(),
    };
    try {
      await _client.from('avaliacoes').upsert(row);
    } on PostgrestException catch (e) {
      // Banco ainda sem a migração que permite "Quero Ler" sem nota.
      if (e.code != '23502') rethrow;
      await _client.from('avaliacoes').upsert({...row, 'nota': 1});
    }
    if (mounted && (resenha != null || climas != null)) {
      setState(() => _reviewsFuture = _loadReviews());
    }
  }

  Future<void> _showReviewDialog() async {
    const moodOptions = [
      'Sombrio',
      'Ação rápida',
      'Emocionante',
      'Plot twist',
      'Divertido',
      'Épico',
    ];
    final ctrl = TextEditingController(text: _resenha);
    final selectedMoods = List<String>.from(_climas);
    var shareToFeed = true;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Mini-resenha & Clima'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: ctrl,
                  maxLines: 3,
                  maxLength: 280,
                  decoration: const InputDecoration(
                    hintText: 'O que você achou dessa saga? (estilo Letterboxd)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                const Text('Clima da obra:', style: TextStyle(fontSize: 12)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: moodOptions.map((m) {
                    final sel = selectedMoods.contains(m);
                    return FilterChip(
                      label: Text(m),
                      selected: sel,
                      onSelected: (v) {
                        setDialogState(() {
                          if (v) {
                            selectedMoods.add(m);
                          } else {
                            selectedMoods.remove(m);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: shareToFeed,
                  title: const Text('Compartilhar no Feed do Clube'),
                  onChanged: (v) =>
                      setDialogState(() => shareToFeed = v ?? true),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      final text = ctrl.text.trim();
      await _saveAvaliacao(
        resenha: text,
        climas: selectedMoods,
      );
      final uid = _client.auth.currentUser?.id;
      if (shareToFeed && uid != null && (text.isNotEmpty || selectedMoods.isNotEmpty)) {
        final moodStr =
            selectedMoods.isNotEmpty ? ' [${selectedMoods.join(' • ')}]' : '';
        await _client.from('feed_posts').insert({
          'usuario_id': uid,
          'tipo': 'resenha',
          'texto': '$text$moodStr'.trim(),
          'saga_id': _sagaId,
        });
      }
    }
  }

  String _formatBytes(dynamic size) {
    if (size is! num || size <= 0) return '';
    final mb = size / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  Widget _buildProgressBadge(ThemeData theme, Map<String, dynamic>? prog) {
    if (prog == null) return const SizedBox.shrink();
    final concluido = (prog['concluido'] as bool?) ?? false;
    final pagina = (prog['pagina_atual'] as int?) ?? 1;

    if (concluido) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.green.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.green.shade400, width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_rounded,
                size: 14, color: Colors.green.shade300),
            const SizedBox(width: 4),
            Text(
              'Lido',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Colors.green.shade300,
              ),
            ),
          ],
        ),
      );
    }

    if (pagina > 1) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: theme.colorScheme.primary.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          'Pág. $pagina',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.primary,
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titulo = (_saga['titulo'] as String?) ?? 'Saga';
    final autor = (_saga['autor'] as String?) ?? '';
    final sinopse = (_saga['sinopse'] as String?) ?? '';
    final tags = ((_saga['tags'] as List<dynamic>?) ?? const [])
        .map((e) => e.toString())
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(titulo),
        actions: [
          IconButton(
            icon: Icon(
              _followingSaga
                  ? Icons.notifications_active_rounded
                  : Icons.notifications_none_rounded,
              color: _followingSaga ? theme.colorScheme.primary : null,
            ),
            tooltip: _followingSaga
                ? 'Seguindo novos capítulos'
                : 'Acompanhar novos capítulos',
            onPressed: _toggleFollowSaga,
          ),
          IconButton(
            icon: const Icon(Icons.send_rounded),
            tooltip: 'Indicar no chat',
            onPressed: _showShareToGroupSheet,
          ),
          if (_isAdmin)
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Editar metadados',
              onPressed: _showEditMetadataDialog,
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 120,
                height: 178,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderHairline),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.5),
                      blurRadius: 16,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(11),
                  child: Hero(
                    tag: 'saga_cover_${widget.saga['id']}',
                    child: SmartCover(
                      imageDriveId: widget.saga['capa_drive_id'] as String?,
                      fallbackChapterFileId: () {
                        final caps =
                            (widget.saga['capitulos'] as List<dynamic>?) ??
                                const [];
                        if (caps.isEmpty) return null;
                        return (caps.first as Map)['drive_file_id'] as String?;
                      }(),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titulo,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (autor.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        autor,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (tags.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: tags
                            .map((t) => Chip(
                                  label: Text(t),
                                  visualDensity: VisualDensity.compact,
                                ))
                            .toList(),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('❤️ Amei'),
                          selected: _nota == 2,
                          onSelected: (_) => _saveAvaliacao(nota: 2),
                        ),
                        ChoiceChip(
                          label: const Text('👍 Curti'),
                          selected: _nota == 1,
                          onSelected: (_) => _saveAvaliacao(nota: 1),
                        ),
                        ChoiceChip(
                          label: const Text('👎'),
                          selected: _nota == -1,
                          onSelected: (_) => _saveAvaliacao(nota: -1),
                        ),
                        FilterChip(
                          label: const Text('Quero Ler'),
                          selected: _favorito,
                          onSelected: (v) => _saveAvaliacao(favorito: v),
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.rate_review_outlined, size: 16),
                          label: Text(
                            _resenha.isNotEmpty || _climas.isNotEmpty
                                ? 'Editar resenha'
                                : 'Mini-resenha',
                          ),
                          onPressed: _showReviewDialog,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (sinopse.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(sinopse, style: theme.textTheme.bodyMedium),
          ],
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _capitulosFuture,
            builder: (context, snap) {
              final caps = snap.data ?? const [];
              if (caps.isEmpty) return const SizedBox.shrink();
              Map<String, dynamic>? targetCap;
              var inProgress = false;
              final readAll =
                  caps.every((c) => _historico[c['id']]?['concluido'] == true);
              final hasStarted = caps.any((c) => _historico[c['id']] != null);
              for (final c in caps) {
                final h = _historico[c['id']];
                if (h != null && h['concluido'] != true) {
                  targetCap = c;
                  inProgress = true;
                  break;
                }
                if (h == null && targetCap == null) {
                  targetCap = c;
                }
              }
              targetCap ??= caps.first;
              final targetIdx = caps.indexOf(targetCap);
              final nextCap = targetIdx + 1 < caps.length
                  ? caps[targetIdx + 1]
                  : null;
              return Padding(
                padding: const EdgeInsets.only(top: 16),
                child: FilledButton.icon(
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ReaderPage(
                          capitulo: targetCap!,
                          nextCapitulo: nextCap,
                        ),
                      ),
                    );
                    _loadHistorico(
                      caps.map((c) => c['id'] as String).toList(),
                    );
                    _loadDownloadedStatus(caps);
                  },
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(
                    startReadingLabel(
                      numero: targetCap['numero'],
                      single: caps.length == 1,
                      hasStarted: hasStarted,
                      inProgress: inProgress,
                      readAll: readAll,
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 24),
          Text(
            'Capítulos / Edições',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _capitulosFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasError) {
                return Text('Erro ao carregar capítulos: ${snapshot.error}');
              }
              final capitulos = snapshot.data ?? const [];
              if (capitulos.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('Nenhum capítulo encontrado nesta saga.'),
                );
              }

              String? lastGroup;
              final allDownloaded = !kIsWeb &&
                  capitulos.every((c) => _downloadedIds.contains(c['id']));
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!kIsWeb)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: (_downloadingAll || allDownloaded)
                            ? null
                            : () => _downloadAllChapters(capitulos),
                        icon: _downloadingAll
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(
                                allDownloaded
                                    ? Icons.download_done_rounded
                                    : Icons.download_for_offline_outlined,
                                size: 18,
                              ),
                        label: Text(
                          allDownloaded
                              ? 'Saga offline'
                              : _downloadingAll
                                  ? 'Baixando saga...'
                                  : 'Baixar saga',
                        ),
                      ),
                    ),
                  ...List.generate(capitulos.length, (idx) {
                  final cap = capitulos[idx];
                  final nextCap =
                      idx + 1 < capitulos.length ? capitulos[idx + 1] : null;
                  final capId = cap['id'] as String;
                  final sizeLabel = _formatBytes(cap['tamanho_bytes']);
                  final driveFileId = (cap['drive_file_id'] as String?) ?? '';
                  final prog = _historico[capId];
                  final dlProgress = _downloadProgress[capId];
                  final isDownloaded = _downloadedIds.contains(capId);

                  final rawTitle = (cap['titulo'] as String?) ?? 'Capítulo';
                  final sepIdx = rawTitle.lastIndexOf(' • ');
                  final groupName =
                      sepIdx > 0 ? rawTitle.substring(0, sepIdx) : null;
                  final displayTitle =
                      sepIdx > 0 ? rawTitle.substring(sepIdx + 3) : rawTitle;
                  final showGroupHeader =
                      groupName != null && groupName != lastGroup;
                  if (groupName != null) lastGroup = groupName;

                  final card = Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      leading: SizedBox(
                        width: 48,
                        height: 68,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: ChapterCover(
                            driveFileId: driveFileId,
                            numero: cap['numero'],
                          ),
                        ),
                      ),
                      title: Text(displayTitle),
                      onLongPress: () => _showChapterActionsSheet(
                        capitulos,
                        idx,
                        prog?['concluido'] == true,
                      ),
                      subtitle: Row(
                        children: [
                          if (sizeLabel.isNotEmpty) Text(sizeLabel),
                          if (sizeLabel.isNotEmpty && prog != null)
                            const SizedBox(width: 8),
                          _buildProgressBadge(theme, prog),
                        ],
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Comentários',
                            icon: const Icon(Icons.forum_outlined, size: 20),
                            onPressed: () => showChapterCommentsSheet(
                              context,
                              capituloId: capId,
                              capituloTitulo:
                                  (cap['titulo'] as String?) ?? 'Capítulo',
                              allowSpoilers: prog?['concluido'] == true,
                            ),
                          ),
                          if (dlProgress != null)
                            SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                value: dlProgress > 0 ? dlProgress : null,
                                strokeWidth: 2.5,
                              ),
                            )
                          else
                            IconButton(
                              tooltip: isDownloaded
                                  ? 'Disponível offline'
                                  : 'Baixar offline',
                              icon: Icon(
                                isDownloaded
                                    ? Icons.offline_pin_rounded
                                    : Icons.download_for_offline_outlined,
                                color: isDownloaded
                                    ? Colors.green.shade400
                                    : null,
                              ),
                              onPressed: isDownloaded
                                  ? null
                                  : () => _downloadChapter(cap),
                            ),
                        ],
                      ),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ReaderPage(
                              capitulo: cap,
                              nextCapitulo: nextCap,
                            ),
                          ),
                        );
                        _loadHistorico(
                          capitulos.map((c) => c['id'] as String).toList(),
                        );
                        _loadDownloadedStatus(capitulos);
                      },
                    ),
                  );
                  if (!showGroupHeader) return card;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(
                          top: idx == 0 ? 4 : 14,
                          bottom: 8,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.folder_outlined,
                              size: 16,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                groupName,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      card,
                    ],
                  );
                }),
                ],
              );
            },
          ),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _reviewsFuture,
            builder: (context, snap) {
              final reviews = snap.data ?? const [];
              if (reviews.isEmpty) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 24),
                  Text(
                    'Opiniões do Clube',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...reviews.map((r) {
                    final authorId = r['usuario_id'] as String;
                    final nome =
                        ((r['perfis'] as Map?)?['nome'] as String?) ?? 'Membro';
                    final texto = (r['resenha'] as String?) ?? '';
                    final climas = ((r['climas'] as List<dynamic>?) ?? const [])
                        .map((e) => e.toString())
                        .toList();
                    final nota = r['nota'] as int?;
                    final liked = _reviewLikedByMe.contains(authorId);
                    final likesCount = _reviewLikeCounts[authorId] ?? 0;
                    final notaIcon = nota == 2
                        ? '❤️'
                        : nota == 1
                            ? '👍'
                            : nota == -1
                                ? '👎'
                                : '';
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  nome,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: theme.colorScheme.primary,
                                  ),
                                ),
                                if (notaIcon.isNotEmpty) ...[
                                  const SizedBox(width: 6),
                                  Text(notaIcon),
                                ],
                                const Spacer(),
                                InkWell(
                                  onTap: () => _toggleReviewLike(authorId),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          liked
                                              ? Icons.favorite_rounded
                                              : Icons.favorite_border_rounded,
                                          size: 16,
                                          color: liked
                                              ? theme.colorScheme.primary
                                              : AppTheme.textMuted,
                                        ),
                                        if (likesCount > 0) ...[
                                          const SizedBox(width: 4),
                                          Text(
                                            '$likesCount',
                                            style:
                                                const TextStyle(fontSize: 12),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (texto.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(texto),
                            ],
                            if (climas.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: climas
                                    .map((c) => Chip(
                                          label: Text(c,
                                              style:
                                                  const TextStyle(fontSize: 11)),
                                          visualDensity: VisualDensity.compact,
                                          padding: EdgeInsets.zero,
                                        ))
                                    .toList(),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              );
            },
          ),
        ],
          ),
        ),
      ),
    );
  }
}
