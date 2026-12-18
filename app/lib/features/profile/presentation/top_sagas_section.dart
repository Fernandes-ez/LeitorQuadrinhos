import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/smart_cover.dart';
import '../../catalog/presentation/saga_detail_page.dart';

/// Exibe e permite editar os "Top 4 Favoritos" fixados no perfil (estilo Letterboxd).
class TopSagasSection extends StatefulWidget {
  const TopSagasSection({
    super.key,
    required this.userId,
    this.editable = false,
  });

  final String userId;
  final bool editable;

  @override
  State<TopSagasSection> createState() => _TopSagasSectionState();
}

class _TopSagasSectionState extends State<TopSagasSection> {
  final _client = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _loadTopSagas();
  }

  @override
  void didUpdateWidget(covariant TopSagasSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _future = _loadTopSagas();
    }
  }

  Future<List<Map<String, dynamic>>> _loadTopSagas() async {
    final perfil = await _client
        .from('perfis')
        .select('top_sagas')
        .eq('id', widget.userId)
        .maybeSingle();
    final ids = ((perfil?['top_sagas'] as List<dynamic>?) ?? const [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .take(4)
        .toList();
    if (ids.isEmpty) return [];

    final rows = await _client
        .from('sagas')
        .select('*, capitulos(drive_file_id)')
        .inFilter('id', ids);
    final byId = <String, Map<String, dynamic>>{};
    for (final r in rows as List<dynamic>) {
      final m = Map<String, dynamic>.from(r as Map);
      byId[m['id'] as String] = m;
    }
    return ids.map((id) => byId[id]).whereType<Map<String, dynamic>>().toList();
  }

  Future<void> _pickTopSagas(List<Map<String, dynamic>> current) async {
    final allRaw = await _client
        .from('sagas')
        .select('id, titulo, capa_drive_id')
        .order('titulo', ascending: true)
        .limit(300);
    if (!mounted) return;
    final all = (allRaw as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final selected = current.map((s) => s['id'] as String).toList();
    var query = '';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final filtered = query.isEmpty
              ? all
              : all
                  .where((s) => ((s['titulo'] as String?) ?? '')
                      .toLowerCase()
                      .contains(query.toLowerCase()))
                  .toList();
          return AlertDialog(
            title: Text('Top 4 Favoritos (${selected.length}/4)'),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      hintText: 'Buscar saga...',
                      prefixIcon: Icon(Icons.search_rounded, size: 18),
                      isDense: true,
                    ),
                    onChanged: (v) => setDialogState(() => query = v.trim()),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 260,
                    child: ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final s = filtered[i];
                        final id = s['id'] as String;
                        final checked = selected.contains(id);
                        return CheckboxListTile(
                          dense: true,
                          value: checked,
                          title: Text(
                            (s['titulo'] as String?) ?? 'Saga',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onChanged: (_) {
                            setDialogState(() {
                              if (checked) {
                                selected.remove(id);
                              } else if (selected.length < 4) {
                                selected.add(id);
                              }
                            });
                          },
                        );
                      },
                    ),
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
          );
        },
      ),
    );

    if (ok != true || !mounted) return;
    await _client
        .from('perfis')
        .update({'top_sagas': selected}).eq('id', widget.userId);
    if (mounted) {
      setState(() => _future = _loadTopSagas());
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snapshot) {
        final sagas = snapshot.data ?? const [];
        if (sagas.isEmpty && !widget.editable) {
          return const SizedBox.shrink();
        }

        return Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.star_rounded,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Top 4 Favoritos',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    if (widget.editable)
                      TextButton(
                        onPressed: () => _pickTopSagas(sagas),
                        child: Text(sagas.isEmpty ? 'Escolher' : 'Editar'),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                if (sagas.isEmpty)
                  const Text(
                    'Escolha até 4 sagas que definem o seu gosto.',
                    style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                  )
                else
                  Row(
                    children: List.generate(4, (idx) {
                      if (idx >= sagas.length) {
                        return const Expanded(child: SizedBox.shrink());
                      }
                      final saga = sagas[idx];
                      final caps =
                          (saga['capitulos'] as List<dynamic>?) ?? const [];
                      final fallbackId = caps.isNotEmpty
                          ? (caps.first as Map)['drive_file_id'] as String?
                          : null;
                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(right: idx < 3 ? 8 : 0),
                          child: InkWell(
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => SagaDetailPage(saga: saga),
                              ),
                            ),
                            borderRadius: BorderRadius.circular(8),
                            child: AspectRatio(
                              aspectRatio: 0.68,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: SmartCover(
                                  imageDriveId:
                                      saga['capa_drive_id'] as String?,
                                  fallbackChapterFileId: fallbackId,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
