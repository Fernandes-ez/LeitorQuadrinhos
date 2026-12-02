import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/data/device_service.dart';

/// Painel exclusivo do administrador: escaneador do Drive e gestão de aparelhos.
class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final _client = Supabase.instance.client;
  bool _scanning = false;
  String? _scanResult;
  late Future<List<PerfilUsuario>> _perfisFuture;

  @override
  void initState() {
    super.initState();
    _perfisFuture = _loadPerfis();
  }

  Future<List<PerfilUsuario>> _loadPerfis() async {
    final rows = await _client
        .from('perfis')
        .select()
        .order('criado_em', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => PerfilUsuario.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList();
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
        setState(() {
          _scanResult =
              'Escaneado: ${c['editoras']} editora(s), ${c['personagens']} personagem(ns), '
              '${c['sagas']} saga(s), ${c['capitulos']} capítulo(s).';
        });
      } else {
        setState(() => _scanResult = 'Escaneamento concluído.');
      }
    } on FunctionException catch (e) {
      setState(() => _scanResult = 'Erro na Edge Function: ${e.details ?? e.reasonPhrase}');
    } catch (e) {
      setState(() => _scanResult = 'Erro ao escanear Drive: $e');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _resetDevices(PerfilUsuario perfil) async {
    await _client
        .from('perfis')
        .update({'aparelhos': <Map<String, dynamic>>[]}).eq('id', perfil.id);
    setState(() => _perfisFuture = _loadPerfis());
  }

  Future<void> _toggleAtivo(PerfilUsuario perfil) async {
    await _client
        .from('perfis')
        .update({'ativo': !perfil.ativo}).eq('id', perfil.id);
    setState(() => _perfisFuture = _loadPerfis());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Painel Admin')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Google Drive',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Varre recursivamente Editora → Personagem → Saga → .cbz e atualiza o catálogo.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _scanning ? null : _runDriveScan,
                    icon: _scanning
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded),
                    label: Text(
                      _scanning ? 'Escaneando...' : 'Escanear Google Drive',
                    ),
                  ),
                  if (_scanResult != null) ...[
                    const SizedBox(height: 12),
                    Text(_scanResult!, style: theme.textTheme.bodyMedium),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Membros e Aparelhos',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<PerfilUsuario>>(
            future: _perfisFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasError) {
                return Text('Erro ao carregar perfis: ${snapshot.error}');
              }
              final perfis = snapshot.data ?? const [];
              return Column(
                children: perfis.map((p) {
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      title: Text(
                        '${p.nome}${p.isAdmin ? ' (Admin)' : ''}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        'Aparelhos: ${p.aparelhos.length}/${p.limiteAparelhos} • '
                        '${p.ativo ? 'Ativo' : 'Desativado'}',
                      ),
                      trailing: Wrap(
                        spacing: 4,
                        children: [
                          IconButton(
                            tooltip: 'Resetar aparelhos',
                            icon: const Icon(Icons.phonelink_erase_rounded),
                            onPressed: p.aparelhos.isEmpty
                                ? null
                                : () => _resetDevices(p),
                          ),
                          IconButton(
                            tooltip: p.ativo ? 'Desativar' : 'Ativar',
                            icon: Icon(
                              p.ativo
                                  ? Icons.block_rounded
                                  : Icons.check_circle_outline_rounded,
                            ),
                            onPressed: () => _toggleAtivo(p),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}
