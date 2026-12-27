import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/message_field.dart';
import '../../../shared/widgets/sheets.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../../shared/widgets/work_card.dart';
import '../../catalog/presentation/saga_picker_page.dart';
import '../../home/presentation/inicio_page.dart' show secondaryButtonStyle;
import '../../library/data/library_service.dart' show LibraryService;
import '../../profile/presentation/public_profile_page.dart';
import '../../reader/presentation/edge_pull_layer.dart'
    show editionLabel, editionTitle;
import '../../reader/presentation/reader_page.dart';
import '../data/chat_service.dart';
import '../data/chat_timeline.dart';
import 'chat_groups_page.dart' show GroupIcon;
import 'people_picker.dart';

/// Conversa em tela cheia, no celular.
class ChatRoomPage extends StatelessWidget {
  const ChatRoomPage({super.key, required this.grupo});

  final Json grupo;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ChatRoom(
      grupo: grupo,
      showBack: true,
      onLeft: () => Navigator.of(context).pop(),
    ),
  );
}

/// Mensagens de uma conversa ou grupo, com a leitura conjunta no topo.
class ChatRoom extends StatefulWidget {
  const ChatRoom({
    super.key,
    required this.grupo,
    required this.onLeft,
    this.onRead,
    this.showBack = false,
  });

  final Json grupo;

  /// A pessoa saiu do grupo.
  final VoidCallback onLeft;

  /// As mensagens foram marcadas como vistas.
  final VoidCallback? onRead;
  final bool showBack;

  @override
  State<ChatRoom> createState() => _ChatRoomState();
}

class _ChatRoomState extends State<ChatRoom> {
  final _client = Supabase.instance.client;
  final _service = ChatService();
  final _texto = TextEditingController();
  final _foco = FocusNode();
  final _scroll = ScrollController();

  StreamSubscription<List<Json>>? _stream;
  Timer? _retry;
  int _limit = 200;

  /// Da mais nova para a mais antiga; nula até a primeira resposta.
  List<Json>? _messages;

  /// Mensagens enviadas daqui, até chegarem pelo canal ao vivo.
  final _sent = <String, Json>{};
  final _deleted = <String>{};
  bool _failed = false;

  List<Json> _members = const [];
  bool _membersLoaded = false;

  /// Até quando a pessoa já tinha visto a conversa ao abrir.
  String? _seenAt;
  String? _firstNewId;
  int _newCount = 0;
  bool _newLineReady = false;
  String? _lastMarkedId;

  final _people = <String, Json>{};
  final _sagas = <String, Json>{};
  final _editions = <String, Json>{};
  final _requested = <String>{};

  SharedReading? _shared;
  bool _sharedOpen = false;
  Json? _replyingTo;
  bool _sending = false;
  bool _showJump = false;

