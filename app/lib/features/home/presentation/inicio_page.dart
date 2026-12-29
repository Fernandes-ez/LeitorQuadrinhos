import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/club_emblem.dart';
import '../../catalog/presentation/guides_page.dart';
import '../../library/data/library_service.dart';
import '../../reader/presentation/edge_pull_layer.dart' show editionLabel;
import '../../reader/presentation/reader_page.dart';
import '../../requests/presentation/request_edition.dart';

/// Primeira tela: o que ler agora, novidades e sugestões.
class InicioPage extends StatefulWidget {
  const InicioPage({
    super.key,
    required this.userId,
    required this.unreadCount,
    required this.onOpenNotifications,
    required this.onSearch,
  });

  final String userId;
  final int unreadCount;
  final VoidCallback onOpenNotifications;

  /// Abre a busca, em 'hq' ou 'manga' quando a pessoa escolhe um tipo.
  final void Function({String? tipo}) onSearch;

  @override
  State<InicioPage> createState() => InicioPageState();
}

class InicioPageState extends State<InicioPage> {
  final _service = LibraryService();

  List<SagaProgress>? _lendo;
  bool _temHistorico = false;
  bool _failed = false;
  String? _selecionada;
  int _request = 0;

  List<Json> _novas = const [];
  Json? _semana;
  List<Json> _recomendadas = const [];
  List<Json> _listas = const [];
  Map<String, List<Json>> _capas = const {};
  bool _extrasProntos = false;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  /// Atualiza sem esconder o que já está na tela.
  Future<void> refresh() async {
    final request = ++_request;
    await Future.wait([_loadReading(request), _loadExtras(request)]);
  }

