import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/sheets.dart';

import '../../auth/data/device_service.dart';
import 'edition_requests_section.dart';
import 'members_tab.dart';
import 'request_history_page.dart';
import 'signup_requests_section.dart';

/// Painel exclusivo do administrador: escaneador do Drive, criação de membros e aparelhos.
class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final _client = Supabase.instance.client;
  bool _scanning = false;

  /// Só o dono do clube escolhe os administradores.
  bool _isOwner = false;
  String? _scanResult;

  /// Muda quando um pedido vira membro, para a aba recarregar.
  int _membersVersion = 0;
  late Future<List<Map<String, dynamic>>> _editorasFuture;

  @override
  void initState() {
    super.initState();
    _editorasFuture = _loadEditoras();
    _loadIsOwner();
  }

  Future<void> _loadIsOwner() async {
    try {
      final isOwner = await _client.rpc<bool>('is_dono');
      if (mounted) setState(() => _isOwner = isOwner);
    } catch (_) {
      // Sem a resposta, as opções de dono só não aparecem.
    }
  }

  Future<List<Map<String, dynamic>>> _loadEditoras() async {
    final rows = await _client
        .from('editoras')
        .select('id, nome, tipo')
        .order('ordem_exibicao', ascending: true)
        .order('nome', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<void> _setEditoraTipo(String editoraId, String tipo) async {
    await _client.from('editoras').update({'tipo': tipo}).eq('id', editoraId);
    if (mounted) {
      setState(() => _editorasFuture = _loadEditoras());
    }
  }

  Future<void> _runDriveScan() async {
    setState(() {
      _scanning = true;
      _scanResult = null;
    });

    try {
      final response = await _client.functions.invoke('drive-scan');
      final data = response.data;
      if (data is Map && data['counts'] is Map) {
        final c = data['counts'] as Map;
        final rem = (c['removidos'] as int?) ?? 0;
        setState(() {
          _scanResult =
              'Escaneado: ${c['editoras']} editora(s), ${c['personagens']} personagem(ns), '
              '${c['sagas']} saga(s), ${c['capitulos']} capítulo(s)'
              '${rem > 0 ? ', $rem antigo(s) removido(s)' : ''}. '
              '${data['minicapas'] == true ? 'As minicapas novas ficam prontas em alguns minutos.' : 'As minicapas novas saem na próxima atualização automática.'}';
          _editorasFuture = _loadEditoras();
        });
      } else {
        setState(() => _scanResult = 'Escaneamento concluído.');
      }
    } on FunctionException catch (e) {
      setState(
        () => _scanResult =
            'Erro na Edge Function: ${e.details ?? e.reasonPhrase}',
      );
    } catch (e) {
      setState(() => _scanResult = 'Erro ao escanear Drive: $e');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _showCreateUserDialog() async {
    final formKey = GlobalKey<FormState>();
    final nomeCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final senhaCtrl = TextEditingController();
    final limiteCtrl = TextEditingController(text: '1');
    var isAdmin = false;
    var submitting = false;
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Novo Membro'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400, minWidth: 280),
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: nomeCtrl,
                      decoration: const InputDecoration(labelText: 'Nome'),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Informe o nome'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(labelText: 'E-mail'),
                      validator: (v) => (v == null || !v.contains('@'))
                          ? 'E-mail inválido'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: senhaCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Senha'),
                      validator: (v) => (v == null || v.length < 6)
                          ? 'Mínimo 6 caracteres'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: limiteCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Limite de aparelhos',
                      ),
                      validator: (v) {
                        final n = int.tryParse(v ?? '');
                        if (n == null || n < 1) return 'Informe >= 1';
                        return null;
                      },
                    ),
                    const SizedBox(height: 8),
                    if (_isOwner)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Administrador'),
                        value: isAdmin,
                        onChanged: (v) => setDialogState(() => isAdmin = v),
                      ),
                    if (errorText != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorText!,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      if (!(formKey.currentState?.validate() ?? false)) return;
                      setDialogState(() {
                        submitting = true;
                        errorText = null;
                      });
                      try {
                        await _client.functions.invoke(
                          'admin-create-user',
                          body: {
                            'nome': nomeCtrl.text.trim(),
                            'email': emailCtrl.text.trim(),
                            'password': senhaCtrl.text,
                            'limite_aparelhos':
                                int.tryParse(limiteCtrl.text.trim()) ?? 1,
                            'is_admin': isAdmin,
                          },
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Membro "${nomeCtrl.text.trim()}" criado!',
                              ),
                            ),
                          );
                        }
                      } on FunctionException catch (e) {
                        final details = e.details;
                        final msg = details is Map && details['error'] != null
                            ? details['error'].toString()
                            : (e.reasonPhrase ?? 'Erro ao criar usuário');
                        setDialogState(() {
                          errorText = msg;
                          submitting = false;
                        });
                      } catch (e) {
                        setDialogState(() {
                          errorText = e.toString();
                          submitting = false;
                        });
                      }
                    },
              child: submitting
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Criar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showPublishVersionDialog() async {
    final formKey = GlobalKey<FormState>();
    final versaoCtrl = TextEditingController(text: '1.0.1');
    final buildCtrl = TextEditingController(text: '2');
    final urlCtrl = TextEditingController();
    final notasCtrl = TextEditingController();
    var obrigatoria = false;
    var submitting = false;
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Publicar Nova Versão (APK)'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420, minWidth: 280),
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: versaoCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Versão (ex: 1.0.1)',
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Obrigatório'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: buildCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Build Number (ex: 2)',
                      ),
                      validator: (v) => (int.tryParse(v ?? '') == null)
                          ? 'Número inválido'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: urlCtrl,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'Link do APK no Google Drive',
                        hintText: 'https://drive.google.com/...',
                      ),
                      validator: (v) {
                        final clean = (v ?? '').replaceAll(
                          RegExp(r'[\u200B-\u200D\uFEFF\s]+'),
                          '',
                        );
                        final uri = Uri.tryParse(clean);
                        if (uri == null ||
                            (uri.scheme != 'http' && uri.scheme != 'https') ||
                            uri.host.isEmpty) {
                          return 'Informe uma URL válida';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: notasCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Novidades (opcional)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Atualização obrigatória'),
                      value: obrigatoria,
                      onChanged: (v) => setDialogState(() => obrigatoria = v),
                    ),
                    if (errorText != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorText!,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      if (!(formKey.currentState?.validate() ?? false)) return;
                      setDialogState(() {
                        submitting = true;
                        errorText = null;
                      });
                      try {
                        await _client.from('app_versoes').insert({
                          'plataforma': 'android',
                          'versao': versaoCtrl.text.trim(),
                          'build_number': int.parse(buildCtrl.text.trim()),
                          'download_url': urlCtrl.text.replaceAll(
                            RegExp(r'[\u200B-\u200D\uFEFF\s]+'),
                            '',
                          ),
                          'notas': notasCtrl.text.trim(),
                          'obrigatoria': obrigatoria,
                        });
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Versão ${versaoCtrl.text.trim()} publicada!',
                              ),
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() {
                          errorText = e.toString();
                          submitting = false;
                        });
                      }
                    },
              child: const Text('Publicar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateListDialog() async {
    final formKey = GlobalKey<FormState>();
    final tituloCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final sagasRows = await _client
        .from('sagas')
        .select('id, titulo')
        .order('titulo', ascending: true);
    final sagas = (sagasRows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final selectedIds = <String>{};
    var submitting = false;

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Nova Lista Temática'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: 420,
              minWidth: 280,
              maxHeight: 420,
            ),
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: tituloCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Título (ex: Melhores do Batman)',
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Obrigatório' : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: descCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Descrição (opcional)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Selecione as sagas:',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: sagas.length,
                      itemBuilder: (_, i) {
                        final s = sagas[i];
                        final id = s['id'] as String;
                        return CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text((s['titulo'] as String?) ?? 'Saga'),
                          value: selectedIds.contains(id),
                          onChanged: (checked) {
                            setDialogState(() {
                              if (checked == true) {
                                selectedIds.add(id);
                              } else {
                                selectedIds.remove(id);
                              }
                            });
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      if (!(formKey.currentState?.validate() ?? false)) return;
                      setDialogState(() => submitting = true);
                      final lista = await _client
                          .from('listas_tematicas')
                          .insert({
                            'titulo': tituloCtrl.text.trim(),
                            'descricao': descCtrl.text.trim(),
                          })
                          .select('id')
                          .single();
                      if (selectedIds.isNotEmpty) {
                        await _client
                            .from('listas_sagas')
                            .insert(
                              selectedIds
                                  .map(
                                    (sagaId) => {
                                      'lista_id': lista['id'],
                                      'saga_id': sagaId,
                                    },
                                  )
                                  .toList(),
                            );
                      }
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Lista "${tituloCtrl.text.trim()}" criada!',
                            ),
                          ),
                        );
                      }
                    },
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _resetDevices(PerfilUsuario perfil) async {
    final ok = await confirmAction(
      context,
      title: 'Liberar os aparelhos de ${perfil.nome}?',
      message:
          'A lista é apagada, e o próximo login registra o aparelho usado.',
      confirmLabel: 'Liberar',
    );
    if (!ok) return;
    await _client
        .from('perfis')
        .update({'aparelhos': <Map<String, dynamic>>[]})
        .eq('id', perfil.id);
  }

  Future<void> _restoreAccess(PerfilUsuario perfil) async {
    try {
      await _client.rpc<void>('devolver_acesso', params: {'p_id': perfil.id});
      if (mounted) showMessage(context, '${perfil.nome} voltou a ter acesso.');
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Não deu para devolver o acesso. Tente de novo.');
      }
    }
  }

  Future<void> _setAdmin(PerfilUsuario perfil) async {
    final tornar = !perfil.isAdmin;
    final ok = await confirmAction(
      context,
      title: tornar
          ? 'Tornar ${perfil.nome} administrador?'
          : 'Tirar a administração de ${perfil.nome}?',
      message: tornar
          ? 'A pessoa passa a aceitar cadastros, banir membros, resetar '
                'senhas e mudar o acervo. Só você escolhe os administradores.'
          : 'A pessoa continua no clube como membro.',
      confirmLabel: tornar ? 'Tornar administrador' : 'Tirar',
    );
    if (!ok) return;
    try {
      await _client.rpc<void>(
        'definir_administrador',
        params: {'p_id': perfil.id, 'p_admin': tornar},
      );
      if (!mounted) return;
      showMessage(
        context,
        tornar
            ? '${perfil.nome} agora é administrador. O painel aparece quando '
                  'a pessoa abrir o app de novo.'
            : '${perfil.nome} não é mais administrador.',
      );
    } catch (e) {
      if (!mounted) return;
      showMessage(
        context,
        e is PostgrestException
            ? e.message
            : 'Não deu para salvar. Confira a internet e tente de novo.',
      );
    }
  }

  Future<void> _showEditDeviceLimitDialog(PerfilUsuario perfil) async {
    final formKey = GlobalKey<FormState>();
    var unlimited = perfil.limiteAparelhos <= 0;
    final limiteCtrl = TextEditingController(
      text: perfil.limiteAparelhos > 0 ? '${perfil.limiteAparelhos}' : '1',
    );
    var saving = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Aparelhos • ${perfil.nome}'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (perfil.isAdmin)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Contas Admin já possuem acesso ilimitado por padrão.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Sem limite de aparelhos'),
                  value: unlimited,
                  onChanged: (v) => setDialogState(() => unlimited = v),
                ),
                if (!unlimited)
                  TextFormField(
                    controller: limiteCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Limite de aparelhos',
                    ),
                    validator: (v) {
                      final n = int.tryParse(v ?? '');
                      if (n == null || n < 1) return 'Informe >= 1';
                      return null;
                    },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (!unlimited &&
                          !(formKey.currentState?.validate() ?? false)) {
                        return;
                      }
                      setDialogState(() => saving = true);
                      final novoLimite = unlimited
                          ? 0
                          : (int.tryParse(limiteCtrl.text.trim()) ?? 1);
                      try {
                        await _client
                            .from('perfis')
                            .update({'limite_aparelhos': novoLimite})
                            .eq('id', perfil.id);
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (e) {
                        setDialogState(() => saving = false);
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text('Erro ao salvar: $e')),
                          );
                        }
                      }
                    },
              child: Text(saving ? 'Salvando...' : 'Salvar'),
            ),
          ],
        ),
      ),
    );
    limiteCtrl.dispose();
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Limite de aparelhos de "${perfil.nome}" atualizado!'),
        ),
      );
    }
  }

  Future<void> _showCreatePollDialog() async {
    final sagasRaw = await _client
        .from('sagas')
        .select('id, titulo')
        .order('titulo', ascending: true)
        .limit(200);
    if (!mounted) return;
    final sagas = (sagasRaw as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final titleCtrl = TextEditingController(
      text: 'Qual será a próxima Leitura da Semana?',
    );
    final selectedIds = <String>{};

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Nova Enquete da Semana'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: 'Pergunta'),
                ),
                const SizedBox(height: 10),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Escolha 2 a 4 sagas candidatas:',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                SizedBox(
                  height: 200,
                  child: ListView.builder(
                    itemCount: sagas.length,
                    itemBuilder: (_, i) {
                      final s = sagas[i];
                      final id = s['id'] as String;
                      return CheckboxListTile(
                        dense: true,
                        value: selectedIds.contains(id),
                        title: Text(
                          (s['titulo'] as String?) ?? 'Saga',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onChanged: (v) {
                          setDialogState(() {
                            if (v == true && selectedIds.length < 4) {
                              selectedIds.add(id);
                            } else if (v == false) {
                              selectedIds.remove(id);
                            }
                          });
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Publicar'),
            ),
          ],
        ),
      ),
    );

    if (ok != true || selectedIds.length < 2 || !mounted) return;
    await _client
        .from('enquetes_semana')
        .update({'ativa': false})
        .eq('ativa', true);
    final poll = await _client
        .from('enquetes_semana')
        .insert({
          'titulo': titleCtrl.text.trim().isEmpty
              ? 'Qual será a próxima Leitura da Semana?'
              : titleCtrl.text.trim(),
          'ativa': true,
          'criado_por': _client.auth.currentUser?.id,
        })
        .select('id')
        .single();
    await _client
        .from('enquetes_opcoes')
        .insert(
          selectedIds
              .map((sid) => {'enquete_id': poll['id'], 'saga_id': sid})
              .toList(),
        );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enquete publicada no Feed!')),
      );
    }
  }

  Future<void> _showWeeklyPickDialog() async {
    final sagasRaw = await _client
        .from('sagas')
        .select('id, titulo')
        .order('titulo', ascending: true);
    if (!mounted) return;
    final sagas = (sagasRaw as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (sagas.isEmpty) return;

    String selectedSagaId = sagas.first['id'] as String;
    final titleCtrl = TextEditingController(text: 'Leitura da Semana');
    final descCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Definir Leitura da Semana'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedSagaId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Saga'),
                items: sagas
                    .map(
                      (s) => DropdownMenuItem(
                        value: s['id'] as String,
                        child: Text(
                          (s['titulo'] as String?) ?? 'Saga',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setDialogState(() => selectedSagaId = v);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(
                  labelText: 'Título do destaque',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: descCtrl,
                decoration: const InputDecoration(
                  labelText: 'Descrição (opcional)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );

    if (ok != true || !mounted) return;
    await _client
        .from('clube_leitura_semana')
        .update({'ativo': false})
        .eq('ativo', true);
    await _client.from('clube_leitura_semana').insert({
      'saga_id': selectedSagaId,
      'titulo_destaque': titleCtrl.text.trim().isEmpty
          ? 'Leitura da Semana'
          : titleCtrl.text.trim(),
      'descricao': descCtrl.text.trim(),
      'ativo': true,
      'criado_por': _client.auth.currentUser?.id,
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Leitura da Semana atualizada!')),
      );
    }
  }

  Future<void> _showCreateReadingOrderDialog() async {
    final capsRaw = await _client
        .from('capitulos')
        .select('id, titulo, numero, sagas(titulo)')
        .order('numero', ascending: true)
        .limit(200);
    if (!mounted) return;
    final caps = (capsRaw as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final selectedCapIds = <String>[];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Nova Ordem de Leitura'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome do crossover / guia',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Descrição (opcional)',
                  ),
                ),
                const SizedBox(height: 12),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Toque nos capítulos na ordem desejada:',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 220,
                  child: ListView.builder(
                    itemCount: caps.length,
                    itemBuilder: (_, i) {
                      final c = caps[i];
                      final id = c['id'] as String;
                      final orderIdx = selectedCapIds.indexOf(id);
                      final sagaTitle =
                          ((c['sagas'] as Map?)?['titulo'] as String?) ?? '';
                      return CheckboxListTile(
                        dense: true,
                        value: orderIdx >= 0,
                        title: Text(
                          '${orderIdx >= 0 ? '#${orderIdx + 1} ' : ''}$sagaTitle — ${(c['titulo'] as String?) ?? 'Cap. ${c['numero']}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onChanged: (_) {
                          setDialogState(() {
                            if (orderIdx >= 0) {
                              selectedCapIds.removeAt(orderIdx);
                            } else {
                              selectedCapIds.add(id);
                            }
                          });
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Criar'),
            ),
          ],
        ),
      ),
    );

    if (ok != true ||
        titleCtrl.text.trim().isEmpty ||
        selectedCapIds.isEmpty ||
        !mounted) {
      return;
    }

    final lista = await _client
        .from('listas_tematicas')
        .insert({
          'titulo': titleCtrl.text.trim(),
          'descricao': descCtrl.text.trim(),
          'is_ordem_leitura': true,
        })
        .select('id')
        .single();

    await _client
        .from('listas_capitulos')
        .insert(
          List.generate(
            selectedCapIds.length,
            (idx) => {
              'lista_id': lista['id'],
              'capitulo_id': selectedCapIds[idx],
              'ordem': idx + 1,
            },
          ),
        );
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Ordem de leitura criada!')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titulo = theme.textTheme.titleLarge;
    Widget lista(List<Widget> children) => ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: children,
    );

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Painel Admin'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Pedidos'),
              Tab(text: 'Membros'),
              Tab(text: 'Clube'),
            ],
          ),
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: TabBarView(
                children: [
                  lista([
                    SignupRequestsSection(
                      onAccepted: () => setState(() => _membersVersion++),
                    ),
                    const SizedBox(height: 32),
                    const EditionRequestsSection(envios: true),
                    const SizedBox(height: 32),
                    const EditionRequestsSection(),
                    const SizedBox(height: 32),
                    _action(
                      'Histórico de pedidos',
                      'O que já foi respondido, com a data e quem respondeu',
                      () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const RequestHistoryPage(),
                        ),
                      ),
                    ),
                  ]),
                  MembersTab(
                    key: ValueKey(_membersVersion),
                    onCreate: _showCreateUserDialog,
                    onLimit: _showEditDeviceLimitDialog,
                    onReset: _resetDevices,
                    onRestore: _restoreAccess,
                    onSetAdmin: _isOwner ? _setAdmin : null,
                  ),
                  lista([
                    Text('Publicar no clube', style: titulo),
                    const SizedBox(height: 4),
                    _action(
                      'Leitura da semana',
                      'A saga em destaque no Início, com o progresso de cada um',
                      _showWeeklyPickDialog,
                    ),
                    _action(
                      'Enquete da semana',
                      'Votação no Feed entre 2 e 4 sagas',
                      _showCreatePollDialog,
                    ),
                    _action(
                      'Lista de sagas',
                      'Uma seleção recomendada no Início',
                      _showCreateListDialog,
                    ),
                    _action(
                      'Ordem de leitura',
                      'Um guia de edições que passa por várias sagas',
                      _showCreateReadingOrderDialog,
                    ),
                    _action(
                      'Nova versão do app',
                      'Avisa quem usa Android e leva ao arquivo no Drive',
                      _showPublishVersionDialog,
                    ),

                    const SizedBox(height: 32),
                    Text('Acervo', style: titulo),
                    const SizedBox(height: 4),
                    Text(
                      _scanResult ??
                          'Procura no Google Drive as edições que chegaram e as '
                              'que saíram.',
                      style: const TextStyle(fontSize: 15, height: 1.4),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton(
                        onPressed: _scanning ? null : _runDriveScan,
                        child: Text(
                          _scanning ? 'Procurando…' : 'Atualizar acervo',
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    FutureBuilder<List<Map<String, dynamic>>>(
                      future: _editorasFuture,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const SizedBox.shrink();
                        }
                        if (snapshot.hasError) {
                          return Text(
                            'Não deu para carregar as editoras.',
                            style: TextStyle(color: theme.colorScheme.error),
                          );
                        }
                        final editoras = snapshot.data ?? const [];
                        if (editoras.isEmpty) {
                          return const Text('Nenhuma editora escaneada ainda.');
                        }
                        return Column(
                          children: editoras.map((ed) {
                            final tipo = (ed['tipo'] as String?) ?? 'hq';
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text((ed['nome'] as String?) ?? 'Editora'),
                              trailing: SegmentedButton<String>(
                                segments: const [
                                  ButtonSegment(value: 'hq', label: Text('HQ')),
                                  ButtonSegment(
                                    value: 'manga',
                                    label: Text('Mangá'),
                                  ),
                                ],
                                selected: {tipo},
                                onSelectionChanged: (sel) => _setEditoraTipo(
                                  ed['id'] as String,
                                  sel.first,
                                ),
                              ),
                            );
                          }).toList(),
                        );
                      },
                    ),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _action(String title, String detail, VoidCallback onTap) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
    subtitle: Text(detail),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: onTap,
  );
}
