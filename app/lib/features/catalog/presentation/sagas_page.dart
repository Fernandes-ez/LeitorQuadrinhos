import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/text_utils.dart';
import '../../../shared/widgets/smart_cover.dart';
import 'saga_detail_page.dart';

/// Lista de sagas/arcos de um personagem com cards cinematográficos.
class SagasPage extends StatefulWidget {
  const SagasPage({
    super.key,
    required this.personagem,
  });

  final Map<String, dynamic> personagem;

  @override
  State<SagasPage> createState() => _SagasPageState();
}

class _SagasPageState extends State<SagasPage> {
  late Future<List<Map<String, dynamic>>> _sagasFuture;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _sagasFuture = _loadSagas();
  }

  Future<List<Map<String, dynamic>>> _loadSagas() async {
    final rows = await Supabase.instance.client
        .from('sagas')
        .select('*, capitulos(drive_file_id)')
        .eq('personagem_id', widget.personagem['id'] as String)
        .order('ordem_leitura', ascending: true)
        .order('titulo', ascending: true)
        .order('numero', referencedTable: 'capitulos', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  String? _firstChapterFileId(Map<String, dynamic> saga) {
    final caps = (saga['capitulos'] as List<dynamic>?) ?? const [];
    if (caps.isEmpty) return null;
    return (caps.first as Map)['drive_file_id'] as String?;
  }

  @override
  Widget build(BuildContext context) {
    final nome = isSagaCollection(widget.personagem)
        ? 'Sagas e eventos'
        : (widget.personagem['nome'] as String?) ?? 'Personagem';

    return Scaffold(
      appBar: AppBar(title: Text(nome)),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _sagasFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Erro: ${snapshot.error}'));
          }
          final sagas = snapshot.data ?? const [];
          if (sagas.isEmpty) {
            return const Center(
              child: Text('Nenhuma saga encontrada para este personagem.'),
            );
          }
          final filtered = _query.trim().isEmpty
              ? sagas
              : sagas
                  .where((s) => ((s['titulo'] as String?) ?? '')
                      .toLowerCase()
                      .contains(_query.trim().toLowerCase()))
                  .toList();

          return Column(
            children: [
              if (sagas.length > 4)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: 'Filtrar sagas...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 190,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.68,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final saga = filtered[index];
              final capsCount =
                  ((saga['capitulos'] as List<dynamic>?) ?? const []).length;
              return Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SagaDetailPage(saga: saga),
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Hero(
                        tag: 'saga_cover_${saga['id'] ?? UniqueKey()}',
                        child: SmartCover(
                          imageDriveId: saga['capa_drive_id'] as String?,
                          fallbackChapterFileId: _firstChapterFileId(saga),
                        ),
                      ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0.45, 1.0],
                            colors: [
                              Colors.transparent,
                              Color(0xEA0A0B0E),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 10,
                        right: 10,
                        bottom: 10,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              (saga['titulo'] as String?) ?? 'Saga',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                              ),
                            ),
                            if (capsCount > 0) ...[
                              const SizedBox(height: 2),
                              Text(
                                '$capsCount ${capsCount == 1 ? 'edição' : 'edições'}',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
              ),
              ),
            ],
          );
        },
      ),
    );
  }
}
