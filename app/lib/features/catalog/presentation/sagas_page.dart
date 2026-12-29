import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';

/// Lista de sagas/arcos de um personagem.
class SagasPage extends StatefulWidget {
  const SagasPage({super.key, required this.personagem});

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

  @override
  Widget build(BuildContext context) {
    final nome = isSagaCollection(widget.personagem)
        ? 'Sagas e eventos'
        : (widget.personagem['nome'] as String?) ?? 'Personagem';

    return Scaffold(
      appBar: AppBar(title: Text(nome)),
      body: SafeArea(
        top: false,
        child: FutureBuilder<List<Map<String, dynamic>>>(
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
                      .where(
                        (s) => ((s['titulo'] as String?) ?? '')
                            .toLowerCase()
                            .contains(_query.trim().toLowerCase()),
                      )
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
                  child: LayoutBuilder(
                    builder: (context, box) => GridView.builder(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                      gridDelegate: sagaGridDelegate(
                        context,
                        box.maxWidth - 40,
                      ),
                      itemCount: filtered.length,
                      itemBuilder: (context, i) {
                        final n =
                            (filtered[i]['capitulos'] as List?)?.length ?? 0;
                        return SagaCard(
                          saga: filtered[i],
                          subtitle: n == 0
                              ? ''
                              : countLabel(n, 'edição', 'edições'),
                        );
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
