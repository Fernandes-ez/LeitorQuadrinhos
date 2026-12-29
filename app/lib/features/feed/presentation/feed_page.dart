import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/sheets.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../home/presentation/inicio_page.dart' show PageHeader;
import '../../profile/presentation/public_profile_page.dart';
import '../data/feed_service.dart';
import 'compose_page.dart';
import 'post_card.dart';

/// O que o clube está comentando, a votação da semana e as leituras do mês.
class FeedPage extends StatefulWidget {
  const FeedPage({
    super.key,
    required this.userName,
    required this.unreadCount,
    required this.onOpenNotifications,
  });

  final String userName;
  final int unreadCount;
  final VoidCallback onOpenNotifications;

  @override
  State<FeedPage> createState() => FeedPageState();
}

class FeedPageState extends State<FeedPage> {
  final _service = FeedService();
  List<FeedPost>? _posts;
  Poll? _poll;
  List<Json>? _ranking;
  bool _failed = false;
  bool _soQuemSigo = false;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() =>
      Future.wait([_loadPosts(), _loadPoll(), _loadRanking()]);

  Future<void> _loadPosts() async {
    final filtro = _soQuemSigo;
    try {
      final posts = await _service.loadPosts(soQuemSigo: filtro);
      if (!mounted || filtro != _soQuemSigo) return;
      setState(() {
        _posts = posts;
        _failed = false;
      });
    } catch (_) {
      if (mounted && filtro == _soQuemSigo) {
        setState(() => _failed = _posts == null);
      }
    }
  }

  Future<void> _loadPoll() async {
    try {
      final poll = await _service.loadPoll();
      if (mounted) setState(() => _poll = poll);
    } catch (_) {
      // Sem a votação, o resto do Feed continua.
    }
  }

  Future<void> _loadRanking() async {
    try {
      final ranking = await _service.loadRanking();
      if (mounted) setState(() => _ranking = ranking);
    } catch (_) {
      // Sem o ranking, o resto do Feed continua.
    }
  }

  Future<void> _vote(PollOption o) async {
    final poll = _poll!;
    final novo = poll.meuVoto == o.id ? null : o.id;
    setState(
      () => _poll = Poll(
        id: poll.id,
        titulo: poll.titulo,
        meuVoto: novo,
        opcoes: [
          for (final x in poll.opcoes)
            PollOption(
              id: x.id,
              saga: x.saga,
              votos:
                  x.votos -
                  (x.id == poll.meuVoto ? 1 : 0) +
                  (x.id == novo ? 1 : 0),
            ),
        ],
      ),
    );
    try {
      await _service.vote(poll.id, novo);
    } catch (_) {
      if (!mounted) return;
      setState(() => _poll = poll);
      showMessage(context, 'Não deu para votar. Tente de novo.');
    }
  }

  Future<void> _compose() async {
    final publicou = await Navigator.of(context)
        .push(MaterialPageRoute<bool>(builder: (_) => const ComposePage()));
    if (publicou != true || !mounted) return;
    showMessage(context, 'Publicado no Feed.');
    await _loadPosts();
  }

  void _showRanking() => showAppSheet<void>(
    context,
    builder: (_) => _Ranking(rows: _ranking, uid: _service.uid),
  );

