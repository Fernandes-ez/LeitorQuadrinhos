import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/smart_cover.dart';
import 'saga_detail_page.dart';

/// Lista de sagas/arcos de um personagem com capa automática.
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
        .order('titulo', ascending: true);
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
    final nome = (widget.personagem['nome'] as String?) ?? 'Personagem';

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

          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 190,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.66,
            ),
            itemCount: sagas.length,
            itemBuilder: (context, index) {
              final saga = sagas[index];
              return Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SagaDetailPage(saga: saga),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: SmartCover(
                          imageDriveId: saga['capa_drive_id'] as String?,
                          fallbackChapterFileId: _firstChapterFileId(saga),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          (saga['titulo'] as String?) ?? 'Saga',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
