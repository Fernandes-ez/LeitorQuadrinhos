import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/smart_cover.dart';
import 'saga_detail_page.dart';
import 'sagas_page.dart';

/// Lista de personagens/franquias de uma editora com cards cinematográficos.
class PersonagensPage extends StatefulWidget {
  const PersonagensPage({
    super.key,
    required this.editora,
  });

  final Map<String, dynamic> editora;

  @override
  State<PersonagensPage> createState() => _PersonagensPageState();
}

class _PersonagensPageState extends State<PersonagensPage> {
  late Future<List<Map<String, dynamic>>> _personagensFuture;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _personagensFuture = _loadPersonagens();
  }

  Future<List<Map<String, dynamic>>> _loadPersonagens() async {
    final rows = await Supabase.instance.client
        .from('personagens')
        .select('*, sagas(*, capitulos(drive_file_id))')
        .eq('editora_id', widget.editora['id'] as String)
        .order('nome', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  ({String? imageId, String? chapterFileId}) _resolveCover(
    Map<String, dynamic> personagem,
  ) {
    final direct = personagem['icone_drive_id'] as String?;
    if (direct != null && direct.isNotEmpty) {
      return (imageId: direct, chapterFileId: null);
    }

    final sagas = (personagem['sagas'] as List<dynamic>?) ?? const [];
    for (final s in sagas) {
      final saga = s as Map;
      final capa = saga['capa_drive_id'] as String?;
      if (capa != null && capa.isNotEmpty) {
        return (imageId: capa, chapterFileId: null);
      }
      final caps = (saga['capitulos'] as List<dynamic>?) ?? const [];
      if (caps.isNotEmpty) {
        final fileId = (caps.first as Map)['drive_file_id'] as String?;
        if (fileId != null && fileId.isNotEmpty) {
          return (imageId: null, chapterFileId: fileId);
        }
      }
    }
    return (imageId: null, chapterFileId: null);
  }

  @override
  Widget build(BuildContext context) {
    final nome = (widget.editora['nome'] as String?) ?? 'Editora';

    return Scaffold(
      appBar: AppBar(title: Text(nome)),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _personagensFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Erro: ${snapshot.error}'));
          }
          final personagens = snapshot.data ?? const [];
          if (personagens.isEmpty) {
            return const Center(
              child: Text(
                'Nenhum personagem ou universo encontrado nesta editora.',
              ),
            );
          }
          final filtered = _query.trim().isEmpty
              ? personagens
              : personagens
                  .where((p) => ((p['nome'] as String?) ?? '')
                      .toLowerCase()
                      .contains(_query.trim().toLowerCase()))
                  .toList();

          return Column(
            children: [
              if (personagens.length > 4)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: 'Filtrar personagens...',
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
                    childAspectRatio: 0.70,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final personagem = filtered[index];
              final cover = _resolveCover(personagem);
              final sagas = (personagem['sagas'] as List<dynamic>?) ?? const [];
              final sagasCount = sagas.length;
              final isDirectSingleSaga = sagasCount == 1 &&
                  (sagas.first as Map)['drive_folder_id'] ==
                      personagem['drive_folder_id'];
              return Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => isDirectSingleSaga
                          ? SagaDetailPage(
                              saga: Map<String, dynamic>.from(
                                sagas.first as Map,
                              ),
                            )
                          : SagasPage(personagem: personagem),
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SmartCover(
                        imageDriveId: cover.imageId,
                        fallbackChapterFileId: cover.chapterFileId,
                        placeholderIcon: Icons.person_outline_rounded,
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
                              (personagem['nome'] as String?) ?? 'Personagem',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                              ),
                            ),
                            if (sagasCount > 0) ...[
                              const SizedBox(height: 2),
                              Text(
                                '$sagasCount ${sagasCount == 1 ? 'saga' : 'sagas'}',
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