  @override
  Widget build(BuildContext context) {
    final wide = isWideLayout(context);
    final margin = pageMargin(context);
    final compose = Padding(
      padding: EdgeInsets.symmetric(horizontal: margin),
      child: _ComposeButton(name: widget.userName, onTap: _compose),
    );
    final poll = _poll == null
        ? null
        : Padding(
            padding: EdgeInsets.symmetric(horizontal: margin),
            child: _PollCard(poll: _poll!, onVote: _vote),
          );
    final filtro = PillRow<bool>(
      options: const {false: 'Clube todo', true: 'Quem eu sigo'},
      selected: _soQuemSigo,
      onSelected: (v) {
        setState(() {
          _soQuemSigo = v;
          _posts = null;
          _failed = false;
        });
        _loadPosts();
      },
    );

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: refresh,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 1200 : 680),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: CustomScrollView(
                            slivers: [
                              SliverList.list(
                                children: [
                                  Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      margin,
                                      32,
                                      margin,
                                      20,
                                    ),
                                    child: Text(
                                      'Feed',
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineLarge
                                          ?.copyWith(fontSize: 32),
                                    ),
                                  ),
                                  compose,
                                  const SizedBox(height: 20),
                                  filtro,
                                  const SizedBox(height: 16),
                                ],
                              ),
                              _postList(margin),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 400,
                          child: ListView(
                            padding: const EdgeInsets.only(top: 88, bottom: 40),
                            children: [
                              if (poll != null) ...[
                                poll,
                                const SizedBox(height: 24),
                              ],
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: margin,
                                ),
                                child: _Panel(
                                  child: _Ranking(
                                    rows: _ranking,
                                    uid: _service.uid,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverList.list(
                          children: [
                            const SizedBox(height: 8),
                            PageHeader(
                              title: 'Feed',
                              actions: [
                                IconButton(
                                  tooltip: 'Leituras do mês no clube',
                                  icon: const Icon(Icons.leaderboard_outlined),
                                  onPressed: _showRanking,
                                ),
                                BellButton(
                                  count: widget.unreadCount,
                                  onPressed: widget.onOpenNotifications,
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            compose,
                            const SizedBox(height: 20),
                            if (poll != null) ...[
                              poll,
                              const SizedBox(height: 20),
                            ],
                            filtro,
                            const SizedBox(height: 16),
                          ],
                        ),
                        _postList(margin),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _postList(double margin) {
    final posts = _posts;
    if (posts == null || posts.isEmpty) {
      return SliverToBoxAdapter(
        child: _failed
            ? MessageState.error(
                onRetry: () {
                  setState(() => _failed = false);
                  refresh();
                },
              )
            : posts == null
            ? const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              )
            : _soQuemSigo
            ? const MessageState(
                title: 'Nada de quem você segue',
                message:
                    'Siga pessoas do clube pelo perfil delas para ver os '
                    'posts aqui.',
              )
            : MessageState(
                title: 'O Feed está vazio',
                message: 'Conte ao clube o que você está lendo.',
                action: 'Publicar',
                onAction: _compose,
              ),
      );
    }
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(margin, 0, margin, 28),
      sliver: SliverList.builder(
        itemCount: posts.length,
        itemBuilder: (_, i) => PostCard(
          key: ValueKey(posts[i].id),
          post: posts[i],
          onDeleted: () {
            if (mounted) setState(() => _posts!.remove(posts[i]));
          },
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppTheme.surfaceCard,
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
}

class _ComposeButton extends StatelessWidget {
  const _ComposeButton({required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: AppTheme.surfaceElevated,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            ExcludeSemantics(child: UserAvatar(name: name, radius: 17)),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'O que você está lendo?',
                style: TextStyle(fontSize: 16, color: AppTheme.textMuted),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _PollCard extends StatelessWidget {
  const _PollCard({required this.poll, required this.onVote});

  final Poll poll;
  final ValueChanged<PollOption> onVote;

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(poll.titulo, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            '${countLabel(poll.total, 'voto', 'votos')}. '
            '${poll.meuVoto == null ? 'Toque para votar.' : 'Toque em outra para trocar o seu.'}',
            style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
          ),
          for (final o in poll.opcoes) ...[
            const SizedBox(height: 8),
            _option(o),
          ],
        ],
      ),
    );
  }

  Widget _option(PollOption o) {
    final meu = o.id == poll.meuVoto;
    final parte = poll.total == 0 ? 0.0 : o.votos / poll.total;
    return Semantics(
      button: true,
      selected: meu,
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            width: 2,
            color: meu ? AppTheme.textPrimary : const Color(0xFF2B3040),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onVote(o),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
            child: Row(
              children: [
                SagaCover(saga: o.saga, width: 44, radius: 7),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              (o.saga['titulo'] as String?) ?? 'Saga',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                height: 1.3,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${(parte * 100).round()}%',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ThinProgress(parte, strong: meu),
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

const _meses = [
  'Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho', //
  'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro',
];

class _Ranking extends StatelessWidget {
  const _Ranking({required this.rows, required this.uid});

  final List<Json>? rows;
  final String uid;

  @override
  Widget build(BuildContext context) {
    final lidas = rows
        ?.where((r) => ((r['capitulos_mes'] as num?) ?? 0) > 0)
        .toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${_meses[DateTime.now().month - 1]} no clube',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        Text(
          lidas == null
              ? 'Não deu para carregar agora.'
              : lidas.isEmpty
              ? 'Ninguém terminou uma edição neste mês ainda.'
              : 'Edições lidas neste mês',
          style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
        ),
        const SizedBox(height: 8),
        for (final (i, r) in (lidas ?? const <Json>[]).indexed)
          _row(context, i, r),
      ],
    );
  }

  Widget _row(BuildContext context, int i, Json r) {
    final id = r['usuario_id'] as String;
    final nome = (r['nome'] as String?) ?? 'Membro';
    final eu = id == uid;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PublicProfilePage(userId: id, initialName: nome),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 32,
              child: Text(
                '${i + 1}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textMuted,
                ),
              ),
            ),
            UserAvatar(name: nome),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                eu ? 'Você' : nome,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: eu ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ),
            Text(
              '${r['capitulos_mes']}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}
