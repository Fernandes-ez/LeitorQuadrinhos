import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/sheets.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../home/presentation/inicio_page.dart'
    show PageHeader, secondaryButtonStyle;
import '../data/chat_service.dart';
import 'chat_room_page.dart';
import 'new_group_page.dart';
import 'people_picker.dart';

enum _Filter { tudo, pessoas, grupos }

/// Conversas e grupos em uma lista só, da mais recente para a mais antiga. No
/// computador, a conversa aberta fica ao lado.
class ChatGroupsPage extends StatefulWidget {
  const ChatGroupsPage({
    super.key,
    this.unreadCount = 0,
    this.onOpenNotifications,
    this.onRead,
  });

  final int unreadCount;
  final VoidCallback? onOpenNotifications;

  /// Chamado quando uma conversa foi vista.
  final VoidCallback? onRead;

  /// Abre a conversa privada com [userId].
  static Future<void> openDmWith(
    BuildContext context, {
    required String userId,
    String? userName,
    String? avatarUrl,
  }) async {
    final Json grupo;
    try {
      grupo = await ChatService().openDm(
        userId,
        name: userName,
        avatarUrl: avatarUrl,
      );
    } catch (_) {
      if (context.mounted) {
        showMessage(context, 'Não deu para abrir a conversa. Tente de novo.');
      }
      return;
    }
    if (!context.mounted) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => ChatRoomPage(grupo: grupo)));
  }

  @override
  State<ChatGroupsPage> createState() => _ChatGroupsPageState();
}

class _ChatGroupsPageState extends State<ChatGroupsPage> {
  final _service = ChatService();
  List<Conversation>? _minhas;
  List<Json> _abertos = const [];
  bool _failed = false;
  _Filter _filter = _Filter.tudo;

  /// Grupo mostrado ao lado, no computador.
  Json? _aberta;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final dados = await _service.load();
      if (!mounted) return;
      setState(() {
        _minhas = dados.minhas;
        _abertos = dados.abertos;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = _minhas == null);
    }
  }

  Future<void> _open(Json grupo) async {
    if (isWideLayout(context)) {
      setState(() => _aberta = grupo);
      return;
    }
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => ChatRoomPage(grupo: grupo)));
    if (!mounted) return;
    widget.onRead?.call();
    await _load();
  }

  Future<void> _join(Json grupo) async {
    try {
      await _service.join(grupo['id'] as String);
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Não deu para entrar no grupo. Tente de novo.');
      }
      return;
    }
    if (!mounted) return;
    _load();
    await _open(grupo);
  }

  void _start() => showActionSheet(
    context,
    title: 'Começar uma conversa',
    actions: [
      (
        icon: Icons.person_outline_rounded,
        label: 'Conversar com uma pessoa',
        detail: 'Só vocês dois veem',
        onTap: _pickPerson,
      ),
      (
        icon: Icons.group_outlined,
        label: 'Criar um grupo',
        detail: 'Aberto ao clube ou só para convidados',
        onTap: _newGroup,
      ),
    ],
  );

  Future<void> _pickPerson() async {
    final pessoa = await showAppSheet<Json>(
      context,
      builder: (ctx) => PeopleSheet(
        title: 'Conversar com quem?',
        onPick: (p) => Navigator.pop(ctx, p),
      ),
    );
    if (pessoa == null || !mounted) return;
    try {
      final grupo = await _service.openDm(
        pessoa['id'] as String,
        name: pessoa['nome'] as String?,
        avatarUrl: pessoa['avatar_url'] as String?,
      );
      if (!mounted) return;
      await _open(grupo);
      if (mounted) await _load();
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Não deu para abrir a conversa. Tente de novo.');
      }
    }
  }

  Future<void> _newGroup() async {
    final grupo = await Navigator.of(context)
        .push(MaterialPageRoute<Json>(builder: (_) => const NewGroupPage()));
    if (grupo == null || !mounted) return;
    _load();
    await _open(grupo);
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWideLayout(context);
    final nova = IconButton(
      tooltip: 'Nova conversa',
      icon: const Icon(Icons.add_rounded, size: 28),
      onPressed: _start,
    );
    final lista = SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 28),
          children: [
            if (wide)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 28, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Chat',
                        style: Theme.of(context).textTheme.headlineLarge
                            ?.copyWith(fontSize: 28),
                      ),
                    ),
                    nova,
                  ],
                ),
              )
            else ...[
              const SizedBox(height: 8),
              PageHeader(
                title: 'Chat',
                actions: [
                  nova,
                  if (widget.onOpenNotifications case final open?)
                    BellButton(count: widget.unreadCount, onPressed: open),
                ],
              ),
              const SizedBox(height: 12),
            ],
            ..._content(wide ? 24 : pageMargin(context)),
          ],
        ),
      ),
    );
    if (!wide) return Scaffold(body: lista);
    final aberta = _aberta;
    return Scaffold(
      body: Row(
        children: [
          SizedBox(width: 360, child: lista),
          const VerticalDivider(width: 1, color: AppTheme.borderHairline),
          Expanded(
            child: aberta == null
                ? const Center(
                    child: Text(
                      'Escolha uma conversa para ver as mensagens.',
                      style: TextStyle(fontSize: 16, color: AppTheme.textMuted),
                    ),
                  )
                : ChatRoom(
                    key: ValueKey(aberta['id']),
                    grupo: aberta,
                    onRead: () {
                      widget.onRead?.call();
                      _load();
                    },
                    onLeft: () {
                      setState(() => _aberta = null);
                      _load();
                    },
                  ),
          ),
        ],
      ),
    );
  }

  List<Widget> _content(double margin) {
    final minhas = _minhas;
    if (minhas == null) {
      return [
        if (_failed)
          MessageState.error(
            onRetry: () {
              setState(() => _failed = false);
              _load();
            },
          )
        else
          const Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: CircularProgressIndicator()),
          ),
      ];
    }
    if (minhas.isEmpty && _abertos.isEmpty) {
      return [
        MessageState(
          icon: Icons.chat_bubble_outline_rounded,
          title: 'Nenhuma conversa ainda',
          message: 'Fale com alguém do clube ou crie um grupo.',
          action: 'Começar uma conversa',
          onAction: _start,
        ),
      ];
    }
    final visiveis = minhas
        .where(
          (c) =>
              _filter == _Filter.tudo || c.isDm == (_filter == _Filter.pessoas),
        )
        .toList();
    final abertos = _filter == _Filter.pessoas ? const <Json>[] : _abertos;
    return [
      PillRow<_Filter>(
        margin: margin,
        options: const {
          _Filter.tudo: 'Tudo',
          _Filter.pessoas: 'Pessoas',
          _Filter.grupos: 'Grupos',
        },
        selected: _filter,
        onSelected: (f) => setState(() => _filter = f),
      ),
      const SizedBox(height: 8),
      if (visiveis.isEmpty)
        Padding(
          padding: EdgeInsets.symmetric(horizontal: margin, vertical: 16),
          child: Text(
            _filter == _Filter.pessoas
                ? 'Você ainda não conversa com ninguém em particular.'
                : 'Você ainda não está em um grupo.',
            style: const TextStyle(fontSize: 15, color: AppTheme.textMuted),
          ),
        ),
      for (final c in visiveis)
        _ConversationTile(
          conversation: c,
          margin: margin,
          selected: isWideLayout(context) && _aberta?['id'] == c.id,
          onTap: () => _open(c.grupo),
        ),
      if (abertos.isNotEmpty) ...[
        const SizedBox(height: 16),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: margin),
          child: Text(
            'Grupos abertos do clube',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        const SizedBox(height: 4),
        for (final g in abertos) _openGroup(g, margin),
      ],
    ];
  }

  Widget _openGroup(Json g, double margin) => Padding(
    padding: EdgeInsets.symmetric(horizontal: margin, vertical: 8),
    child: Row(
      children: [
        GroupIcon(grupo: g),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                (g['nome'] as String?) ?? 'Grupo',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if ((g['descricao'] as String?)?.isNotEmpty ?? false)
                Text(
                  g['descricao'] as String,
                  maxLines: 2,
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
        OutlinedButton(
          onPressed: () => _join(g),
          style: secondaryButtonStyle,
          child: const Text('Entrar'),
        ),
      ],
    ),
  );
}

