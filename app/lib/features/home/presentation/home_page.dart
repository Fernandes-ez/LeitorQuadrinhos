import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/chapter_cover.dart';
import '../../../shared/widgets/smart_cover.dart';
import '../../admin/presentation/admin_page.dart';
import '../../auth/data/device_service.dart';
import '../../catalog/presentation/favoritos_page.dart';
import '../../catalog/presentation/personagens_page.dart';
import '../../catalog/presentation/saga_detail_page.dart';
import '../../profile/presentation/profile_page.dart';
import '../../reader/presentation/reader_page.dart';

/// Home do clube com abas Explorar, Favoritos (❤️ Amei) e Perfil.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.perfil,
    required this.onAccentColorChanged,
  });

  final PerfilUsuario perfil;
  final ValueChanged<Color> onAccentColorChanged;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _client = Supabase.instance.client;
  final _searchController = TextEditingController();
  int _tabIndex = 0;

  late Future<List<Map<String, dynamic>>> _editorasFuture;
  late Future<List<Map<String, dynamic>>> _recomendacoesFuture;
  late Future<Map<String, dynamic>?> _continueReadingFuture;
  bool _hideContinueBanner = false;
  List<Map<String, dynamic>>? _searchResults;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _editorasFuture = _loadEditoras();
    _recomendacoesFuture = _loadRecomendacoes();
    _continueReadingFuture = _loadLastReading();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadEditoras() async {
    final rows = await _client
        .from('editoras')
        .select('*, personagens(icone_drive_id, sagas(capa_drive_id, capitulos(drive_file_id)))')
        .order('ordem_exibicao', ascending: true)
        .order('nome', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> _loadRecomendacoes() async {
    try {
      final rows = await _client.rpc(
        'recomendar_sagas',
        params: {'p_limite': 10},
      );
      return (rows as List<dynamic>).map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        m['id'] = m['saga_id'];
        return m;
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _searchResults = null;
        _searching = false;
      });
      return;
    }

    setState(() => _searching = true);
    try {
      final rows = await _client
          .from('sagas')
          .select('*, capitulos(drive_file_id)')
          .or('titulo.ilike.%$trimmed%,autor.ilike.%$trimmed%')
          .order('titulo', ascending: true)
          .limit(30);
      if (!mounted) return;
      setState(() {
        _searchResults = (rows as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      });
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<Map<String, dynamic>?> _loadLastReading() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return null;
    try {
      final row = await _client
          .from('historico_leitura')
          .select(
            'pagina_atual, concluido, atualizado_em, capitulos(*, sagas(titulo))',
          )
          .eq('usuario_id', userId)
          .eq('concluido', false)
          .order('atualizado_em', ascending: false)
          .limit(1)
          .maybeSingle();
      if (row != null) return Map<String, dynamic>.from(row);

      final lastAny = await _client
          .from('historico_leitura')
          .select(
            'pagina_atual, concluido, atualizado_em, capitulos(*, sagas(titulo))',
          )
          .eq('usuario_id', userId)
          .order('atualizado_em', ascending: false)
          .limit(1)
          .maybeSingle();
      return lastAny == null ? null : Map<String, dynamic>.from(lastAny);
    } catch (_) {
      return null;
    }
  }

  void _refresh() {
    setState(() {
      _editorasFuture = _loadEditoras();
      _recomendacoesFuture = _loadRecomendacoes();
      _continueReadingFuture = _loadLastReading();
      _hideContinueBanner = false;
    });
  }

  ({String? imageId, String? chapterFileId}) _resolveEditoraCover(
    Map<String, dynamic> editora,
  ) {
    final logo = editora['logo_drive_id'] as String?;
    if (logo != null && logo.isNotEmpty) {
      return (imageId: logo, chapterFileId: null);
    }

    final personagens = (editora['personagens'] as List<dynamic>?) ?? const [];
    for (final p in personagens) {
      final pm = p as Map;
      final icone = pm['icone_drive_id'] as String?;
      if (icone != null && icone.isNotEmpty) {
        return (imageId: icone, chapterFileId: null);
      }
      final sagas = (pm['sagas'] as List<dynamic>?) ?? const [];
      for (final s in sagas) {
        final sm = s as Map;
        final capa = sm['capa_drive_id'] as String?;
        if (capa != null && capa.isNotEmpty) {
          return (imageId: capa, chapterFileId: null);
        }
        final caps = (sm['capitulos'] as List<dynamic>?) ?? const [];
        if (caps.isNotEmpty) {
          final fileId = (caps.first as Map)['drive_file_id'] as String?;
          if (fileId != null && fileId.isNotEmpty) {
            return (imageId: null, chapterFileId: fileId);
          }
        }
      }
    }
    return (imageId: null, chapterFileId: null);
  }

  String? _firstSagaChapterFileId(Map<String, dynamic> saga) {
    final caps = (saga['capitulos'] as List<dynamic>?) ?? const [];
    if (caps.isEmpty) return null;
    return (caps.first as Map)['drive_file_id'] as String?;
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_tabIndex) {
      0 => 'HQs • ${widget.perfil.nome}',
      1 => 'Mangás • ${widget.perfil.nome}',
      2 => 'Meus Favoritos',
      _ => 'Meu Perfil',
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (widget.perfil.isAdmin)
            IconButton(
              tooltip: 'Painel Admin',
              icon: const Icon(Icons.admin_panel_settings_outlined),
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AdminPage()),
                );
                _refresh();
              },
            ),
        ],
      ),
      body: switch (_tabIndex) {
        0 => _buildExploreTab(context, tipo: 'hq'),
        1 => _buildExploreTab(context, tipo: 'manga'),
        2 => const FavoritosPage(),
        _ => ProfilePage(perfil: widget.perfil),
      },
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.menu_book_outlined),
            selectedIcon: Icon(Icons.menu_book_rounded),
            label: 'HQs',
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_stories_outlined),
            selectedIcon: Icon(Icons.auto_stories_rounded),
            label: 'Mangás',
          ),
          NavigationDestination(
            icon: Icon(Icons.favorite_outline_rounded),
            selectedIcon: Icon(Icons.favorite_rounded),
            label: 'Favoritos',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline_rounded),
            selectedIcon: Icon(Icons.person_rounded),
            label: 'Perfil',
          ),
        ],
      ),
    );
  }

  Widget _buildExploreTab(BuildContext context, {required String tipo}) {
    final theme = Theme.of(context);
    final isManga = tipo == 'manga';

    return RefreshIndicator(
      onRefresh: () async => _refresh(),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onChanged: _runSearch,
            decoration: InputDecoration(
              hintText: 'Buscar sagas por título ou autor...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded),
                      onPressed: () {
                        _searchController.clear();
                        _runSearch('');
                      },
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 20),
          if (_searching)
            const Center(child: CircularProgressIndicator())
          else if (_searchResults != null) ...[
            Text(
              'Resultados (${_searchResults!.length})',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            if (_searchResults!.isEmpty)
              const Text('Nenhuma saga encontrada para esta busca.')
            else
              ..._searchResults!.map(
                (saga) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: SizedBox(
                      width: 44,
                      height: 60,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SmartCover(
                          imageDriveId: saga['capa_drive_id'] as String?,
                          fallbackChapterFileId: _firstSagaChapterFileId(saga),
                        ),
                      ),
                    ),
                    title: Text((saga['titulo'] as String?) ?? 'Saga'),
                    subtitle: Text((saga['autor'] as String?) ?? ''),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SagaDetailPage(saga: saga),
                      ),
                    ),
                  ),
                ),
              ),
          ] else ...[
            if (!_hideContinueBanner)
              FutureBuilder<Map<String, dynamic>?>(
                future: _continueReadingFuture,
                builder: (context, snapshot) {
                  final item = snapshot.data;
                  final capRaw = item?['capitulos'];
                  if (item == null || capRaw is! Map) {
                    return const SizedBox.shrink();
                  }
                  final cap = Map<String, dynamic>.from(capRaw);
                  final sagaTitulo =
                      (cap['sagas'] as Map?)?['titulo'] as String?;
                  final capTitulo = (cap['titulo'] as String?) ?? 'Capítulo';
                  final pagina = (item['pagina_atual'] as int?) ?? 1;
                  final driveFileId = (cap['drive_file_id'] as String?) ?? '';

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: Material(
                      elevation: 4,
                      borderRadius: BorderRadius.circular(16),
                      color: theme.colorScheme.primaryContainer
                          .withValues(alpha: 0.35),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ReaderPage(capitulo: cap),
                            ),
                          );
                          _refresh();
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 52,
                                height: 74,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: ChapterCover(
                                    driveFileId: driveFileId,
                                    numero: cap['numero'],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Continuar leitura',
                                      style:
                                          theme.textTheme.labelMedium?.copyWith(
                                        color: theme.colorScheme.primary,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      capTitulo,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Text(
                                      '${sagaTitulo != null ? '$sagaTitulo • ' : ''}Parou na pág. $pagina',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                        color:
                                            theme.colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.tonal(
                                onPressed: () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          ReaderPage(capitulo: cap),
                                    ),
                                  );
                                  _refresh();
                                },
                                child: const Text('Continuar'),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () =>
                                    setState(() => _hideContinueBanner = true),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _recomendacoesFuture,
              builder: (context, snapshot) {
                final recs = snapshot.data ?? const [];
                if (recs.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Recomendados para você',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 210,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: recs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, index) {
                          final saga = recs[index];
                          return SizedBox(
                            width: 128,
                            child: Card(
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => SagaDetailPage(saga: saga),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: SmartCover(
                                        imageDriveId:
                                            saga['capa_drive_id'] as String?,
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Text(
                                        (saga['titulo'] as String?) ?? 'Saga',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                );
              },
            ),
            Text(
              isManga ? 'Mangás' : 'Editoras de HQs',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _editorasFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snapshot.hasError) {
                  return Text('Erro: ${snapshot.error}');
                }

                final allEditoras = snapshot.data ?? const [];
                final editoras = allEditoras
                    .where((e) => ((e['tipo'] as String?) ?? 'hq') == tipo)
                    .toList();
                if (editoras.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      widget.perfil.isAdmin
                          ? isManga
                              ? 'Nenhuma pasta marcada como Mangá ainda. Vá em Painel Admin → Classificação das Editoras.'
                              : 'Nenhuma editora sincronizada ainda. Abra o Painel Admin e clique em "Escanear Google Drive".'
                          : isManga
                              ? 'Nenhum mangá disponível ainda.'
                              : 'O catálogo de HQs ainda está vazio.',
                      textAlign: TextAlign.center,
                    ),
                  );
                }

                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.95,
                  ),
                  itemCount: editoras.length,
                  itemBuilder: (context, index) {
                    final editora = editoras[index];
                    final color = AppTheme.parseHexColor(
                      editora['cor_destaque'] as String?,
                    );
                    final cover = _resolveEditoraCover(editora);
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () {
                          widget.onAccentColorChanged(color);
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  PersonagensPage(editora: editora),
                            ),
                          );
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border(
                              top: BorderSide(color: color, width: 4),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: SmartCover(
                                  imageDriveId: cover.imageId,
                                  fallbackChapterFileId: cover.chapterFileId,
                                  fit: BoxFit.cover,
                                  placeholderIcon: Icons.auto_stories_rounded,
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(
                                  (editora['nome'] as String?) ?? 'Editora',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