  String get _id => widget.grupo['id'] as String;
  bool get _isDm => widget.grupo['is_dm'] == true;
  String get _uid => _service.uid;
  bool get _isAdmin =>
      _members.any((m) => m['usuario_id'] == _uid && m['papel'] == 'admin');

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadMembers();
    _loadShared();
    _subscribe();
  }

  @override
  void dispose() {
    _retry?.cancel();
    _stream?.cancel();
    _texto.dispose();
    _foco.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _subscribe() {
    _retry?.cancel();
    _stream?.cancel();
    _stream = _service
        .watch(_id, limit: _limit)
        .listen(
          _onMessages,
          onError: (Object _) {
            if (!mounted) return;
            setState(() => _failed = _messages == null);
            _stream?.cancel();
            _retry = Timer(const Duration(seconds: 15), _subscribe);
          },
        );
  }

  void _onMessages(List<Json> rows) {
    if (!mounted) return;
    final ids = {for (final m in rows) m['id']};
    _sent.removeWhere((id, _) => ids.contains(id));
    final todas =
        [
          ..._sent.values,
          ...rows,
        ].where((m) => !_deleted.contains(m['id'])).toList()..sort(
          (a, b) =>
              (b['criado_em'] as String).compareTo(a['criado_em'] as String),
        );
    setState(() {
      _messages = todas;
      _failed = false;
    });
    _markNewLine();
    _loadDetails(todas);
    final ultima = todas.firstOrNull?['id'] as String?;
    if (_membersLoaded && ultima != _lastMarkedId) _markRead(ultima);
  }

  Future<void> _markRead(String? ultima) async {
    _lastMarkedId = ultima;
    try {
      await _service.markRead(_id);
      if (mounted) widget.onRead?.call();
    } catch (_) {
      // Só o contador de novas fica atrasado.
    }
  }

  /// A linha de novas é decidida uma vez, ao abrir, e não anda depois.
  void _markNewLine() {
    final messages = _messages;
    if (_newLineReady || messages == null || !_membersLoaded) return;
    _newLineReady = true;
    final visto = DateTime.tryParse(_seenAt ?? '');
    if (visto == null) return;
    final novas = messages
        .where(
          (m) =>
              m['usuario_id'] != _uid &&
              DateTime.parse(m['criado_em'] as String).isAfter(visto),
        )
        .toList();
    if (novas.isEmpty) return;
    setState(() {
      _firstNewId = novas.last['id'] as String;
      _newCount = novas.length;
    });
  }

  Future<void> _loadMembers() async {
    try {
      final rows = await _service.loadMembers(_id);
      if (!mounted) return;
      setState(() {
        _members = rows;
        for (final m in rows) {
          _people[m['usuario_id'] as String] = Json.from(
            (m['perfis'] as Map?) ?? const {},
          );
        }
        if (!_membersLoaded) {
          _seenAt =
              rows
                      .where((m) => m['usuario_id'] == _uid)
                      .firstOrNull?['ultimo_acesso_em']
                  as String?;
        }
      });
    } catch (_) {
      // Os nomes também chegam com as mensagens.
    }
    if (!mounted) return;
    _membersLoaded = true;
    _markNewLine();
    if (_messages case final m?) _markRead(m.firstOrNull?['id'] as String?);
  }

  Future<void> _loadShared() async {
    try {
      final shared = await _service.loadSharedReading(_id);
      if (mounted) setState(() => _shared = shared);
    } catch (_) {
      // Sem a leitura conjunta, a conversa continua.
    }
  }

  /// Busca nomes, sagas e edições citadas que ainda não conhece.
  Future<void> _loadDetails(List<Json> messages) async {
    Set<String> faltam(String key, Map<String, Json> known) => {
      for (final m in messages)
        if (m[key] case final String id
            when !known.containsKey(id) && _requested.add('$key $id'))
          id,
    };
    final pessoas = faltam('usuario_id', _people);
    final sagas = faltam('saga_id', _sagas);
    final edicoes = faltam('capitulo_id', _editions);
    Future<void> busca(
      String tabela,
      String campos,
      Set<String> ids,
      Map<String, Json> destino,
    ) async {
      if (ids.isEmpty) return;
      final rows = await _client
          .from(tabela)
          .select(campos)
          .inFilter('id', ids.toList());
      for (final r in rows) {
        destino[r['id'] as String] = r;
      }
    }

    try {
      await Future.wait([
        busca('perfis', 'id, nome, avatar_url', pessoas, _people),
        busca('sagas', '*, capitulos(drive_file_id)', sagas, _sagas),
        busca('capitulos', '*, sagas(*)', edicoes, _editions),
      ]);
      if (mounted) setState(() {});
    } catch (_) {
      // Tenta de novo na próxima mensagem.
      _requested.removeAll([
        for (final id in pessoas) 'usuario_id $id',
        for (final id in sagas) 'saga_id $id',
        for (final id in edicoes) 'capitulo_id $id',
      ]);
    }
  }

  void _onScroll() {
    final longe = _scroll.offset > 400;
    if (longe != _showJump) setState(() => _showJump = longe);
    final total = _messages?.length ?? 0;
    if (total >= _limit &&
        _scroll.offset > _scroll.position.maxScrollExtent - 300) {
      _limit += 200;
      _subscribe();
    }
  }

  Future<void> _send({Json? saga, Json? edicao}) async {
    final texto = _texto.text.trim();
    if (_sending || (texto.isEmpty && saga == null)) return;
    setState(() => _sending = true);
    try {
      final nova = await _service.send(
        _id,
        texto: texto.isEmpty ? null : texto,
        sagaId: saga?['id'] as String?,
        capituloId: edicao?['id'] as String?,
        replyToId: _replyingTo?['id'] as String?,
      );
      if (!mounted) return;
      _texto.clear();
      _replyingTo = null;
      if (!(_messages ?? const []).any((m) => m['id'] == nova['id'])) {
        _sent[nova['id'] as String] = nova;
      }
      _onMessages([
        for (final m in _messages ?? const <Json>[])
          if (!_sent.containsKey(m['id'])) m,
      ]);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } catch (_) {
      if (mounted) showMessage(context, 'Não deu para enviar. Tente de novo.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _delete(Json m) async {
    final ok = await confirmAction(
      context,
      title: 'Apagar para todos?',
      message: 'A mensagem some da conversa para todas as pessoas.',
      confirmLabel: 'Apagar',
    );
    if (!ok) return;
    try {
      await _service.deleteMessage(m['id'] as String);
      _deleted.add(m['id'] as String);
      _sent.remove(m['id']);
      if (mounted) setState(() => _messages?.removeWhere((x) => x == m));
    } catch (_) {
      if (mounted) showMessage(context, 'Não deu para apagar. Tente de novo.');
    }
  }

  void _reply(Json m) {
    setState(() => _replyingTo = m);
    _foco.requestFocus();
  }

  String _name(String? id) => id == _uid
      ? 'Você'
      : (_people[id]?['nome'] as String?) ??
            (_isDm ? widget.grupo['_dmPeerName'] as String? : null) ??
            'Membro';

  void _openProfile(String id) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PublicProfilePage(userId: id, initialName: _name(id)),
    ),
  );

  /// O que a mensagem diz, em uma linha.
  String _summary(Json m) {
    final texto = (m['texto'] as String?) ?? '';
    if (texto.isNotEmpty) return texto;
    final edicao = _editions[m['capitulo_id']];
    final saga = edicao?['sagas'] as Map? ?? _sagas[m['saga_id']];
    return [
      (saga?['titulo'] as String?) ?? 'Indicação',
      if (edicao != null) editionLabel(edicao).toLowerCase(),
    ].join(', ');
  }

  void _showMenu(Json m) {
    final autor = m['usuario_id'] as String;
    final minha = autor == _uid;
    final texto = (m['texto'] as String?) ?? '';
    showActionSheet(
      context,
      header: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _name(autor),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            Text(
              _summary(m),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, height: 1.4),
            ),
          ],
        ),
      ),
      actions: [
        (
          icon: Icons.reply_rounded,
          label: 'Responder',
          detail: null,
          onTap: () => _reply(m),
        ),
        if (texto.isNotEmpty)
          (
            icon: Icons.copy_rounded,
            label: 'Copiar o texto',
            detail: null,
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: texto));
              if (mounted) showMessage(context, 'Texto copiado.');
            },
          ),
        if (!minha)
          (
            icon: Icons.person_outline_rounded,
            label: 'Ver o perfil de ${_name(autor)}',
            detail: null,
            onTap: () => _openProfile(autor),
          ),
        if (minha || (_isAdmin && !_isDm))
          (
            icon: Icons.delete_outline_rounded,
            label: 'Apagar para todos',
            detail: null,
            onTap: () => _delete(m),
          ),
      ],
    );
  }

  Future<void> _recommend() async {
    final saga = await pickSaga(context, title: 'Indicar uma saga');
    if (saga == null || !mounted) return;
    final edicoes = LibraryService()
        .loadChapters([saga['id'] as String])
        .then(
          (l) => l
            ..sort(
              (a, b) => (a['numero'] as num).compareTo(b['numero'] as num),
            ),
        );
    edicoes.ignore();
    // Vazio quer dizer a saga toda.
    final escolha = await showAppSheet<Json>(
      context,
      builder: (ctx) => _EditionSheet(saga: saga, edicoes: edicoes),
    );
    if (escolha == null || !mounted) return;
    _sagas[saga['id'] as String] ??= saga;
    await _send(saga: saga, edicao: escolha.isEmpty ? null : escolha);
  }

  Future<void> _chooseShared() async {
    final saga = await pickSaga(context, title: 'Ler qual saga juntos?');
    if (saga != null) await _setShared(saga['id'] as String);
  }

  Future<void> _setShared(String? sagaId) async {
    try {
      await _service.setSharedReading(_id, sagaId);
      if (mounted && sagaId == null) setState(() => _shared = null);
      await _loadShared();
    } catch (_) {
      if (mounted) showMessage(context, 'Não deu para salvar. Tente de novo.');
    }
  }

  void _sharedOptions() => showActionSheet(
    context,
    title: 'Leitura conjunta',
    actions: [
      (
        icon: Icons.menu_book_rounded,
        label: 'Ver a saga',
        detail: null,
        onTap: () => openSaga(context, _shared!.saga),
      ),
      (
        icon: Icons.swap_horiz_rounded,
        label: 'Trocar a saga',
        detail: null,
        onTap: _chooseShared,
      ),
      (
        icon: Icons.close_rounded,
        label: 'Encerrar a leitura conjunta',
        detail: 'O progresso de cada um continua guardado',
        onTap: () => _setShared(null),
      ),
    ],
  );

  void _showMembers() => showAppSheet<void>(
    context,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          countLabel(_members.length, 'pessoa', 'pessoas'),
          style: Theme.of(ctx).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        for (final m in _members)
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: 56,
            leading: UserAvatar(
              name: _name(m['usuario_id'] as String),
              avatarUrl: (m['perfis'] as Map?)?['avatar_url'] as String?,
            ),
            title: Text(_name(m['usuario_id'] as String)),
            subtitle: m['papel'] == 'admin'
                ? const Text(
                    'Cuida do grupo',
                    style: TextStyle(color: AppTheme.textMuted),
                  )
                : null,
            onTap: () {
              Navigator.pop(ctx);
              _openProfile(m['usuario_id'] as String);
            },
          ),
      ],
    ),
  );

  Future<void> _invite() async {
    final dentro = {for (final m in _members) m['usuario_id']};
    final admin = _isAdmin;
    final pessoa = await showAppSheet<Json>(
      context,
      builder: (ctx) => PeopleSheet(
        title: 'Chamar quem?',
        where: (p) =>
            !dentro.contains(p['id']) && (admin || p['_mutual'] == true),
        emptyMessage: admin
            ? 'Todas as pessoas do clube já estão aqui.'
            : 'Você pode chamar quem segue você de volta. Não há ninguém '
                  'assim fora do grupo.',
        onPick: (p) => Navigator.pop(ctx, p),
      ),
    );
    if (pessoa == null) return;
    try {
      await _service.addMembers(_id, [pessoa['id'] as String]);
      if (!mounted) return;
      showMessage(context, '${pessoa['nome']} entrou no grupo.');
      await _loadMembers();
    } catch (_) {
      if (mounted) showMessage(context, 'Não deu para chamar. Tente de novo.');
    }
  }

  Future<void> _leave() async {
    final ok = await confirmAction(
      context,
      title: 'Sair do grupo?',
      message: 'Você deixa de ver as mensagens deste grupo.',
      confirmLabel: 'Sair',
    );
    if (!ok) return;
    try {
      await _service.leave(_id);
      if (mounted) widget.onLeft();
    } catch (_) {
      if (mounted) showMessage(context, 'Não deu para sair. Tente de novo.');
    }
  }

  void _options() => showActionSheet(
    context,
    title: _title,
    actions: [
      if (_shared == null)
        (
          icon: Icons.menu_book_rounded,
          label: 'Começar uma leitura conjunta',
          detail: 'Todos veem até onde cada um leu',
          onTap: _chooseShared,
        )
      else
        (
          icon: Icons.menu_book_rounded,
          label: 'Trocar ou encerrar a leitura conjunta',
          detail: null,
          onTap: _sharedOptions,
        ),
      if (_isDm) ...[
        if (widget.grupo['_dmPeerId'] case final String id)
          (
            icon: Icons.person_outline_rounded,
            label: 'Ver o perfil',
            detail: null,
            onTap: () => _openProfile(id),
          ),
      ] else ...[
        (
          icon: Icons.group_outlined,
          label: 'Ver as pessoas',
          detail: null,
          onTap: _showMembers,
        ),
        (
          icon: Icons.person_add_alt_1_outlined,
          label: 'Chamar alguém',
          detail: null,
          onTap: _invite,
        ),
        (
          icon: Icons.logout_rounded,
          label: 'Sair do grupo',
          detail: null,
          onTap: _leave,
        ),
      ],
    ],
  );

  String get _title => _isDm
      ? (widget.grupo['_dmPeerName'] as String?) ?? 'Conversa'
      : (widget.grupo['nome'] as String?) ?? 'Grupo';

  String get _subtitle {
    if (_isDm) return 'Só vocês dois veem';
    final outros = [
      for (final m in _members)
        if (m['usuario_id'] != _uid)
          _name(m['usuario_id'] as String).split(' ').first,
    ];
    if (_members.isEmpty) return 'Grupo';
    if (outros.length <= 3) return joinNames([...outros, 'você']);
    return '${outros.take(2).join(', ')} e mais ${outros.length - 1}';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _header(),
        if (_shared case final s?) _sharedBar(s),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(child: _list()),
              if (_showJump)
                Positioned(
                  right: 14,
                  bottom: 12,
                  child: IconButton(
                    tooltip: 'Ir para a mensagem mais nova',
                    onPressed: () => _scroll.animateTo(
                      0,
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: AppTheme.surfaceElevated,
                      minimumSize: const Size(48, 48),
                    ),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  ),
                ),
            ],
          ),
        ),
        if (_replyingTo case final m?) _replyBar(m),
        MessageField(
          controller: _texto,
          focusNode: _foco,
          hint: 'Mensagem',
          sending: _sending,
          onSend: _send,
          leading: IconButton(
            tooltip: 'Indicar uma saga ou edição',
            icon: const Icon(Icons.add_rounded, size: 26),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: _sending ? null : _recommend,
          ),
        ),
      ],
    );
  }

  Widget _header() => ColoredBox(
    color: AppTheme.surfaceCard,
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(widget.showBack ? 4 : 16, 8, 8, 8),
        child: Row(
          children: [
            if (widget.showBack) const BackButton(),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: _isDm
                    ? switch (widget.grupo['_dmPeerId']) {
                        final String id => () => _openProfile(id),
                        _ => null,
                      }
                    : _showMembers,
                child: Row(
                  children: [
                    if (_isDm)
                      UserAvatar(
                        name: _title,
                        avatarUrl:
                            (widget.grupo['_dmPeerAvatar'] ??
                                    _people[widget
                                        .grupo['_dmPeerId']]?['avatar_url'])
                                as String?,
                      )
                    else
                      GroupIcon(grupo: widget.grupo, size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontSize: 17),
                          ),
                          Text(
                            _subtitle,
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
            IconButton(
              tooltip: _isDm ? 'Opções da conversa' : 'Opções do grupo',
              icon: const Icon(Icons.more_vert_rounded),
              onPressed: _options,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _sharedBar(SharedReading s) {
    final proxima = s.proxima;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
      decoration: const BoxDecoration(
        color: AppTheme.surfaceCard,
        border: Border(bottom: BorderSide(color: AppTheme.borderHairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SagaCover(
                saga: s.saga,
                width: 36,
                radius: 6,
                chapterFileId: s.capa,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  button: true,
                  expanded: _sharedOpen,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => setState(() => _sharedOpen = !_sharedOpen),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Leitura conjunta',
                            style: TextStyle(
                              fontSize: 13,
                              color: AppTheme.textMuted,
                            ),
                          ),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  (s.saga['titulo'] as String?) ?? 'Saga',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                _sharedOpen
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                size: 20,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (proxima != null) ...[
                const SizedBox(width: 12),
                OutlinedButton(
                  style: secondaryButtonStyle,
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ReaderPage(capitulo: proxima),
                      ),
                    );
                    if (mounted) await _loadShared();
                  },
                  child: Text('Ler a ${proxima['numero']}'),
                ),
              ],
            ],
          ),
          if (_sharedOpen) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.28,
              ),
              child: SingleChildScrollView(
                child: Column(
                  children: [for (final p in s.progresso) _progress(p)],
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _sharedOptions,
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.textMuted,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(48, 44),
                ),
                child: const Text('Trocar ou encerrar'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _progress(Json p) {
    final lidas = (p['capitulos_concluidos'] as num?)?.toInt() ?? 0;
    final total = (p['total_capitulos'] as num?)?.toInt() ?? 0;
    final eu = p['usuario_id'] == _uid;
    final style = TextStyle(
      fontSize: 14,
      fontWeight: eu ? FontWeight.w700 : FontWeight.w500,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text(
              eu ? 'Você' : (p['nome'] as String?) ?? 'Membro',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ThinProgress(total == 0 ? 0 : lidas / total, strong: eu),
          ),
          SizedBox(
            width: 76,
            child: Text(
              '$lidas de $total',
              textAlign: TextAlign.right,
              style: style.copyWith(color: AppTheme.textMuted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _replyBar(Json m) => Container(
    color: AppTheme.surfaceCard,
    padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
    child: Row(
      children: [
        const Icon(Icons.reply_rounded, size: 20, color: AppTheme.textMuted),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                m['usuario_id'] == _uid
                    ? 'Respondendo a você'
                    : 'Respondendo a ${_name(m['usuario_id'] as String)}',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                _summary(m),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Cancelar a resposta',
          icon: const Icon(Icons.close_rounded, size: 20),
          onPressed: () => setState(() => _replyingTo = null),
        ),
      ],
    ),
  );

  Widget _list() {
    final messages = _messages;
    if (messages == null) {
      return _failed
          ? Center(
              child: SingleChildScrollView(
                child: MessageState.error(
                  onRetry: () {
                    setState(() => _failed = false);
                    _subscribe();
                  },
                ),
              ),
            )
          : const Center(child: CircularProgressIndicator());
    }
    if (messages.isEmpty) {
      return const Center(
        child: SingleChildScrollView(
          child: MessageState(
            title: 'Nenhuma mensagem ainda',
            message: 'Escreva a primeira.',
          ),
        ),
      );
    }
    final porId = {for (final m in messages) m['id'] as String: m};
    final entries = buildTimeline(
      messages.reversed.toList(),
      firstNewId: _firstNewId,
      newCount: _newCount,
    );
    return LayoutBuilder(
      builder: (context, box) => ListView.builder(
        controller: _scroll,
        // Ancorada embaixo: abre na mensagem mais recente.
        reverse: true,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        itemCount: entries.length,
        itemBuilder: (_, i) => switch (entries[entries.length - 1 - i]) {
          ChatDay(:final label) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textMuted,
              ),
            ),
          ),
          ChatNewLine(:final count) => _newLine(count),
          final ChatMessage e => _SwipeToReply(
            key: ValueKey(e.data['id']),
            onReply: () => _reply(e.data),
            child: _bubble(e, porId, box.maxWidth),
          ),
        },
      ),
    );
  }

  Widget _newLine(int count) {
    const line = Expanded(child: Divider(color: Color(0xFF8088A0), height: 1));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          line,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              countLabel(count, 'mensagem nova', 'mensagens novas'),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
          line,
        ],
      ),
    );
  }

  Widget _bubble(ChatMessage e, Map<String, Json> porId, double maxWidth) {
    final m = e.data;
    final autor = m['usuario_id'] as String;
    final minha = autor == _uid;
    final texto = (m['texto'] as String?) ?? '';
    final edicao = _editions[m['capitulo_id']];
    final saga = edicao?['sagas'] is Map
        ? Json.from(edicao!['sagas'] as Map)
        : _sagas[m['saga_id']];
    final respondida = porId[m['reply_to_id']];
    const canto = Radius.circular(18);
    const ponta = Radius.circular(4);
    final larguraMaxima = (maxWidth * 0.78).clamp(0.0, 520.0);

    return Padding(
      padding: EdgeInsets.only(top: e.showName ? 10 : 4),
      child: Row(
        mainAxisAlignment: minha
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!minha && !_isDm) ...[
            if (e.showName)
              InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _openProfile(autor),
                child: UserAvatar(
                  name: _name(autor),
                  avatarUrl: _people[autor]?['avatar_url'] as String?,
                  radius: 16,
                ),
              )
            else
              const SizedBox(width: 32),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: larguraMaxima),
              child: Material(
                color: minha ? const Color(0xFF2B3040) : AppTheme.surfaceCard,
                borderRadius: BorderRadius.only(
                  topLeft: canto,
                  topRight: canto,
                  bottomLeft: minha ? canto : ponta,
                  bottomRight: minha ? ponta : canto,
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _showMenu(m),
                  onLongPress: () => _showMenu(m),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!minha && !_isDm && e.showName)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              _name(autor),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        if (respondida != null) _quote(respondida),
                        if (saga != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: WorkCard(
                              saga: saga,
                              capitulo: edicao,
                              pagina: (m['pagina'] as num?)?.toInt(),
                              color: AppTheme.bgInk,
                              compact: true,
                            ),
                          ),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.end,
                          alignment: WrapAlignment.end,
                          spacing: 10,
                          children: [
                            if (texto.isNotEmpty)
                              Text(
                                texto,
                                style: const TextStyle(
                                  fontSize: 16,
                                  height: 1.4,
                                ),
                              ),
                            Text(
                              clockTime(m['criado_em'] as String?),
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _quote(Json m) => Container(
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: AppTheme.bgInk,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _name(m['usuario_id'] as String),
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        Text(
          _summary(m),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
        ),
      ],
    ),
  );
}

/// Escolha entre indicar a saga toda ou uma edição dela. Devolve um mapa vazio
/// para a saga toda.
class _EditionSheet extends StatelessWidget {
  const _EditionSheet({required this.saga, required this.edicoes});

  final Json saga;
  final Future<List<Json>> edicoes;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Indicar ${saga['titulo']}',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: () => Navigator.pop(context, <String, dynamic>{}),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        child: const Text('Indicar a saga toda'),
      ),
      const SizedBox(height: 16),
      const Text(
        'Ou só uma edição',
        style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
      ),
      FutureBuilder(
        future: edicoes,
        builder: (context, snap) {
          final lista = snap.data ?? const <Json>[];
          if (snap.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (snap.hasError) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Não deu para carregar as edições.'),
            );
          }
          return SizedBox(
            height: (lista.length * 52.0).clamp(
              0,
              MediaQuery.sizeOf(context).height * 0.42,
            ),
            child: ListView.builder(
              itemCount: lista.length,
              itemExtent: 52,
              itemBuilder: (context, i) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  [editionLabel(lista[i]), ?editionTitle(lista[i])].join(', '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(context, lista[i]),
              ),
            ),
          );
        },
      ),
    ],
  );
}

/// Arrastar a mensagem para a direita também responde.
class _SwipeToReply extends StatefulWidget {
  const _SwipeToReply({super.key, required this.child, required this.onReply});

  final Widget child;
  final VoidCallback onReply;

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  static const _threshold = 52.0;
  double _dx = 0;

  void _reset() => setState(() => _dx = 0);

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (d) {
        final next = (_dx + d.delta.dx).clamp(0.0, 76.0);
        if (_dx < _threshold && next >= _threshold) {
          HapticFeedback.lightImpact();
        }
        if (next != _dx) setState(() => _dx = next);
      },
      onHorizontalDragEnd: (_) {
        if (_dx >= _threshold) widget.onReply();
        _reset();
      },
      onHorizontalDragCancel: _reset,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (_dx > 4)
            Positioned(
              left: 6,
              child: Opacity(
                opacity: (_dx / _threshold).clamp(0, 1),
                child: const Icon(
                  Icons.reply_rounded,
                  color: AppTheme.textMuted,
                ),
              ),
            ),
          AnimatedContainer(
            duration: Duration(milliseconds: _dx == 0 ? 180 : 0),
            transform: Matrix4.translationValues(_dx, 0, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}
