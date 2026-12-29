import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/text_utils.dart';
import '../../../shared/widgets/catalog_widgets.dart';
import '../../../shared/widgets/sheets.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../admin/presentation/admin_page.dart';
import '../../feed/presentation/post_page.dart';
import '../../home/presentation/inicio_page.dart' show secondaryButtonStyle;
import '../../profile/presentation/public_profile_page.dart';
import '../../reader/presentation/chapter_comments_sheet.dart';
import '../../reader/presentation/edge_pull_layer.dart' show editionLabel;
import '../data/notices_service.dart';

enum _Filter { tudo, comVoce, novidades }

/// Avisos: primeiro o que envolve a pessoa, depois as sagas que ela segue.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key, this.onLoaded, this.onSearch});

  final VoidCallback? onLoaded;

  /// Leva ao acervo, para escolher sagas para seguir.
  final VoidCallback? onSearch;

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  final _service = NoticesService();
  List<Notice>? _notices;
  Set<String> _sigo = {};
  bool _failed = false;
  _Filter _filter = _Filter.tudo;

  /// O que chegou depois daqui é novo, enquanto a tela estiver aberta.
  DateTime? _vistoAte;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _vistoAte ??= await NoticesService.lastSeen();
      final (notices, sigo) = await (
        _service.load(),
        _service.following(),
      ).wait;
      if (!mounted) return;
      setState(() {
        _notices = notices;
        _sigo = sigo;
        _failed = false;
      });
      await NoticesService.markSeen();
      if (mounted) widget.onLoaded?.call();
    } catch (_) {
      if (mounted) setState(() => _failed = _notices == null);
    }
  }

  Future<void> _toggleFollow(String userId) async {
    final seguir = !_sigo.contains(userId);
    void set(bool v) => v ? _sigo.add(userId) : _sigo.remove(userId);
    setState(() => set(seguir));
    try {
      await _service.setFollowing(userId, follow: seguir);
    } catch (_) {
      if (!mounted) return;
      setState(() => set(!seguir));
      showMessage(context, 'Não deu para salvar. Tente de novo.');
    }
  }

  Future<void> _openAdmin() async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const AdminPage()));
    if (mounted) await _load();
  }

  void _open(Notice n) {
    if (n.kind == NoticeKind.signup || n.kind == NoticeKind.request) {
      _openAdmin();
    } else if (n.kind == NoticeKind.answer) {
      widget.onSearch?.call();
    } else if (n.postId case final id?) {
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => PostPage.byId(id)));
    } else if (n.saga case final saga?) {
      openSaga(context, saga);
    } else if (n.capitulo case final cap? when cap['id'] != null) {
      showChapterCommentsSheet(
        context,
        capituloId: cap['id'] as String,
        capituloTitulo: editionLabel(cap),
      );
    } else if (n.pessoa case final p?) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PublicProfilePage(
            userId: p['id'] as String,
            initialName: p['nome'] as String,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final notices = _notices;
    if (notices == null) {
      return _failed
          ? MessageState.error(
              onRetry: () {
                setState(() => _failed = false);
                _load();
              },
            )
          : const Center(child: CircularProgressIndicator());
    }
    final visiveis = notices
        .where(
          (n) =>
              _filter == _Filter.tudo ||
              n.comVoce == (_filter == _Filter.comVoce),
        )
        .toList();
    final semana = DateTime.now().subtract(const Duration(days: 7));
    final novos = visiveis.where((n) => n.isNew(_vistoAte!)).toList();
    final resto = visiveis.where((n) => !n.isNew(_vistoAte!));
    final grupos = {
      'Novos': novos,
      'Esta semana': resto.where((n) => n.isNew(semana)).toList(),
      'Antes': resto.where((n) => !n.isNew(semana)).toList(),
    };

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 8, bottom: 28),
        children: [
          if (notices.isEmpty)
            MessageState(
              icon: Icons.notifications_none_rounded,
              title: 'Tudo em dia',
              message:
                  'Quando alguém responder a você ou uma saga que você segue '
                  'ganhar edição, aparece aqui.',
              action: widget.onSearch == null
                  ? null
                  : 'Escolher sagas para seguir',
              onAction: widget.onSearch,
            )
          else ...[
            PillRow<_Filter>(
              options: const {
                _Filter.tudo: 'Tudo',
                _Filter.comVoce: 'Com você',
                _Filter.novidades: 'Novidades',
              },
              selected: _filter,
              onSelected: (f) => setState(() => _filter = f),
            ),
            if (visiveis.isEmpty)
              const MessageState(
                title: 'Nada por aqui',
                message: 'Não há avisos deste tipo nos últimos 30 dias.',
              ),
            for (final MapEntry(key: titulo, value: lista) in grupos.entries)
              if (lista.isNotEmpty) ...[
                const SizedBox(height: 12),
                SectionHeader(titulo),
                for (final n in lista) _tile(n, novo: titulo == 'Novos'),
              ],
          ],
        ],
      ),
    );
  }

  Widget _tile(Notice n, {required bool novo}) {
    final pessoa = n.pessoa;
    final seguidor = n.kind == NoticeKind.follower;
    final sigo = seguidor && _sigo.contains(pessoa!['id']);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        pageMargin(context) - 12,
        0,
        pageMargin(context) - 12,
        4,
      ),
      child: Material(
        color: novo ? AppTheme.surfaceCard : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _open(n),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                if (pessoa != null)
                  UserAvatar(
                    name: pessoa['nome'] as String,
                    avatarUrl: pessoa['avatar_url'] as String?,
                    radius: 22,
                  )
                else
                  SagaCover(
                    saga: n.saga!,
                    width: 44,
                    radius: 7,
                    chapterFileId: n.capitulo?['drive_file_id'] as String?,
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text.rich(
                        TextSpan(
                          text: n.destaque,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                          children: [
                            TextSpan(
                              text: ' ${n.texto}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                        style: const TextStyle(fontSize: 15, height: 1.4),
                      ),
                      if (n.citacao.isNotEmpty)
                        Text(
                          '“${n.citacao}”',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            height: 1.4,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (n.onde.isNotEmpty) n.onde,
                          relativeTime(n.criadoEm),
                        ].join(', '),
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (seguidor) ...[
                  const SizedBox(width: 12),
                  OutlinedButton(
                    onPressed: () => _toggleFollow(pessoa!['id'] as String),
                    style: secondaryButtonStyle,
                    child: Text(sigo ? 'Seguindo' : 'Seguir'),
                  ),
                ],
                if (novo) ...[
                  const SizedBox(width: 12),
                  Semantics(
                    label: 'Novo',
                    child: const CircleAvatar(
                      radius: 5,
                      backgroundColor: AppTheme.textPrimary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
