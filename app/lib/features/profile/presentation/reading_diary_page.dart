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
  late Future<
    ({int goal, int yearCompleted, List<Map<String, dynamic>> entries})
  >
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
        .select(
          'pagina_atual, concluido, atualizado_em, capitulos(*, sagas(titulo))',
        )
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
        title: const Text('Meta do ano'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Quantas edições quer ler este ano?',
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
      appBar: AppBar(title: const Text('Diário de leitura')),
      body: SafeArea(
        top: false,
        child: FutureBuilder(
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
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  data.goal > 0
                      ? '${data.yearCompleted} de ${data.goal} edições em '
                            '${DateTime.now().year}'
                      : 'Quantas edições você quer ler em '
                            '${DateTime.now().year}?',
                  style: theme.textTheme.headlineMedium,
                ),
                if (data.goal > 0) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: pct,
                    minHeight: 10,
                    color: AppTheme.textPrimary,
                    backgroundColor: AppTheme.surfaceElevated,
                  ),
                ],
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => _editGoal(data.goal),
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    child: Text(
                      data.goal > 0 ? 'Mudar a meta' : 'Definir meta',
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text('O que você leu', style: theme.textTheme.titleLarge),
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
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        [
                          (saga?['titulo'] as String?) ?? 'Saga',
                          if (cap?['numero'] != null)
                            'edição ${cap!['numero']}',
                        ].join(', '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${done ? 'Terminou' : 'Parou na página ${e['pagina_atual'] ?? 1}'}'
                        ' em ${_formatDay(e['atualizado_em'] as String?)}',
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
                    );
                  }),
              ],
            );
          },
        ),
      ),
    );
  }
}
