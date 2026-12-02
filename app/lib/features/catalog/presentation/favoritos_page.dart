import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/chapter_cover.dart';
import '../../../shared/widgets/drive_image.dart';
import 'saga_detail_page.dart';

enum _FavFilter { amei, queroLer, curti }

/// Aba de favoritos: exibe sagas marcadas com ❤️ Amei, 👍 Curti ou Quero Ler.
class FavoritosPage extends StatefulWidget {
  const FavoritosPage({super.key});

  @override
  State<FavoritosPage> createState() => _FavoritosPageState();
}

class _FavoritosPageState extends State<FavoritosPage> {
  final _client = Supabase.instance.client;
  _FavFilter _filter = _FavFilter.amei;
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return const [];

    final rows = await _client
        .from('avaliacoes')
        .select('nota, favorito, sagas(*, capitulos(drive_file_id, numero))')
        .eq('usuario_id', userId)
        .order('atualizado_em', ascending: false);

    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  void _refresh() => setState(() => _future = _load());

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: SegmentedButton<_FavFilter>(
            segments: const [
              ButtonSegment(value: _FavFilter.amei, label: Text('❤️ Amei')),
              ButtonSegment(
                  value: _FavFilter.queroLer, label: Text('Quero Ler')),
              ButtonSegment(value: _FavFilter.curti, label: Text('👍 Curti')),
            ],
            selected: {_filter},
            onSelectionChanged: (s) => setState(() => _filter = s.first),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('Erro: ${snapshot.error}'));
              }

              final all = snapshot.data ?? const [];
              final filtered = all.where((row) {
                final nota = row['nota'] as int?;
                final fav = (row['favorito'] as bool?) ?? false;
                return switch (_filter) {
                  _FavFilter.amei => nota == 2,
                  _FavFilter.queroLer => fav,
                  _FavFilter.curti => nota == 1,
                };
              }).toList();

              if (filtered.isEmpty) {
                return const Center(
                  child: Text('Nenhuma saga marcada nesta categoria ainda.'),
                );
              }

              return RefreshIndicator(
                onRefresh: () async => _refresh(),
                child: GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 190,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.66,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final saga = Map<String, dynamic>.from(
                      filtered[index]['sagas'] as Map,
                    );
                    final caps =
                        (saga['capitulos'] as List<dynamic>?) ?? const [];
                    final firstFileId = caps.isNotEmpty
                        ? (caps.first as Map)['drive_file_id'] as String?
                        : null;
                    final capaId = saga['capa_drive_id'] as String?;

                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => SagaDetailPage(saga: saga),
                            ),
                          );
                          _refresh();
                        },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            capaId != null
                                ? DriveImage(fileId: capaId)
                                : firstFileId != null
                                    ? ChapterCover(
                                        driveFileId: firstFileId,
                                        numero: '?',
                                      )
                                    : const DriveImage(fileId: null),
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
                              child: Text(
                                (saga['titulo'] as String?) ?? 'Saga',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  height: 1.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
