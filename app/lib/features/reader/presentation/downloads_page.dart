import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/chapter_cover.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../data/comic_reader_service.dart';
import 'reader_page.dart';

/// Gerencia capítulos baixados offline e exibe o espaço total ocupado.
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key, this.onReconnect});

  /// Presente quando o app abriu sem internet e esta é a tela inicial.
  final VoidCallback? onReconnect;

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  final _service = ComicReaderService();
  final _client = Supabase.instance.client;
  late Future<List<({OfflineComicEntry entry, Map<String, dynamic>? cap})>>
      _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<({OfflineComicEntry entry, Map<String, dynamic>? cap})>>
      _load() async {
    final entries = await _service.listOfflineComics();
    if (entries.isEmpty) return const [];

    final ids = entries.map((e) => e.capituloId).toList();
    final capMap = <String, Map<String, dynamic>>{};
    for (final id in ids) {
      final info = await _service.offlineInfo(id);
      if (info != null) capMap[id] = info;
    }

    if (widget.onReconnect == null) {
      try {
        final rows = await _client
            .from('capitulos')
            .select('*, sagas(titulo)')
            .inFilter('id', ids)
            .retry(enabled: false)
            .timeout(const Duration(seconds: 8));
        for (final r in rows as List<dynamic>) {
          final m = Map<String, dynamic>.from(r as Map);
          capMap[m['id'] as String] = m;
          await _service.rememberOffline(m);
        }
      } catch (_) {
        // Sem internet: segue com os dados guardados no aparelho.
      }
    }
    for (final id in ids) {
      // Baixado por uma versão antiga, sem dados guardados: ainda dá para ler.
      capMap.putIfAbsent(
        id,
        () => {'id': id, 'titulo': 'Capítulo baixado', 'drive_file_id': ''},
      );
    }

    return entries.map((e) => (entry: e, cap: capMap[e.capituloId])).toList();
  }

  String _formatBytes(int bytes) {
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  void _refresh() => setState(() => _future = _load());

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Downloads Offline'),
        actions: [
          if (widget.onReconnect != null)
            TextButton.icon(
              onPressed: widget.onReconnect,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Reconectar'),
            ),
          IconButton(
            tooltip: 'Limpar tudo',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () async {
              final ok = await confirmAction(
                context,
                title: 'Limpar todos os downloads?',
                message: 'Os capítulos saem deste aparelho. Seu progresso de '
                    'leitura continua salvo.',
                confirmLabel: 'Limpar tudo',
              );
              if (!ok) return;
              await _service.clearAllOfflineComics();
              _refresh();
            },
          ),
        ],
      ),
      body: FutureBuilder<
          List<({OfflineComicEntry entry, Map<String, dynamic>? cap})>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Erro: ${snapshot.error}'));
          }

          final items = snapshot.data ?? const [];
          if (items.isEmpty) {
            return Center(
              child: Text(
                widget.onReconnect == null
                    ? 'Nenhum capítulo salvo offline no aparelho.'
                    : 'Sem internet, e nenhum capítulo salvo no aparelho.',
                textAlign: TextAlign.center,
              ),
            );
          }

          final totalBytes =
              items.fold<int>(0, (acc, e) => acc + e.entry.sizeBytes);

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.onReconnect != null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Você está sem internet. Os capítulos baixados continuam '
                    'disponíveis, e o progresso será enviado quando a conexão '
                    'voltar.',
                  ),
                ),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.storage_rounded),
                  title: const Text('Espaço utilizado'),
                  subtitle: Text('${items.length} capítulo(s) baixado(s)'),
                  trailing: Text(
                    _formatBytes(totalBytes),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ...items.map((item) {
                final cap = item.cap;
                final titulo =
                    (cap?['titulo'] as String?) ?? item.entry.capituloId;
                final sagaTitulo = (cap?['sagas'] as Map?)?['titulo'] as String?;
                final fileId = (cap?['drive_file_id'] as String?) ?? '';

                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: SizedBox(
                      width: 44,
                      height: 62,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: ChapterCover(
                          driveFileId: fileId,
                          numero: cap?['numero'],
                        ),
                      ),
                    ),
                    title: Text(titulo),
                    subtitle: Text(
                      '${sagaTitulo != null ? '$sagaTitulo • ' : ''}${_formatBytes(item.entry.sizeBytes)}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Remover download',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () async {
                        await _service
                            .deleteOfflineComic(item.entry.capituloId);
                        _refresh();
                      },
                    ),
                    onTap: cap == null
                        ? null
                        : () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => ReaderPage(capitulo: cap),
                              ),
                            ),
                  ),
                );
              }),
            ],
          );
        },
      ),
    );
  }
}
