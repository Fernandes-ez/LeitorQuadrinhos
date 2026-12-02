import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/widgets/chapter_cover.dart';
import '../../../shared/widgets/drive_image.dart';
import '../../reader/presentation/reader_page.dart';

/// Detalhes da saga: sinopse, reações/favorito e lista de capítulos.
class SagaDetailPage extends StatefulWidget {
  const SagaDetailPage({
    super.key,
    required this.saga,
  });

  final Map<String, dynamic> saga;

  @override
  State<SagaDetailPage> createState() => _SagaDetailPageState();
}

class _SagaDetailPageState extends State<SagaDetailPage> {
  final _client = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _capitulosFuture;
  int? _nota;
  bool _favorito = false;

  String get _sagaId => widget.saga['id'] as String;

  @override
  void initState() {
    super.initState();
    _capitulosFuture = _loadCapitulos();
    _loadAvaliacao();
  }

  Future<List<Map<String, dynamic>>> _loadCapitulos() async {
    final rows = await _client
        .from('capitulos')
        .select()
        .eq('saga_id', _sagaId)
        .order('numero', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<void> _loadAvaliacao() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    final row = await _client
        .from('avaliacoes')
        .select()
        .eq('usuario_id', userId)
        .eq('saga_id', _sagaId)
        .maybeSingle();
    if (row != null && mounted) {
      setState(() {
        _nota = row['nota'] as int?;
        _favorito = (row['favorito'] as bool?) ?? false;
      });
    }
  }

  Future<void> _saveAvaliacao({int? nota, bool? favorito}) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;

    final nextNota = nota ?? _nota ?? 1;
    final nextFav = favorito ?? _favorito;

    setState(() {
      _nota = nextNota;
      _favorito = nextFav;
    });

    await _client.from('avaliacoes').upsert({
      'usuario_id': userId,
      'saga_id': _sagaId,
      'nota': nextNota,
      'favorito': nextFav,
      'atualizado_em': DateTime.now().toUtc().toIso8601String(),
    });
  }

  String _formatBytes(dynamic size) {
    if (size is! num || size <= 0) return '';
    final mb = size / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titulo = (widget.saga['titulo'] as String?) ?? 'Saga';
    final autor = (widget.saga['autor'] as String?) ?? '';
    final sinopse = (widget.saga['sinopse'] as String?) ?? '';
    final tags = ((widget.saga['tags'] as List<dynamic>?) ?? const [])
        .map((e) => e.toString())
        .toList();

    return Scaffold(
      appBar: AppBar(title: Text(titulo)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 120,
                height: 175,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: DriveImage(
                    fileId: widget.saga['capa_drive_id'] as String?,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titulo,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (autor.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        autor,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (tags.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: tags
                            .map((t) => Chip(
                                  label: Text(t),
                                  visualDensity: VisualDensity.compact,
                                ))
                            .toList(),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('❤️ Amei'),
                          selected: _nota == 2,
                          onSelected: (_) => _saveAvaliacao(nota: 2),
                        ),
                        ChoiceChip(
                          label: const Text('👍 Curti'),
                          selected: _nota == 1,
                          onSelected: (_) => _saveAvaliacao(nota: 1),
                        ),
                        ChoiceChip(
                          label: const Text('👎'),
                          selected: _nota == -1,
                          onSelected: (_) => _saveAvaliacao(nota: -1),
                        ),
                        FilterChip(
                          label: const Text('Quero Ler'),
                          selected: _favorito,
                          onSelected: (v) => _saveAvaliacao(favorito: v),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (sinopse.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(sinopse, style: theme.textTheme.bodyMedium),
          ],
          const SizedBox(height: 24),
          Text(
            'Capítulos / Edições',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _capitulosFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasError) {
                return Text('Erro ao carregar capítulos: ${snapshot.error}');
              }
              final capitulos = snapshot.data ?? const [];
              if (capitulos.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('Nenhum capítulo encontrado nesta saga.'),
                );
              }

              return Column(
                children: capitulos.map((cap) {
                  final sizeLabel = _formatBytes(cap['tamanho_bytes']);
                  final driveFileId = (cap['drive_file_id'] as String?) ?? '';
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      leading: SizedBox(
                        width: 48,
                        height: 68,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: ChapterCover(
                            driveFileId: driveFileId,
                            numero: cap['numero'],
                          ),
                        ),
                      ),
                      title: Text((cap['titulo'] as String?) ?? 'Capítulo'),
                      subtitle: sizeLabel.isNotEmpty ? Text(sizeLabel) : null,
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ReaderPage(capitulo: cap),
                        ),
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
