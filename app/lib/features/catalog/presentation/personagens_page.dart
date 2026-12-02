import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/drive_image.dart';
import 'sagas_page.dart';

/// Lista de personagens/franquias de uma editora.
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
        .select()
        .eq('editora_id', widget.editora['id'] as String)
        .order('nome', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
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
              childAspectRatio: 0.82,
            ),
            itemCount: personagens.length,
            itemBuilder: (context, index) {
              final personagem = personagens[index];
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
                        child: DriveImage(
                          fileId: personagem['icone_drive_id'] as String?,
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
