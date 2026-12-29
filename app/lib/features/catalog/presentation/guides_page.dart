import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../library/data/library_service.dart';
import 'reading_order_page.dart';

/// Todos os guias de leitura e listas temáticas.
class GuidesPage extends StatelessWidget {
  const GuidesPage({super.key, required this.listas});

  final List<Map<String, dynamic>> listas;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Guias e listas')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [GuideTiles(listas: listas)],
            ),
          ),
        ),
      ),
    );
  }
}

class GuideTiles extends StatelessWidget {
  const GuideTiles({super.key, required this.listas});

  final List<Map<String, dynamic>> listas;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final (i, l) in listas.indexed) ...[
          if (i > 0) const SizedBox(height: 10),
          _GuideTile(lista: l),
        ],
      ],
    );
  }
}

class _GuideTile extends StatelessWidget {
  const _GuideTile({required this.lista});

  final Map<String, dynamic> lista;

  @override
  Widget build(BuildContext context) {
    final sagas = LibraryService.sagasOfList(lista);
    final edicoes = LibraryService.guideCount(lista);
    final guia = edicoes > 0;
    return Material(
      color: AppTheme.surfaceCard,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => guia
                ? ReadingOrderPage(lista: lista)
                : _ListaPage(lista: lista, sagas: sagas),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              SizedBox(
                width: 84,
                height: 84,
                child: sagas.isEmpty
                    ? const Icon(
                        Icons.format_list_numbered_rounded,
                        size: 32,
                        color: AppTheme.textMuted,
                      )
                    : Stack(
                        children: [
                          for (final (i, s)
                              in sagas
                                  .take(3)
                                  .toList()
                                  .indexed
                                  .toList()
                                  .reversed)
                            Positioned(
                              left: i * 14,
                              child: Container(
                                foregroundDecoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: AppTheme.surfaceCard,
                                    width: 1.5,
                                  ),
                                ),
                                child: SagaCover(saga: s, width: 56, radius: 8),
                              ),
                            ),
                        ],
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (lista['titulo'] as String?) ?? 'Lista',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      guia
                          ? 'Guia com a ordem certa de '
                                '${countLabel(edicoes, 'edição', 'edições')}'
                          : 'Lista de '
                                '${countLabel(sagas.length, 'saga', 'sagas')}',
                      style: const TextStyle(
                        fontSize: 14,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppTheme.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListaPage extends StatelessWidget {
  const _ListaPage({required this.lista, required this.sagas});

  final Map<String, dynamic> lista;
  final List<Map<String, dynamic>> sagas;

  @override
  Widget build(BuildContext context) {
    final descricao = (lista['descricao'] as String?)?.trim() ?? '';
    final margin = pageMargin(context);
    return Scaffold(
      appBar: AppBar(title: Text((lista['titulo'] as String?) ?? 'Lista')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: LayoutBuilder(
              builder: (context, box) => CustomScrollView(
                slivers: [
                  if (descricao.isNotEmpty)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(margin, 4, margin, 16),
                      sliver: SliverToBoxAdapter(
                        child: Text(
                          descricao,
                          style: const TextStyle(
                            fontSize: 15,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ),
                    ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(margin, 0, margin, 24),
                    sliver: SliverGrid.builder(
                      gridDelegate: sagaGridDelegate(
                        context,
                        box.maxWidth - margin * 2,
                      ),
                      itemCount: sagas.length,
                      itemBuilder: (context, i) => SagaCard(
                        saga: sagas[i],
                        subtitle: (sagas[i]['autor'] as String?) ?? '',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
