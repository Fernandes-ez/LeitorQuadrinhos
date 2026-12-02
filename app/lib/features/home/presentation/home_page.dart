import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/drive_image.dart';
import '../../admin/presentation/admin_page.dart';
import '../../auth/data/device_service.dart';
import '../../catalog/presentation/personagens_page.dart';
import '../../catalog/presentation/saga_detail_page.dart';

/// Home do clube: busca, recomendações híbridas e vitrine por editora.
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
  late Future<List<Map<String, dynamic>>> _editorasFuture;
  late Future<List<Map<String, dynamic>>> _recomendacoesFuture;
  List<Map<String, dynamic>>? _searchResults;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _editorasFuture = _loadEditoras();
    _recomendacoesFuture = _loadRecomendacoes();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadEditoras() async {
    final rows = await _client
        .from('editoras')
        .select()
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
        // Normaliza `saga_id` para `id` usado em SagaDetailPage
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
          .select()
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

  void _refresh() {
    setState(() {
      _editorasFuture = _loadEditoras();
      _recomendacoesFuture = _loadRecomendacoes();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text('Olá, ${widget.perfil.nome}'),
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
          IconButton(
            tooltip: 'Sair',
            icon: const Icon(Icons.logout_rounded),
            onPressed: () => _client.auth.signOut(),
          ),
        ],
      ),
      body: RefreshIndicator(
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
                          child: DriveImage(
                            fileId: saga['capa_drive_id'] as String?,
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
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: 12),
                          itemBuilder: (context, index) {
                            final saga = recs[index];
                            return SizedBox(
                              width: 128,
                              child: Card(
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          SagaDetailPage(saga: saga),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        child: DriveImage(
                                          fileId:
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
                'Editoras',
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

                  final editoras = snapshot.data ?? const [];
                  if (editoras.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        widget.perfil.isAdmin
                            ? 'Nenhuma editora sincronizada ainda. Abra o Painel Admin e clique em "Escanear Google Drive".'
                            : 'O catálogo ainda está vazio.',
                        textAlign: TextAlign.center,
                      ),
                    );
                  }

                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 220,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 1.15,
                    ),
                    itemCount: editoras.length,
                    itemBuilder: (context, index) {
                      final editora = editoras[index];
                      final color = AppTheme.parseHexColor(
                        editora['cor_destaque'] as String?,
                      );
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
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              children: [
                                Expanded(
                                  child: DriveImage(
                                    fileId: editora['logo_drive_id'] as String?,
                                    fit: BoxFit.contain,
                                    placeholderIcon: Icons.auto_stories_rounded,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  (editora['nome'] as String?) ?? 'Editora',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.bold,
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
      ),
    );
  }
}
