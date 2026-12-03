import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import 'chat_room_page.dart';

/// Lista de grupos de chat (públicos e privados) estilo WhatsApp.
class ChatGroupsPage extends StatefulWidget {
  const ChatGroupsPage({super.key});

  /// Conta quantos grupos em que o usuário participa têm mensagens não lidas.
  static Future<int> fetchTotalUnread() async {
    final client = Supabase.instance.client;
    final uid = client.auth.currentUser?.id;
    if (uid == null) return 0;
    try {
      final memberships = await client
          .from('chat_membros')
          .select('grupo_id, ultimo_acesso_em')
          .eq('usuario_id', uid);
      final list = memberships as List<dynamic>;
      if (list.isEmpty) return 0;

      var unread = 0;
      await Future.wait(list.map((raw) async {
        final m = raw as Map;
        final gid = m['grupo_id'] as String;
        final lastSeen = m['ultimo_acesso_em'] as String?;
        var q = client
            .from('chat_mensagens')
            .select('id')
            .eq('grupo_id', gid)
            .neq('usuario_id', uid);
        if (lastSeen != null) {
          q = q.gt('criado_em', lastSeen);
        }
        final rows = await q.limit(1);
        if ((rows as List<dynamic>).isNotEmpty) {
          unread++;
        }
      }));
      return unread;
    } catch (_) {
      return 0;
    }
  }

  @override
  State<ChatGroupsPage> createState() => _ChatGroupsPageState();
}

class _ChatGroupsPageState extends State<ChatGroupsPage> {
  final _client = Supabase.instance.client;
  late Future<
      ({
        List<Map<String, dynamic>> meusGrupos,
        List<Map<String, dynamic>> publicosDisponiveis,
      })> _groupsFuture;

  @override
  void initState() {
    super.initState();
    _groupsFuture = _loadGroups();
  }

