import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/catalog_widgets.dart';
import '../../reader/presentation/reader_page.dart';

/// Páginas que a pessoa marcou no leitor, com as notas dela.
Future<void> showSavedMomentsSheet(BuildContext context) async {
  final cap = await showModalBottomSheet<(Map<String, dynamic>, int)>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _SavedMoments(),
  );
  if (cap == null || !context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ReaderPage(capitulo: cap.$1, initialPage: cap.$2),
    ),
  );
}

class _SavedMoments extends StatefulWidget {
  const _SavedMoments();

  @override
  State<_SavedMoments> createState() => _SavedMomentsState();
}

class _SavedMomentsState extends State<_SavedMoments> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = Supabase.instance.client;
    return client
        .from('marcadores_leitura')
        .select('id, pagina, nota, criado_em, capitulos(*, sagas(titulo))')
        .eq('usuario_id', client.auth.currentUser?.id ?? '')
        .order('criado_em', ascending: false)
        .limit(200);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.65,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Momentos marcados',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Expanded(
              child: FutureBuilder(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return SingleChildScrollView(
                      child: MessageState.error(
                        onRetry: () => setState(() {
                          _future = _load();
                        }),
                      ),
                    );
                  }
                  final list = snapshot.data!
                      .where((m) => m['capitulos'] is Map)
                      .toList();
                  if (list.isEmpty) {
                    return const SingleChildScrollView(
                      child: MessageState(
                        title: 'Nenhum momento marcado',
                        message:
                            'Toque em Marcar durante a leitura para '
                            'guardar uma página.',
                      ),
                    );
                  }
                  return ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) => _tile(context, list[i]),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, Map<String, dynamic> m) {
    final cap = Map<String, dynamic>.from(m['capitulos'] as Map);
    final saga = (cap['sagas'] as Map?)?['titulo'] as String?;
    final nota = ((m['nota'] as String?) ?? '').trim();
    final pagina = (m['pagina'] as num?)?.toInt() ?? 1;
    final lugar = 'Edição ${cap['numero']}, página $pagina';
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      leading: const Icon(Icons.bookmark_rounded),
      title: Text(saga ?? 'Saga', maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        nota.isEmpty ? lugar : '$lugar\n$nota',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => Navigator.pop(context, (cap, pagina)),
    );
  }
}