/// A capa da leitura conjunta ou um símbolo de grupo.
class GroupIcon extends StatelessWidget {
  const GroupIcon({super.key, required this.grupo, this.size = 48});

  final Json grupo;
  final double size;

  @override
  Widget build(BuildContext context) {
    final saga = grupo['sagas'];
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox.square(
        dimension: size,
        child: saga is Map
            ? FittedBox(
                fit: BoxFit.cover,
                child: SagaCover(saga: Json.from(saga), width: size, radius: 0),
              )
            : const ColoredBox(
                color: AppTheme.surfaceElevated,
                child: Icon(Icons.group_rounded, color: AppTheme.textMuted),
              ),
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({
    required this.conversation,
    required this.margin,
    required this.selected,
    required this.onTap,
  });

  final Conversation conversation;
  final double margin;
  final bool selected;
  final VoidCallback onTap;

  String get _preview {
    final m = conversation.lastMessage;
    if (m == null) {
      final sobre = (conversation.grupo['descricao'] as String?) ?? '';
      return sobre.isEmpty ? 'Nenhuma mensagem ainda' : sobre;
    }
    final minha = m['usuario_id'] == ChatService().uid;
    final nome = minha
        ? 'Você'
        : ((m['perfis'] as Map?)?['nome'] as String?) ?? 'Alguém';
    final texto = (m['texto'] as String?) ?? '';
    if (texto.isEmpty) {
      final oQue = m['capitulo_id'] != null
          ? 'uma edição'
          : m['saga_id'] != null
          ? 'uma saga'
          : null;
      return oQue == null ? '$nome escreveu' : '$nome indicou $oQue';
    }
    return conversation.isDm && !minha ? texto : '$nome: $texto';
  }

  String get _when {
    final iso = conversation.lastMessage?['criado_em'] as String?;
    final day = relativeDay(iso);
    return day == 'hoje' ? clockTime(iso) : day;
  }

  @override
  Widget build(BuildContext context) {
    final novas = conversation.unread;
    return Material(
      color: selected ? AppTheme.surfaceCard : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: margin, vertical: 12),
          child: Row(
            children: [
              if (conversation.isDm)
                UserAvatar(
                  name: conversation.name,
                  avatarUrl: conversation.avatarUrl,
                  radius: 24,
                )
              else
                GroupIcon(grupo: conversation.grupo),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      conversation.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      _preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: novas > 0
                            ? AppTheme.textPrimary
                            : AppTheme.textMuted,
                        fontWeight: novas > 0
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    _when,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.textMuted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (novas > 0)
                    Semantics(
                      label: countLabel(
                        novas,
                        'mensagem nova',
                        'mensagens novas',
                      ),
                      excludeSemantics: true,
                      child: Badge.count(
                        count: novas,
                        largeSize: 22,
                        padding: const EdgeInsets.symmetric(horizontal: 7),
                        textStyle: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                        backgroundColor: AppTheme.textPrimary,
                        textColor: AppTheme.bgInk,
                      ),
                    )
                  else
                    const SizedBox(height: 22),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