  Future<
      ({
        List<Map<String, dynamic>> meusGrupos,
        List<Map<String, dynamic>> publicosDisponiveis,
      })> _loadGroups() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) {
      return (
        meusGrupos: <Map<String, dynamic>>[],
        publicosDisponiveis: <Map<String, dynamic>>[],
      );
    }

    final results = await Future.wait([
      _client
          .from('chat_grupos')
          .select('*')
          .order('criado_em', ascending: false),
      _client
          .from('chat_membros')
          .select('grupo_id, ultimo_acesso_em, papel')
          .eq('usuario_id', uid),
    ]);

    final allGroups = (results[0] as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final memberships = <String, Map<String, dynamic>>{};
    for (final raw in results[1] as List<dynamic>) {
      final m = Map<String, dynamic>.from(raw as Map);
      memberships[m['grupo_id'] as String] = m;
    }

    final meusGrupos = <Map<String, dynamic>>[];
    final publicosDisponiveis = <Map<String, dynamic>>[];

    for (final g in allGroups) {
      final gid = g['id'] as String;
      final mem = memberships[gid];
      if (mem != null) {
        g['_papel'] = mem['papel'];
        g['_ultimo_acesso_em'] = mem['ultimo_acesso_em'];
        meusGrupos.add(g);
      } else if (g['privado'] != true) {
        publicosDisponiveis.add(g);
      }
    }

    // Carrega última mensagem e contagem de não lidas para os grupos em que participa
    await Future.wait(meusGrupos.map((g) async {
      final gid = g['id'] as String;
      final lastSeen = g['_ultimo_acesso_em'] as String?;
      try {
        final lastMsgs = await _client
            .from('chat_mensagens')
            .select('texto, saga_id, capitulo_id, criado_em, perfis(nome)')
            .eq('grupo_id', gid)
            .order('criado_em', ascending: false)
            .limit(1);
        if ((lastMsgs as List<dynamic>).isNotEmpty) {
          g['_lastMsg'] = Map<String, dynamic>.from(lastMsgs.first as Map);
        }
        var unreadQ = _client
            .from('chat_mensagens')
            .select('id')
            .eq('grupo_id', gid)
            .neq('usuario_id', uid);
        if (lastSeen != null) {
          unreadQ = unreadQ.gt('criado_em', lastSeen);
        }
        final unreadRows = await unreadQ.limit(99);
        g['_unread'] = (unreadRows as List<dynamic>).length;
      } catch (_) {}
    }));

    return (
      meusGrupos: meusGrupos,
      publicosDisponiveis: publicosDisponiveis,
    );
  }

  void _refresh() {
    setState(() {
      _groupsFuture = _loadGroups();
    });
  }

  Future<void> _joinPublicGroup(Map<String, dynamic> group) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return;
    await _client.from('chat_membros').insert({
      'grupo_id': group['id'],
      'usuario_id': uid,
      'papel': 'membro',
    });
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ChatRoomPage(grupo: group)),
    );
    _refresh();
  }

  Future<void> _showCreateGroupDialog() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return;

    final nomeCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    var privado = false;
    var creating = false;
    final selectedMemberIds = <String>{};
    List<Map<String, dynamic>>? membros;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          if (privado && membros == null) {
            _client
                .from('perfis')
                .select('id, nome')
                .eq('ativo', true)
                .neq('id', uid)
                .order('nome', ascending: true)
                .then((rows) {
              if (ctx.mounted) {
                setDialogState(() {
                  membros = (rows as List<dynamic>)
                      .map((e) => Map<String, dynamic>.from(e as Map))
                      .toList();
                });
              }
            });
          }

          return AlertDialog(
            title: const Text('Novo Grupo de Chat'),
            content: SizedBox(
              width: 380,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nomeCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nome do grupo',
                        hintText: 'Ex: Clube DC, Recomendações...',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Descrição (opcional)',
                      ),
                      maxLines: 2,
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Grupo privado'),
                      subtitle: const Text(
                        'Apenas membros convidados podem ver e entrar',
                        style: TextStyle(fontSize: 12),
                      ),
                      value: privado,
                      onChanged: (v) => setDialogState(() => privado = v),
                    ),
                    if (privado) ...[
                      const SizedBox(height: 8),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Convidar membros:',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (membros == null)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else if (membros!.isEmpty)
                        const Text(
                          'Nenhum outro membro ativo encontrado.',
                          style: TextStyle(color: AppTheme.textMuted),
                        )
                      else
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 180),
                          child: ListView.builder(
                            shrinkWrap: true,
                            itemCount: membros!.length,
                            itemBuilder: (_, i) {
                              final m = membros![i];
                              final id = m['id'] as String;
                              return CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text((m['nome'] as String?) ?? 'Membro'),
                                value: selectedMemberIds.contains(id),
                                onChanged: (checked) {
                                  setDialogState(() {
                                    if (checked == true) {
                                      selectedMemberIds.add(id);
                                    } else {
                                      selectedMemberIds.remove(id);
                                    }
                                  });
                                },
                              );
                            },
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: creating ? null : () => Navigator.of(ctx).pop(),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: creating
                    ? null
                    : () async {
                        final nome = nomeCtrl.text.trim();
                        if (nome.isEmpty) return;
                        setDialogState(() => creating = true);
                        try {
                          final inserted = await _client
                              .from('chat_grupos')
                              .insert({
                                'nome': nome,
                                'descricao': descCtrl.text.trim().isEmpty
                                    ? null
                                    : descCtrl.text.trim(),
                                'privado': privado,
                                'criado_por': uid,
                              })
                              .select()
                              .single();
                          final gid = inserted['id'] as String;
                          if (privado && selectedMemberIds.isNotEmpty) {
                            await _client.from('chat_membros').insert(
                                  selectedMemberIds
                                      .map((mid) => {
                                            'grupo_id': gid,
                                            'usuario_id': mid,
                                            'papel': 'membro',
                                          })
                                      .toList(),
                                );
                          }
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          if (mounted) {
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => ChatRoomPage(
                                  grupo: Map<String, dynamic>.from(inserted),
                                ),
                              ),
                            );
                            _refresh();
                          }
                        } catch (e) {
                          setDialogState(() => creating = false);
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text('Erro ao criar grupo: $e')),
                            );
                          }
                        }
                      },
                child: Text(creating ? 'Criando...' : 'Criar'),
              ),
            ],
          );
        },
      ),
    );
    nomeCtrl.dispose();
    descCtrl.dispose();
  }

  String _previewText(Map<String, dynamic>? lastMsg, String? fallbackDesc) {
    if (lastMsg == null) {
      return (fallbackDesc != null && fallbackDesc.isNotEmpty)
          ? fallbackDesc
          : 'Nenhuma mensagem ainda';
    }
    final sender = (lastMsg['perfis'] as Map?)?['nome'] as String? ?? 'Membro';
    final texto = (lastMsg['texto'] as String?) ?? '';
    if (texto.isNotEmpty) return '$sender: $texto';
    if (lastMsg['capitulo_id'] != null) return '$sender indicou um capítulo';
    if (lastMsg['saga_id'] != null) return '$sender indicou uma saga';
    return '$sender enviou uma mensagem';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Grupos do Clube'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showCreateGroupDialog,
        icon: const Icon(Icons.group_add_rounded),
        label: const Text('Novo grupo'),
      ),
      body: RefreshIndicator(
        onRefresh: () async => _refresh(),
        child: FutureBuilder(
          future: _groupsFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Erro ao carregar grupos.\n'
                    'Verifique se a migration do chat já foi executada no Supabase.\n\n'
                    '${snapshot.error}',
                    textAlign: TextAlign.center,
                  ),
                ),
              );
            }

            final data = snapshot.data!;
            if (data.meusGrupos.isEmpty && data.publicosDisponiveis.isEmpty) {
              return ListView(
                padding: const EdgeInsets.all(32),
                children: [
                  const SizedBox(height: 48),
                  Icon(
                    Icons.forum_outlined,
                    size: 56,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Nenhum grupo criado ainda.\nCrie o primeiro grupo para conversar e indicar HQs!',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppTheme.textMuted),
                  ),
                ],
              );
            }

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
              children: [
                if (data.meusGrupos.isNotEmpty) ...[
                  Text(
                    'Meus Grupos',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...data.meusGrupos.map((g) {
                    final privado = g['privado'] == true;
                    final unread = (g['_unread'] as int?) ?? 0;
                    final lastMsg = g['_lastMsg'] as Map<String, dynamic>?;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: privado
                              ? theme.colorScheme.secondaryContainer
                              : theme.colorScheme.primaryContainer,
                          child: Icon(
                            privado ? Icons.lock_rounded : Icons.public_rounded,
                            size: 20,
                          ),
                        ),
                        title: Text(
                          (g['nome'] as String?) ?? 'Grupo',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          _previewText(lastMsg, g['descricao'] as String?),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppTheme.textMuted),
                        ),
                        trailing: unread > 0
                            ? Badge.count(count: unread)
                            : const Icon(Icons.chevron_right_rounded),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ChatRoomPage(grupo: g),
                            ),
                          );
                          _refresh();
                        },
                      ),
                    );
                  }),
                  const SizedBox(height: 18),
                ],
                if (data.publicosDisponiveis.isNotEmpty) ...[
                  Text(
                    'Grupos Públicos Disponíveis',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...data.publicosDisponiveis.map((g) {
                    final desc = (g['descricao'] as String?) ?? 'Grupo público';
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: theme.colorScheme.surfaceContainerHighest,
                          child: const Icon(Icons.public_rounded, size: 20),
                        ),
                        title: Text(
                          (g['nome'] as String?) ?? 'Grupo',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          desc,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppTheme.textMuted),
                        ),
                        trailing: FilledButton.tonal(
                          onPressed: () => _joinPublicGroup(g),
                          child: const Text('Entrar'),
                        ),
                      ),
                    );
                  }),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