  Future<void> _loadReading(int request) async {
    try {
      final all = await _service.loadProgress(recentes: true);
      final hidden = await _service.loadHidden();
      if (!mounted || request != _request) return;
      setState(() {
        _failed = false;
        _temHistorico = all.isNotEmpty;
        _lendo = all
            .where((p) => !p.concluida && !LibraryService.isHidden(p, hidden))
            .toList();
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() => _failed = _lendo == null);
    }
  }

  Future<void> _loadExtras(int request) async {
    // Uma seção que falha some; as outras continuam.
    Future<T> safe<T>(Future<T> future, T fallback) async {
      try {
        return await future;
      } catch (_) {
        return fallback;
      }
    }

    final (novas, semana, recomendadas, listas, capas) = await (
      safe(_service.loadNewEditions(), _novas),
      safe(_service.loadWeeklyPick(), _semana),
      safe(_service.loadRecommendations(), _recomendadas),
      safe(_service.loadThemedLists(), _listas),
      _capas.isEmpty
          ? safe(_service.loadExploreCovers(), _capas)
          : Future.value(_capas),
    ).wait;
    if (!mounted || request != _request) return;
    setState(() {
      _novas = novas;
      _semana = semana;
      _recomendadas = recomendadas;
      _listas = listas;
      _capas = capas;
      _extrasProntos = true;
    });
  }

  Future<void> _read(Json capitulo) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ReaderPage(capitulo: capitulo)),
    );
    await refresh();
  }

  Future<void> _openSaga(Json saga) async {
    await openSaga(context, saga);
    await refresh();
  }

  Future<void> _hide(SagaProgress p) async {
    final messenger = ScaffoldMessenger.of(context);
    await _service.setHidden(p, hidden: true);
    if (!mounted) return;
    setState(() => _lendo = _lendo?.where((e) => e.id != p.id).toList());
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: const Text('Saiu daqui. Seu lugar continua salvo.'),
          persist: false,
          action: SnackBarAction(
            label: 'Desfazer',
            onPressed: () async {
              await _service.setHidden(p, hidden: false);
              if (!mounted) return;
              setState(() => _selecionada = p.id);
              await refresh();
            },
          ),
        ),
      );
  }

  Future<void> _markRead(SagaProgress p) async {
    await _service.markAsRead(p);
    if (mounted) await refresh();
  }

  Future<void> _showOptions(SagaProgress p) async {
    final action = await showModalBottomSheet<VoidCallback>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        Widget option(IconData icon, String label, VoidCallback action) =>
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: Icon(icon),
              title: Text(label),
              onTap: () => Navigator.pop(ctx, action),
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  _title(p.saga),
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
              ),
              option(Icons.list_rounded, 'Ver a saga', () => _openSaga(p.saga)),
              option(
                Icons.check_rounded,
                'Marcar esta edição como lida',
                () => _markRead(p),
              ),
              option(
                Icons.close_rounded,
                'Tirar de Continuar lendo',
                () => _hide(p),
              ),
              const SizedBox(height: 12),
            ],
          ),
        );
      },
    );
    action?.call();
  }

  static String _title(Json saga) => (saga['titulo'] as String?) ?? 'Saga';

  @override
  Widget build(BuildContext context) {
    final wide = isWideLayout(context);
    final margin = pageMargin(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: refresh,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(top: wide ? 32 : 8, bottom: 28),
                children: [
                  if (wide)
                    Padding(
                      padding: EdgeInsets.fromLTRB(margin, 0, margin, 20),
                      child: Text(
                        'Início',
                        style: Theme.of(context).textTheme.headlineLarge
                            ?.copyWith(fontSize: 32),
                      ),
                    )
                  else ...[
                    PageHeader(
                      title: 'Início',
                      actions: [
                        BellButton(
                          count: widget.unreadCount,
                          onPressed: widget.onOpenNotifications,
                        ),
                      ],
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(margin, 16, margin, 24),
                      child: _SearchButton(onTap: () => widget.onSearch()),
                    ),
                  ],
                  ..._content(wide),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(bool wide) {
    final lendo = _lendo;
    if (_failed) return [MessageState.error(onRetry: refresh)];
    if (lendo == null) {
      return const [
        Padding(
          padding: EdgeInsets.all(48),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    final semana = _semana;
    final primeiraVez = !_temHistorico;
    const gap = SizedBox(height: 24);

    final continuar = lendo.isEmpty
        ? null
        : _ContinueReading(
            items: lendo,
            selected: _selecionada,
            onSelect: (p) => setState(() => _selecionada = p.id),
            onRead: (p) => _read(p.atual!),
            onOptions: _showOptions,
          );
    final cartaoSemana = semana == null
        ? null
        : _WeeklyPick(
            pick: semana,
            userId: widget.userId,
            onOpen: () => _openSaga(Json.from(semana['sagas'] as Map)),
            onRead: _read,
          );

    return [
      if (primeiraVez && _extrasProntos) ...[
        _Welcome(pick: semana, onRead: _read, onOpen: _openSaga),
        gap,
      ] else if (wide && continuar != null && cartaoSemana != null) ...[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 3, child: continuar),
            Expanded(flex: 2, child: cartaoSemana),
          ],
        ),
        gap,
      ] else if (continuar != null) ...[
        continuar,
        gap,
      ],
      if (_novas.isNotEmpty) ...[
        const SectionHeader('Novas nas sagas que você segue'),
        SagaShelf(
          itemCount: _novas.length,
          itemBuilder: (context, i) {
            final cap = _novas[i];
            final saga = Json.from(cap['sagas'] as Map);
            return SagaCard(
              saga: saga,
              chapterFileId: cap['drive_file_id'] as String?,
              subtitle:
                  'Edição ${cap['numero']}, '
                  '${relativeDay(cap['criado_em'] as String?)}',
              onTap: () => _openSaga(saga),
            );
          },
        ),
        gap,
      ],
      if (cartaoSemana != null &&
          !primeiraVez &&
          !(wide && continuar != null)) ...[
        cartaoSemana,
        gap,
      ],
      if (_recomendadas.isNotEmpty) ...[
        const SectionHeader('Recomendados para você'),
        SagaShelf(
          itemCount: _recomendadas.length,
          itemBuilder: (context, i) => SagaCard(
            saga: _recomendadas[i],
            subtitle: (_recomendadas[i]['autor'] as String?) ?? '',
            onTap: () => _openSaga(_recomendadas[i]),
          ),
        ),
        gap,
      ],
      if (_listas.isNotEmpty) ...[
        SectionHeader(
          'Guias e listas',
          action: _listas.length > 3 ? 'Ver tudo' : null,
          onAction: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => GuidesPage(listas: _listas),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: pageMargin(context)),
          child: GuideTiles(listas: _listas.take(3).toList()),
        ),
        gap,
      ],
      const SectionHeader('Explorar o acervo'),
      _Explore(capas: _capas, onSearch: widget.onSearch),
      RequestEditionPrompt(
        'Sentiu falta de alguma edição?',
        padding: EdgeInsets.fromLTRB(
          pageMargin(context),
          32,
          pageMargin(context),
          0,
        ),
      ),
    ];
  }
}

/// Título das telas principais no celular, com o emblema do clube.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.actions = const []});

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 20, right: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            const ClubEmblem(size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontSize: 26),
                ),
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

