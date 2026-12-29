import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/smart_cover.dart';
import '../../catalog/presentation/personagens_page.dart';
import '../../catalog/presentation/sagas_page.dart';
import '../../library/data/library_service.dart' show Json;
import '../../reader/presentation/edge_pull_layer.dart' show editionTitle;
import '../../reader/presentation/reader_page.dart';
import '../../requests/presentation/request_edition.dart';
import '../data/catalog_index.dart';

/// Busca única em HQs e mangás: sagas, personagens, editoras e edições.
class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.onAccentColorChanged,
    this.initialTipo,
    this.autofocus = false,
    this.embedded = false,
  });

  final ValueChanged<Color> onAccentColorChanged;

  /// 'hq', 'manga' ou nulo para os dois.
  final String? initialTipo;
  final bool autofocus;

  /// Dentro do menu lateral, sem botão de voltar.
  final bool embedded;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  static const _recentKey = 'buscas_recentes';
  static const _previewCount = 6;

  final _controller = TextEditingController();
  Timer? _debounce;
  CatalogIndex? _index;
  bool _failed = false;
  late String? _tipo = widget.initialTipo;
  List<String> _recentes = const [];
  List<Json> _edicoes = const [];
  bool _buscandoEdicoes = false;
  int _request = 0;
  final _abertos = <String>{};

  String get _query => _controller.text.trim();

  @override
  void initState() {
    super.initState();
    _load();
    SharedPreferences.getInstance().then((p) {
      if (mounted) {
        setState(() => _recentes = p.getStringList(_recentKey) ?? const []);
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    try {
      final index = await CatalogIndex.load(refresh: refresh);
      if (!mounted) return;
      setState(() {
        _index = index;
        _failed = false;
      });
      _onChanged();
    } catch (_) {
      if (mounted) setState(() => _failed = _index == null);
    }
  }

  void _onChanged() {
    _debounce?.cancel();
    final request = ++_request;
    final query = _query;
    final index = _index;
    setState(() {
      _abertos.clear();
      _edicoes = const [];
      _buscandoEdicoes = index != null && query.length > 1;
    });
    if (index == null || query.length < 2) return;
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      var edicoes = const <Json>[];
      try {
        edicoes = await index.searchEditions(query, tipo: _tipo);
      } catch (_) {
        // As sagas já aparecem; sem rede, só as edições ficam de fora.
      }
      if (!mounted || request != _request) return;
      setState(() {
        _edicoes = edicoes;
        _buscandoEdicoes = false;
      });
    });
  }

  void _search(String text) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _onChanged();
  }

  Future<void> _saveRecents(List<String> recentes) async {
    setState(() => _recentes = recentes);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_recentKey, recentes);
  }

  void _remember() {
    final query = _query;
    if (query.length < 2) return;
    _saveRecents(
      [
        query,
        ..._recentes.where((r) => foldText(r) != foldText(query)),
      ].take(6).toList(),
    );
  }

  Future<void> _open(Widget page) async {
    FocusScope.of(context).unfocus();
    _remember();
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Future<void> _openEditora(Json editora) async {
    widget.onAccentColorChanged(
      AppTheme.parseHexColor(editora['cor_destaque'] as String?),
    );
    await _open(PersonagensPage(editora: editora));
    widget.onAccentColorChanged(AppTheme.defaultAccent);
  }

  Future<void> _openSaga(Json saga) async {
    FocusScope.of(context).unfocus();
    _remember();
    await openSaga(context, saga);
  }

  Future<void> _openPersonagem(Json personagem) async {
    final sagas = personagem['sagas'] as List<Json>;
    if (sagas.length == 1) return _openSaga(sagas.first);
    await _open(SagasPage(personagem: personagem));
  }

  @override
  Widget build(BuildContext context) {
    final margin = pageMargin(context);
    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.embedded)
                  Padding(
                    padding: EdgeInsets.fromLTRB(margin, 32, margin, 20),
                    child: Text(
                      'Buscar',
                      style: Theme.of(context).textTheme.headlineLarge
                          ?.copyWith(fontSize: 32),
                    ),
                  ),
                Padding(
                  padding: widget.embedded
                      ? EdgeInsets.symmetric(horizontal: margin)
                      : const EdgeInsets.fromLTRB(4, 8, 20, 0),
                  child: Row(
                    children: [
                      if (!widget.embedded) const BackButton(),
                      Expanded(child: _field()),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                PillRow<String?>(
                  options: const {null: 'Tudo', 'hq': 'HQs', 'manga': 'Mangás'},
                  selected: _tipo,
                  onSelected: (t) {
                    _tipo = t;
                    _onChanged();
                  },
                ),
                const SizedBox(height: 8),
                Expanded(child: _body(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _field() {
    return TextField(
      controller: _controller,
      autofocus: widget.autofocus,
      textInputAction: TextInputAction.search,
      onChanged: (_) => _onChanged(),
      onSubmitted: (_) => _remember(),
      style: const TextStyle(fontSize: 16),
      decoration: InputDecoration(
        hintText: 'Saga, personagem, autor…',
        hintStyle: const TextStyle(fontSize: 16, color: AppTheme.textMuted),
        fillColor: AppTheme.surfaceElevated,
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Limpar busca',
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => _search(''),
              ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final index = _index;
    if (_failed) {
      return SingleChildScrollView(child: MessageState.error(onRetry: _load));
    }
    if (index == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return _query.isEmpty ? _browse(context, index) : _results(context, index);
  }

  Widget _title(String text, {int? count, Widget? trailing}) => Padding(
    padding: EdgeInsets.symmetric(horizontal: pageMargin(context)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text.rich(
                TextSpan(
                  text: text,
                  children: [
                    if (count != null)
                      TextSpan(
                        text: ' $count',
                        style: const TextStyle(color: AppTheme.textMuted),
                      ),
                  ],
                ),
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontSize: 21),
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );

  Widget _browse(BuildContext context, CatalogIndex index) {
    final margin = pageMargin(context);
    final editoras = index.editorasDe(_tipo);
    final sagas = index.sagasDe(_tipo);
    final secao = EdgeInsets.fromLTRB(margin, 0, margin, 16);
    final emGrade = _tipo != null;

    return LayoutBuilder(
      builder: (context, box) => RefreshIndicator(
        onRefresh: () => _load(refresh: true),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            if (_recentes.isNotEmpty && !emGrade)
              SliverList.list(
                children: [
                  _title(
                    'Buscas recentes',
                    trailing: TextButton(
                      onPressed: () => _saveRecents(const []),
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.textMuted,
                      ),
                      child: const Text('Limpar'),
                    ),
                  ),
                  for (final r in _recentes)
                    ListTile(
                      contentPadding: EdgeInsets.only(
                        left: margin,
                        right: margin - 12,
                      ),
                      minTileHeight: 48,
                      leading: const Icon(
                        Icons.history_rounded,
                        size: 20,
                        color: AppTheme.textMuted,
                      ),
                      title: Text(r),
                      onTap: () => _search(r),
                      trailing: IconButton(
                        tooltip: 'Tirar $r das buscas recentes',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        color: AppTheme.textMuted,
                        onPressed: () => _saveRecents(
                          _recentes.where((e) => e != r).toList(),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
              ),
            if (editoras.isNotEmpty) ...[
              SliverToBoxAdapter(child: _title('Editoras')),
              SliverPadding(
                padding: secao,
                sliver: SliverGrid.builder(
                  gridDelegate: _editoraGrid(context),
                  itemCount: editoras.length,
                  itemBuilder: (context, i) => _EditoraTile(
                    editora: editoras[i],
                    onTap: () => _openEditora(editoras[i]),
                  ),
                ),
              ),
            ],
            if (index.assuntos.isNotEmpty && !emGrade)
              SliverList.list(
                children: [
                  _title('Assuntos'),
                  Padding(padding: secao, child: _assuntos(index)),
                ],
              ),
            if (emGrade) ...[
              SliverToBoxAdapter(
                child: _title(
                  _tipo == 'manga' ? 'Mangás' : 'HQs',
                  count: sagas.length,
                ),
              ),
              if (sagas.isEmpty)
                const SliverToBoxAdapter(
                  child: MessageState(
                    title: 'Nada por aqui ainda',
                    message:
                        'As sagas aparecem depois que o acervo é '
                        'sincronizado.',
                  ),
                ),
              _sagaGrid(sagas, box.maxWidth),
            ] else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(margin, 0, margin, 24),
                sliver: SliverToBoxAdapter(
                  child: Material(
                    color: AppTheme.surfaceCard,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      minTileHeight: 56,
                      title: const Text(
                        'Ver todas as sagas, de A a Z',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        color: AppTheme.textMuted,
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _AllSagasPage(sagas: index.sagas),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _sagaGrid(List<Json> sagas, double width) {
    final margin = pageMargin(context);
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(margin, 0, margin, 24),
      sliver: SliverGrid.builder(
        gridDelegate: sagaGridDelegate(context, width - margin * 2),
        itemCount: sagas.length,
        itemBuilder: (context, i) => SagaCard(
          saga: sagas[i],
          subtitle: CatalogIndex.editoraOf(sagas[i]),
        ),
      ),
    );
  }

  SliverGridDelegate _editoraGrid(BuildContext context) =>
      SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 280,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        mainAxisExtent: 24 + MediaQuery.textScalerOf(context).scale(48),
      );

  Widget _assuntos(CatalogIndex index) => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: [
      for (final t in index.assuntos)
        OutlinedButton(
          onPressed: () => _search(t),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppTheme.textPrimary,
            side: const BorderSide(color: Color(0xFF474E63)),
            shape: const StadiumBorder(),
            minimumSize: const Size(48, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16),
          ),
          child: Text(t),
        ),
    ],
  );

  Widget _results(BuildContext context, CatalogIndex index) {
    final margin = pageMargin(context);
    final m = index.search(_query, tipo: _tipo);
    final vazio =
        m.sagas.isEmpty && m.personagens.isEmpty && m.editoras.isEmpty;

    if (vazio && _edicoes.isEmpty) {
      if (_buscandoEdicoes) {
        return const Center(child: CircularProgressIndicator());
      }
      return ListView(
        children: [
          MessageState(
            title: 'Nada com “$_query”',
            message: [
              'Confira a grafia ou tente só uma palavra do título.',
              if (_tipo != null)
                'Você está vendo só ${_tipo == 'hq' ? 'HQs' : 'mangás'}.',
            ].join(' '),
            action: _tipo == null ? null : 'Buscar em tudo',
            onAction: () {
              _tipo = null;
              _onChanged();
            },
          ),
          RequestEditionPrompt(
            'Quer ver “$_query” no acervo?',
            titulo: _query,
            padding: EdgeInsets.fromLTRB(margin, 0, margin, 28),
          ),
          if (index.assuntos.isNotEmpty) ...[
            _title('Ou procure por assunto'),
            Padding(
              padding: EdgeInsets.fromLTRB(margin, 0, margin, 24),
              child: _assuntos(index),
            ),
          ],
        ],
      );
    }

    final secoes = [
      if (m.sagas.isNotEmpty)
        _group(
          'Sagas',
          m.sagas,
          (s) => _ResultTile(
            cover: SagaCover(saga: s, width: 56, radius: 8),
            title: (s['titulo'] as String?) ?? 'Saga',
            subtitle: [
              (s['autor'] as String?) ?? '',
              CatalogIndex.editoraOf(s),
            ].where((t) => t.trim().isNotEmpty).join(', '),
            tipo: CatalogIndex.tipoOf(s),
            onTap: () => _openSaga(s),
          ),
        ),
      if (m.personagens.isNotEmpty)
        _group('Personagens', m.personagens, (p) {
          final sagas = p['sagas'] as List<Json>;
          return _ResultTile(
            cover: SizedBox.square(
              dimension: 48,
              child: ClipOval(
                child: SmartCover(
                  imageDriveId:
                      (p['icone_drive_id'] as String?) ??
                      sagas.first['capa_drive_id'] as String?,
                  fallbackChapterFileId: firstChapterFileId(sagas.first),
                  placeholderIcon: Icons.person_outline_rounded,
                ),
              ),
            ),
            title: (p['nome'] as String?) ?? 'Personagem',
            subtitle: countLabel(sagas.length, 'saga', 'sagas'),
            tipo: CatalogIndex.tipoOf(sagas.first),
            onTap: () => _openPersonagem(p),
          );
        }),
      if (m.editoras.isNotEmpty)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _title('Editoras', count: m.editoras.length),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.symmetric(horizontal: margin),
              gridDelegate: _editoraGrid(context),
              itemCount: m.editoras.length,
              itemBuilder: (context, i) => _EditoraTile(
                editora: m.editoras[i],
                onTap: () => _openEditora(m.editoras[i]),
              ),
            ),
          ],
        ),
      if (_edicoes.isNotEmpty)
        _group('Edições', _edicoes, (c) {
          final saga = Json.from(c['sagas'] as Map);
          return _ResultTile(
            cover: SagaCover(
              saga: saga,
              width: 48,
              radius: 8,
              chapterFileId: c['drive_file_id'] as String?,
            ),
            title: editionTitle(c) ?? 'Edição ${c['numero']}',
            subtitle: '${saga['titulo']}, edição ${c['numero']}',
            tipo: index.tipoById(c['saga_id'] as String) ?? 'hq',
            onTap: () => _open(ReaderPage(capitulo: c)),
          );
        }),
    ];

    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: 24),
      child: isWideLayout(context)
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final lado in [0, 1])
                  Expanded(
                    child: Column(
                      children: [
                        for (final (i, s) in secoes.indexed)
                          if (i % 2 == lado) s,
                      ],
                    ),
                  ),
              ],
            )
          : Column(children: secoes),
    );
  }

  Widget _group(String title, List<Json> rows, Widget Function(Json) tile) {
    final aberto = _abertos.contains(title);
    final mostrados = aberto ? rows : rows.take(_previewCount).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(title, count: rows.length),
        for (final r in mostrados) tile(r),
        if (mostrados.length < rows.length)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: pageMargin(context) - 12),
            child: TextButton(
              onPressed: () => setState(() => _abertos.add(title)),
              style: TextButton.styleFrom(
                foregroundColor: AppTheme.textPrimary,
                minimumSize: const Size(48, 48),
              ),
              child: Text('Mostrar mais ${rows.length - mostrados.length}'),
            ),
          ),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({
    required this.cover,
    required this.title,
    required this.subtitle,
    required this.tipo,
    required this.onTap,
  });

  final Widget cover;
  final String title;
  final String subtitle;
  final String tipo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: pageMargin(context),
          vertical: 8,
        ),
        child: Row(
          children: [
            cover,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        color: AppTheme.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              tipo == 'manga' ? 'Mangá' : 'HQ',
              style: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// Fundo claro para que logos escuros continuem visíveis.
class _EditoraTile extends StatelessWidget {
  const _EditoraTile({required this.editora, required this.onTap});

  final Json editora;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final logo = (editora['logo_drive_id'] as String?) ?? '';
    return Material(
      color: AppTheme.textPrimary,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              if (logo.isNotEmpty) ...[
                SizedBox.square(
                  dimension: 40,
                  child: SmartCover(imageDriveId: logo, fit: BoxFit.contain),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (editora['nome'] as String?) ?? 'Editora',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.bgInk,
                      ),
                    ),
                    Text(
                      countLabel(
                        (editora['total'] as int?) ?? 0,
                        'saga',
                        'sagas',
                      ),
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF4A5064),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AllSagasPage extends StatelessWidget {
  const _AllSagasPage({required this.sagas});

  final List<Json> sagas;

  @override
  Widget build(BuildContext context) {
    final margin = pageMargin(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Todas as sagas')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: LayoutBuilder(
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
            ),
          ),
        ),
      ),
    );
  }
}
