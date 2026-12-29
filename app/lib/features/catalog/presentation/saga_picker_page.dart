import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../library/data/library_service.dart';
import '../../search/data/catalog_index.dart';

/// Busca no acervo para escolher uma saga. Devolve nulo se a pessoa voltar.
Future<Json?> pickSaga(BuildContext context, {required String title}) =>
    Navigator.of(context).push(
      MaterialPageRoute<Json>(builder: (_) => _SagaPickerPage(title: title)),
    );

class _SagaPickerPage extends StatefulWidget {
  const _SagaPickerPage({required this.title});

  final String title;

  @override
  State<_SagaPickerPage> createState() => _SagaPickerPageState();
}

class _SagaPickerPageState extends State<_SagaPickerPage> {
  late Future<CatalogIndex> _index = CatalogIndex.load();
  String _query = '';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: TextField(
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: (v) => setState(() => _query = v),
                    decoration: const InputDecoration(
                      hintText: 'Buscar saga ou autor',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                  ),
                ),
                Expanded(
                  child: FutureBuilder(
                    future: _index,
                    builder: (context, snap) {
                      if (snap.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snap.hasError) {
                        return MessageState.error(
                          onRetry: () => setState(() {
                            _index = CatalogIndex.load();
                          }),
                        );
                      }
                      final index = snap.data!;
                      final sagas = _query.trim().isEmpty
                          ? index.sagas
                          : index.search(_query).sagas;
                      if (sagas.isEmpty) {
                        return MessageState(
                          title: 'Nada encontrado',
                          message:
                              'Nenhuma saga combina com "${_query.trim()}".',
                        );
                      }
                      return ListView.builder(
                        itemCount: sagas.length,
                        itemBuilder: (context, i) {
                          final s = sagas[i];
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 4,
                            ),
                            leading: SagaCover(saga: s, width: 40, radius: 6),
                            title: Text((s['titulo'] as String?) ?? 'Saga'),
                            subtitle: Text(
                              CatalogIndex.editoraOf(s),
                              style: const TextStyle(color: AppTheme.textMuted),
                            ),
                            onTap: () => Navigator.pop(context, s),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