class _SearchButton extends StatelessWidget {
  const _SearchButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surfaceElevated,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: const Row(
            children: [
              Icon(Icons.search_rounded, color: AppTheme.textMuted),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Buscar no acervo',
                  style: TextStyle(fontSize: 16, color: AppTheme.textMuted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ContinueReading extends StatelessWidget {
  const _ContinueReading({
    required this.items,
    required this.selected,
    required this.onSelect,
    required this.onRead,
    required this.onOptions,
  });

  final List<SagaProgress> items;
  final String? selected;
  final ValueChanged<SagaProgress> onSelect;
  final ValueChanged<SagaProgress> onRead;
  final ValueChanged<SagaProgress> onOptions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final margin = pageMargin(context);
    final p = items.where((e) => e.id == selected).firstOrNull ?? items.first;
    final outras = items.where((e) => e.id != p.id).toList();
    final atual = p.atual!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Continuar lendo'),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: margin),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.topCenter,
                  child: InkWell(
                    onTap: () => onRead(p),
                    child: SagaCover(
                      saga: p.saga,
                      width: 132,
                      radius: 14,
                      chapterFileId: atual['drive_file_id'] as String?,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                InicioPageState._title(p.saga),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.headlineMedium?.copyWith(
                                  fontSize: 27,
                                  height: 1.15,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Opções desta leitura',
                            onPressed: () => onOptions(p),
                            icon: const Icon(Icons.more_vert_rounded),
                            color: AppTheme.textMuted,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        editionOfTotal(p),
                        style: const TextStyle(fontSize: 15),
                      ),
                      Text(
                        p.pagina == null
                            ? 'Próxima da saga'
                            : 'Página ${p.pagina}',
                        style: const TextStyle(
                          fontSize: 14,
                          color: AppTheme.textMuted,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Spacer(),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: FilledButton(
                          onPressed: () => onRead(p),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          child: Text(p.pagina == null ? 'Ler' : 'Continuar'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (outras.isNotEmpty) ...[
          const SizedBox(height: 16),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: margin),
            child: Row(
              children: [
                for (final (i, o) in outras.indexed) ...[
                  if (i > 0) const SizedBox(width: 12),
                  _ReadingChip(progress: o, onTap: () => onSelect(o)),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// "Edição 3 de 8", ou só "Edição 11" quando a numeração não é sequencial.
String editionOfTotal(SagaProgress p) {
  final label = editionLabel(p.atual!);
  final numero = p.atual!['numero'];
  return numero is num && numero <= p.total && p.total > 1
      ? '$label de ${p.total}'
      : label;
}

class _ReadingChip extends StatelessWidget {
  const _ReadingChip({required this.progress, required this.onTap});

  final SagaProgress progress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cap = progress.atual!;
    final pagina = progress.pagina;
    return SizedBox(
      width: 216,
      child: Material(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                SagaCover(
                  saga: progress.saga,
                  width: 44,
                  radius: 6,
                  chapterFileId: cap['drive_file_id'] as String?,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        InicioPageState._title(progress.saga),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        pagina == null
                            ? 'Ed. ${cap['numero']}, por começar'
                            : 'Ed. ${cap['numero']}, página $pagina',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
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

class _WeeklyPick extends StatelessWidget {
  const _WeeklyPick({
    required this.pick,
    required this.userId,
    required this.onOpen,
    required this.onRead,
  });

  final Json pick;
  final String userId;
  final VoidCallback onOpen;
  final ValueChanged<Json> onRead;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final saga = Json.from(pick['sagas'] as Map);
    final descricao = (pick['descricao'] as String?)?.trim() ?? '';
    final destaque = (pick['titulo_destaque'] as String?)?.trim() ?? '';
    final proxima = pick['proxima'] as Json?;
    final membros = (pick['progresso_membros'] as List<Json>);
    final eu = membros.where((m) => m['usuario_id'] == userId);
    final mostrados = [
      ...membros.where((m) => m['usuario_id'] != userId).take(4),
      ...eu,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          destaque.isEmpty || destaque == 'Leitura da Semana'
              ? 'Leitura da semana'
              : destaque,
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: pageMargin(context)),
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  onTap: onOpen,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        SagaCover(saga: saga, width: 64, radius: 8),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                InicioPageState._title(saga),
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontSize: 21,
                                  height: 1.25,
                                ),
                              ),
                              if (descricao.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  descricao,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    color: AppTheme.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                for (final m in mostrados)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: _memberRow(m, m['usuario_id'] == userId),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: OutlinedButton(
                    onPressed: proxima == null ? onOpen : () => onRead(proxima),
                    style: secondaryButtonStyle,
                    child: Text(
                      proxima == null
                          ? 'Ver a saga'
                          : 'Ler a edição ${proxima['numero']}',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _memberRow(Json m, bool isMe) {
    final lidas = (m['capitulos_concluidos'] as num?)?.toInt() ?? 0;
    final total = (m['total_capitulos'] as num?)?.toInt() ?? 0;
    final nome = ((m['nome'] as String?) ?? 'Membro').trim();
    final peso = isMe ? FontWeight.w700 : FontWeight.w500;
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(
            isMe ? 'Você' : nome.split(' ').first,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, fontWeight: peso),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ThinProgress(total == 0 ? 0 : lidas / total, strong: isMe),
        ),
        const SizedBox(width: 10),
        Text(
          '$lidas de $total',
          style: TextStyle(
            fontSize: 14,
            fontWeight: peso,
            color: AppTheme.textMuted,
          ),
        ),
      ],
    );
  }
}

final secondaryButtonStyle = OutlinedButton.styleFrom(
  foregroundColor: AppTheme.textPrimary,
  side: const BorderSide(color: Color(0xFF474E63)),
  minimumSize: const Size(56, 48),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
  textStyle: const TextStyle(
    fontFamily: 'Barlow',
    fontSize: 15,
    fontWeight: FontWeight.w600,
  ),
);

/// Para quem ainda não leu nada: convida para a leitura do clube.
class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.pick,
    required this.onRead,
    required this.onOpen,
  });

  final Json? pick;
  final ValueChanged<Json> onRead;
  final ValueChanged<Json> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semana = pick;
    final proxima = semana?['proxima'] as Json?;
    final saga = semana == null ? null : Json.from(semana['sagas'] as Map);
    final lendo = ((semana?['progresso_membros'] as List<Json>?) ?? const [])
        .where((m) => ((m['capitulos_concluidos'] as num?) ?? 0) > 0)
        .length;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: pageMargin(context)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Por onde você quer começar?',
            style: theme.textTheme.headlineLarge?.copyWith(
              fontSize: 32,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Escolha uma leitura. Depois, ela fica aqui para você voltar em '
            'um toque.',
            style: TextStyle(fontSize: 16, color: AppTheme.textMuted),
          ),
          if (saga != null) ...[
            const SizedBox(height: 16),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.topCenter,
                    child: SagaCover(saga: saga, width: 132, radius: 14),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'O clube está lendo',
                          style: TextStyle(
                            fontSize: 14,
                            color: AppTheme.textMuted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          InicioPageState._title(saga),
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontSize: 27,
                            height: 1.15,
                          ),
                        ),
                        if (lendo > 0) ...[
                          const SizedBox(height: 8),
                          Text(
                            lendo == 1
                                ? '1 pessoa já começou.'
                                : '$lendo pessoas já começaram.',
                            style: const TextStyle(
                              fontSize: 14,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        const Spacer(),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 320),
                          child: FilledButton(
                            onPressed: () => proxima == null
                                ? onOpen(saga)
                                : onRead(proxima),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                            child: const Text('Ler junto'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Explore extends StatelessWidget {
  const _Explore({required this.capas, required this.onSearch});

  final Map<String, List<Json>> capas;
  final void Function({String? tipo}) onSearch;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: pageMargin(context)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _tile('HQs', 'hq')),
          const SizedBox(width: 12),
          Expanded(child: _tile('Mangás', 'manga')),
        ],
      ),
    );
  }

  Widget _tile(String label, String tipo) {
    final sagas = capas[tipo] ?? const [];
    return Material(
      color: AppTheme.surfaceCard,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onSearch(tipo: tipo),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sagas.length == 3)
              Row(
                children: [
                  for (final s in sagas)
                    Expanded(child: SagaCover(saga: s, radius: 0)),
                ],
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
