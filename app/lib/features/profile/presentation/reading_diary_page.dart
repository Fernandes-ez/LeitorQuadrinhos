import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../reader/presentation/reader_page.dart';

/// Diário de leitura (timeline cronológica) + Meta Anual do membro.
class ReadingDiaryPage extends StatefulWidget {
  const ReadingDiaryPage({super.key});

  @override
  State<ReadingDiaryPage> createState() => _ReadingDiaryPageState();
}

class _ReadingDiaryPageState extends State<ReadingDiaryPage> {
  final _client = Supabase.instance.client;
  late Future<({int goal, int yearCompleted, List<Map<String, dynamic>> entries})>
      _future;

  String get _uid => _client.auth.currentUser?.id ?? '';

  @override
  void initState() {
    super.initState();
    _future = _loadDiary();
  }

  Future<({int goal, int yearCompleted, List<Map<String, dynamic>> entries})>
      _loadDiary() async {
    final perfil = await _client
        .from('perfis')
        .select('meta_anual_capitulos')
        .eq('id', _uid)
        .maybeSingle();
    final goal = (perfil?['meta_anual_capitulos'] as num?)?.toInt() ?? 0;

    final rows = await _client
        .from('historico_leitura')
        .select('pagina_atual, concluido, atualizado_em, capitulos(*, sagas(titulo))')
        .eq('usuario_id', _uid)
        .order('atualizado_em', ascending: false)
        .limit(120);

    final entries = (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final currentYear = DateTime.now().year;
    final yearCompleted = entries.where((e) {
      if (e['concluido'] != true) return false;
      final dt = DateTime.tryParse((e['atualizado_em'] as String?) ?? '');
      return dt != null && dt.year == currentYear;
    }).length;

    return (goal: goal, yearCompleted: yearCompleted, entries: entries);
  }

  Future<void> _editGoal(int currentGoal) async {
    final ctrl = TextEditingController(
      text: currentGoal > 0 ? '$currentGoal' : '50',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Meta Anual de Capítulos'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Quantos capítulos quer ler este ano?',
            border: OutlineInputBorder(),
          ),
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
    );
    if (ok != true || !mounted) return;
    final parsed = int.tryParse(ctrl.text.trim()) ?? 0;
    await _client
        .from('perfis')
        .update({'meta_anual_capitulos': parsed.clamp(0, 9999)})
        .eq('id', _uid);
    if (mounted) setState(() => _future = _loadDiary());
  }

  String _formatDay(String? iso) {
    final dt = DateTime.tryParse(iso ?? '')?.toLocal();
    if (dt == null) return '';
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Diário & Meta Anual')),
      body: FutureBuilder(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snapshot.data!;
          final pct = data.goal > 0
              ? (data.yearCompleted / data.goal).clamp(0.0, 1.0)
              : 0.0;

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.flag_rounded,
                              size: 18, color: theme.colorScheme.primary),
                          const SizedBox(width: 8),
                          Text(
                            'Meta de ${DateTime.now().year}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () => _editGoal(data.goal),
                            child: Text(data.goal > 0 ? 'Editar' : 'Definir'),
                          ),
                        ],
                      ),
                      if (data.goal > 0) ...[
                        const SizedBox(height: 6),
                        Text(
                          '${data.yearCompleted} de ${data.goal} capítulos concluídos (${(pct * 100).round()}%)',
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: pct,
                            minHeight: 8,
                          ),
                        ),
                      ] else
                        const Text(
                          'Defina uma meta anual de capítulos para acompanhar seu ritmo.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Diário de Leitura',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              if (data.entries.isEmpty)
                const Text(
                  'Nenhuma leitura registrada ainda.',
                  style: TextStyle(color: AppTheme.textMuted),
                )
              else
                ...data.entries.map((e) {
                  final cap = e['capitulos'] as Map<String, dynamic>?;
                  final saga = cap?['sagas'] as Map<String, dynamic>?;
                  final done = e['concluido'] == true;
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: Icon(
                        done
                            ? Icons.check_circle_rounded
                            : Icons.menu_book_rounded,
                        color: done
                            ? Colors.green.shade400
                            : theme.colorScheme.primary,
                      ),
                      title: Text(
                        '${(saga?['titulo'] as String?) ?? 'Saga'} • ${(cap?['titulo'] as String?) ?? 'Cap. ${cap?['numero'] ?? '?'}'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${_formatDay(e['atualizado_em'] as String?)} • ${done ? 'Concluído' : 'Pág. ${e['pagina_atual'] ?? 1}'}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textMuted,
                        ),
                      ),
                      onTap: cap == null
                          ? null
                          : () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => ReaderPage(
                                    capitulo: Map<String, dynamic>.from(cap),
                                  ),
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
