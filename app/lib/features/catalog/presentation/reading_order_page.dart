import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/smart_cover.dart';
import '../../reader/data/comic_reader_service.dart';
import '../../reader/presentation/reader_page.dart';

/// Exibe uma Ordem de Leitura / Crossover ordenada por capítulos,
/// com barra de progresso geral e acesso direto ao leitor.
class ReadingOrderPage extends StatefulWidget {
  const ReadingOrderPage({super.key, required this.lista});

  final Map<String, dynamic> lista;

  @override
  State<ReadingOrderPage> createState() => _ReadingOrderPageState();
}

class _ReadingOrderPageState extends State<ReadingOrderPage> {
  final _client = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _itemsFuture;
  final Set<String> _completedIds = {};

  @override
  void initState() {
    super.initState();
    _itemsFuture = _loadItems();
  }

  Future<List<Map<String, dynamic>>> _loadItems() async {
    final rows = await _client
        .from('listas_capitulos')
        .select(
          'ordem, nota, capitulos!inner(*, sagas(id, titulo, capa_drive_id))',
        )
        .eq('lista_id', widget.lista['id'])
        .order('ordem', ascending: true);

    final list = (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final userId = _client.auth.currentUser?.id;
    final capIds = list
        .map((r) => (r['capitulos'] as Map?)?['id'] as String?)
        .whereType<String>()
        .toList();

    if (userId != null && capIds.isNotEmpty) {
      await ComicReaderService.syncProgress();
      final hist = await _client
          .from('historico_leitura')
          .select('capitulo_id, concluido')
          .eq('usuario_id', userId)
          .inFilter('capitulo_id', capIds);
      _completedIds
        ..clear()
        ..addAll(
          (hist as List<dynamic>)
              .where((h) => h['concluido'] == true)
              .map((h) => h['capitulo_id'] as String),
        );
    }

    return list;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titulo = (widget.lista['titulo'] as String?) ?? 'Ordem de Leitura';
    final descricao = (widget.lista['descricao'] as String?) ?? '';

    return Scaffold(
      appBar: AppBar(title: Text(titulo)),
      body: SafeArea(
        top: false,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _itemsFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Text('Erro: ${snapshot.error}'));
            }
            final items = snapshot.data ?? const [];
            if (items.isEmpty) {
              return const Center(
                child: Text('Nenhum capítulo nesta ordem de leitura ainda.'),
              );
            }

            final doneCount = items
                .where(
                  (r) =>
                      _completedIds.contains((r['capitulos'] as Map?)?['id']),
                )
                .length;
            final progress = items.isEmpty ? 0.0 : doneCount / items.length;

            final fila = items
                .map((r) => Map<String, dynamic>.from(r['capitulos'] as Map))
                .toList();

            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (descricao.isNotEmpty) ...[
                  Text(descricao, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 12),
                ],
                Text(
                  doneCount == items.length && items.isNotEmpty
                      ? 'Você leu tudo'
                      : 'Você leu $doneCount de ${items.length}',
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 10,
                  color: AppTheme.textPrimary,
                  backgroundColor: AppTheme.surfaceElevated,
                ),
                const SizedBox(height: 16),
                ...List.generate(items.length, (idx) {
                  final item = items[idx];
                  final cap = Map<String, dynamic>.from(
                    item['capitulos'] as Map,
                  );
                  final saga = cap['sagas'] as Map?;
                  final capId = cap['id'] as String;
                  final isDone = _completedIds.contains(capId);
                  final nota = (item['nota'] as String?) ?? '';

                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(vertical: 4),
                    leading: SizedBox(
                      width: 44,
                      height: 60,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SmartCover(
                          imageDriveId: saga?['capa_drive_id'] as String?,
                          fallbackChapterFileId:
                              cap['drive_file_id'] as String?,
                        ),
                      ),
                    ),
                    title: Text(
                      '${idx + 1}. ${(saga?['titulo'] as String?) ?? ''}, '
                      '${(cap['titulo'] as String?) ?? 'edição ${cap['numero']}'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: nota.isNotEmpty
                        ? Text(
                            nota,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    trailing: isDone
                        ? const Icon(Icons.check_rounded, semanticLabel: 'Lida')
                        : null,
                    onTap: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ReaderPage(capitulo: cap, fila: fila),
                        ),
                      );
                      if (mounted) {
                        setState(() => _itemsFuture = _loadItems());
                      }
                    },
                  );
                }),
              ],
            );
          },
        ),
      ),
    );
  }
}
