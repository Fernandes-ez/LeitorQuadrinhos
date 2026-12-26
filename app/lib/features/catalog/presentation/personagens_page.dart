import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/smart_cover.dart';
import 'saga_detail_page.dart';
import 'sagas_page.dart';

/// Página de uma editora: sagas e eventos no topo, personagens embaixo.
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
        .select('*, sagas(*, capitulos(drive_file_id))')
        .eq('editora_id', widget.editora['id'] as String)
        .order('nome', ascending: true)
        .order('ordem_leitura', referencedTable: 'sagas', ascending: true)
        .order('titulo', referencedTable: 'sagas', ascending: true)
        .order('numero', referencedTable: 'sagas.capitulos', ascending: true);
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
          return EditoraView(personagens: snapshot.data ?? const []);
        },
      ),
    );
  }
}

/// Conteúdo da página da editora, com o filtro.
class EditoraView extends StatefulWidget {
  const EditoraView({super.key, required this.personagens});

  final List<Map<String, dynamic>> personagens;

  @override
  State<EditoraView> createState() => _EditoraViewState();
}

class _EditoraViewState extends State<EditoraView> {
  /// O resto fica em "Ver todas".
  static const _shelfCount = 20;

  String _query = '';

  bool _matches(Map<String, dynamic> row, String key) =>
      foldText((row[key] as String?) ?? '').contains(foldText(_query.trim()));

  static List<Map<String, dynamic>> _sagasOf(Map<String, dynamic> p) => [
    for (final s in (p['sagas'] as List<dynamic>?) ?? const [])
      Map<String, dynamic>.from(s as Map),
  ];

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
    if (widget.personagens.isEmpty) {
      return const Center(
        child: Text('Nenhum personagem ou universo encontrado nesta editora.'),
      );
    }
    final colecao = widget.personagens.where(isSagaCollection).firstOrNull;
    final todasSagas = colecao == null
        ? const <Map<String, dynamic>>[]
        : _sagasOf(colecao);
    final sagas = todasSagas.where((s) => _matches(s, 'titulo')).toList();
    final personagens = widget.personagens
        .where((p) => !isSagaCollection(p) && _matches(p, 'nome'))
        .toList();
    final margin = pageMargin(context);

    return Column(
      children: [
        if (widget.personagens.length > 4 || todasSagas.length > 4)
          Padding(
            padding: EdgeInsets.fromLTRB(margin, 12, margin, 4),
            child: TextField(
              decoration: InputDecoration(
                hintText: todasSagas.isEmpty
                    ? 'Filtrar personagens...'
                    : 'Filtrar sagas e personagens...',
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
          child: sagas.isEmpty && personagens.isEmpty
              ? MessageState(
                  title: 'Nada com “${_query.trim()}”',
                  message: 'Confira a grafia ou tente só uma palavra do nome.',
                )
              : CustomScrollView(
                  slivers: [
                    if (sagas.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: SectionHeader(
                          'Sagas e eventos',
                          action: 'Ver todas (${todasSagas.length})',
                          onAction: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => SagasPage(personagem: colecao!),
                            ),
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: SagaShelf(
                          itemCount: sagas.length.clamp(0, _shelfCount),
                          itemBuilder: (context, i) => SagaCard(
                            saga: sagas[i],
                            subtitle: countLabel(
                              (sagas[i]['capitulos'] as List<dynamic>?)
                                      ?.length ??
                                  0,
                              'edição',
                              'edições',
                            ),
                          ),
                        ),
                      ),
                      if (personagens.isNotEmpty)
                        const SliverToBoxAdapter(
                          child: SectionHeader('Personagens'),
                        ),
                    ],
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        margin,
                        sagas.isEmpty ? 16 : 0,
                        margin,
                        16,
                      ),
                      sliver: SliverGrid.builder(
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 190,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 12,
                              childAspectRatio: 0.70,
                            ),
                        itemCount: personagens.length,
                        itemBuilder: (context, i) =>
                            _card(context, personagens[i]),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> personagem) {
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
  }
}
