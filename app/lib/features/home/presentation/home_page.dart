import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../admin/presentation/admin_page.dart';
import '../../auth/data/device_service.dart';

/// Vitrine inicial do clube: exibe editoras cadastradas e acesso ao Painel Admin.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.perfil,
    required this.onAccentColorChanged,
  });

  final PerfilUsuario perfil;
  final ValueChanged<Color> onAccentColorChanged;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late Future<List<Map<String, dynamic>>> _editorasFuture;

  @override
  void initState() {
    super.initState();
    _editorasFuture = _loadEditoras();
  }

  Future<List<Map<String, dynamic>>> _loadEditoras() async {
    final rows = await Supabase.instance.client
        .from('editoras')
        .select()
        .order('ordem_exibicao', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  void _refresh() {
    setState(() => _editorasFuture = _loadEditoras());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text('Olá, ${widget.perfil.nome}'),
        actions: [
          if (widget.perfil.isAdmin)
            IconButton(
              tooltip: 'Painel Admin',
              icon: const Icon(Icons.admin_panel_settings_outlined),
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AdminPage()),
                );
                _refresh();
              },
            ),
          IconButton(
            tooltip: 'Sair',
            icon: const Icon(Icons.logout_rounded),
            onPressed: () => Supabase.instance.client.auth.signOut(),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _editorasFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Erro: ${snapshot.error}'));
          }

          final editoras = snapshot.data ?? const [];
          if (editoras.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  widget.perfil.isAdmin
                      ? 'Nenhuma editora sincronizada ainda.\nAbra o Painel Admin e clique em "Escanear Google Drive".'
                      : 'O catálogo ainda está vazio. Aguarde o administrador sincronizar os quadrinhos.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () async => _refresh(),
            child: GridView.builder(
              padding: const EdgeInsets.all(16),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 220,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.2,
              ),
              itemCount: editoras.length,
              itemBuilder: (context, index) {
                final editora = editoras[index];
                final color =
                    AppTheme.parseHexColor(editora['cor_destaque'] as String?);
                return Card(
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => widget.onAccentColorChanged(color),
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(color: color, width: 4),
                        ),
                      ),
                      padding: const EdgeInsets.all(16),
                      child: Center(
                        child: Text(
                          (editora['nome'] as String?) ?? 'Editora',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
