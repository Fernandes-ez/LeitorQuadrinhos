import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/smart_cover.dart';
import 'sagas_page.dart';

/// Lista de personagens/franquias de uma editora com capa automática.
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

  @override
  void initState() {
    super.initState();
    _personagensFuture = _loadPersonagens();
  }

  Future<List<Map<String, dynamic>>> _loadPersonagens() async {
    final rows = await Supabase.instance.client
        .from('personagens')
        .select('*, sagas(capa_drive_id, capitulos(drive_file_id))')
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
              child: Text('Nenhum personagem encontrado nesta editora.'),
            );
          }

          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 190,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.72,
            ),
            itemCount: personagens.length,
            itemBuilder: (context, index) {
              final personagem = personagens[index];
              final cover = _resolveCover(personagem);
              return Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SagasPage(personagem: personagem),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: SmartCover(
                          imageDriveId: cover.imageId,
                          fallbackChapterFileId: cover.chapterFileId,
                          placeholderIcon: Icons.person_outline_rounded,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          (personagem['nome'] as String?) ?? 'Personagem',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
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
