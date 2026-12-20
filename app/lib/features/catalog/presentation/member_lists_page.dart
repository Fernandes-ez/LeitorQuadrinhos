import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/smart_cover.dart';
import 'saga_detail_page.dart';

/// Listas curadas pelos próprios membros do clube (estilo Letterboxd).
class MemberListsPage extends StatefulWidget {
  const MemberListsPage({super.key});

  @override
  State<MemberListsPage> createState() => _MemberListsPageState();
}

class _MemberListsPageState extends State<MemberListsPage> {
  final _client = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _future;

  String get _uid => _client.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    _future = _loadLists();
  }

  Future<List<Map<String, dynamic>>> _loadLists() async {
    final rows = await _client
        .from('listas_tematicas')
        .select(
          '*, perfis(nome), listas_sagas(sagas(*, capitulos(drive_file_id)))',
        )
        .eq('is_ordem_leitura', false)
        .order('criado_em', ascending: false);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<void> _createMemberList() async {
    final sagasRaw = await _client
        .from('sagas')
        .select('id, titulo')
        .order('titulo', ascending: true)
        .limit(200);
    if (!mounted) return;
    final sagas = (sagasRaw as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final selected = <String>{};

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Nova Lista Curada'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: 'Nome da lista'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(labelText: 'Descrição'),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 200,
                  child: ListView.builder(
                    itemCount: sagas.length,
                    itemBuilder: (_, i) {
                      final s = sagas[i];
                      final id = s['id'] as String;
                      return CheckboxListTile(
                        dense: true,
                        value: selected.contains(id),
                        title: Text(
                          (s['titulo'] as String?) ?? 'Saga',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onChanged: (v) {
                          setDialogState(() {
                            if (v == true) {
                              selected.add(id);
                            } else {
                              selected.remove(id);
                            }
                          });
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Criar'),
            ),
          ],
        ),
      ),
    );

    if (ok != true ||
        titleCtrl.text.trim().isEmpty ||
        selected.isEmpty ||
        _uid.isEmpty) {
      return;
    }

    final created = await _client
        .from('listas_tematicas')
        .insert({
          'titulo': titleCtrl.text.trim(),
          'descricao': descCtrl.text.trim(),
          'criado_por': _uid,
          'is_ordem_leitura': false,
        })
        .select('id')
        .single();

    await _client.from('listas_sagas').insert(
      selected
          .map((sid) => {'lista_id': created['id'], 'saga_id': sid})
          .toList(),
    );
    if (mounted) setState(() => _future = _loadLists());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Listas da Comunidade')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createMemberList,
        icon: const Icon(Icons.playlist_add_rounded),
        label: const Text('Nova Lista'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final listas = snapshot.data ?? const [];
          if (listas.isEmpty) {
            return const Center(
              child: Text('Nenhuma lista criada ainda.'),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
            itemCount: listas.length,
            itemBuilder: (_, idx) {
              final l = listas[idx];
              final autor = (l['perfis'] as Map?)?['nome'] as String?;
              final links = (l['listas_sagas'] as List<dynamic>?) ?? const [];
              final sagas = links
                  .map((e) => (e as Map)['sagas'])
                  .whereType<Map>()
                  .map((s) => Map<String, dynamic>.from(s))
                  .toList();

              return Card(
                margin: const EdgeInsets.only(bottom: 14),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        (l['titulo'] as String?) ?? 'Lista',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (autor != null)
                        Text(
                          'por $autor • ${sagas.length} saga(s)',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      if (((l['descricao'] as String?) ?? '').isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          l['descricao'] as String,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ],
                      if (sagas.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 110,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: sagas.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 8),
                            itemBuilder: (_, sIdx) {
                              final saga = sagas[sIdx];
                              return InkWell(
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => SagaDetailPage(saga: saga),
                                  ),
                                ),
                                child: SizedBox(
                                  width: 74,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: SmartCover(
                                      imageDriveId:
                                          saga['capa_drive_id'] as String?,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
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
