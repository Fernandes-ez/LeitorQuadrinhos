import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/catalog_widgets.dart';
import '../../library/data/library_service.dart';
import '../../search/data/catalog_index.dart';

/// Sagas do acervo com a mesma tag.
class TagSagasPage extends StatefulWidget {
  const TagSagasPage({super.key, required this.tag});

  final String tag;

  @override
  State<TagSagasPage> createState() => _TagSagasPageState();
}

class _TagSagasPageState extends State<TagSagasPage> {
  late Future<List<Json>> _sagas = _load();

  Future<List<Json>> _load() => LibraryService.fetchAll(
    (from, to) => Supabase.instance.client
        .from('sagas')
        .select(
          '*, capitulos(drive_file_id), personagens(editoras(nome, tipo))',
        )
        .contains('tags', [widget.tag])
        .order('titulo', ascending: true)
        .order('id')
        .range(from, to),
  );

  @override
  Widget build(BuildContext context) {
    final margin = pageMargin(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.tag)),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: FutureBuilder(
              future: _sagas,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return MessageState.error(
                    onRetry: () => setState(() {
                      _sagas = _load();
                    }),
                  );
                }
                final sagas = snap.data!;
                return LayoutBuilder(
                  builder: (context, box) => GridView.builder(
                    padding: EdgeInsets.fromLTRB(margin, 8, margin, 24),
                    gridDelegate: sagaGridDelegate(
                      context,
                      box.maxWidth - margin * 2,
                    ),
                    itemCount: sagas.length,
                    itemBuilder: (context, i) => SagaCard(
                      saga: sagas[i],
                      subtitle: CatalogIndex.editoraOf(sagas[i]),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
