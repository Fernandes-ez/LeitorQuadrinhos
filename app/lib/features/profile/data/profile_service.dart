import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/text_utils.dart';
import '../../library/data/library_service.dart';

export '../../library/data/library_service.dart' show Json;

/// Números de leitura e do clube de uma pessoa.
class MemberStats {
  const MemberStats({
    this.lidas = 0,
    this.paginas = 0,
    this.sequencia = 0,
    this.editoras = 0,
    this.opinioes = 0,
    this.comentarios = 0,
    this.seguindo = 0,
    this.leuDaSemana = false,
    this.editoraFavorita,
    this.personagemFavorito,
  });

  final int lidas;
  final int paginas;

  /// Dias seguidos com leitura, até hoje ou ontem.
  final int sequencia;
  final int editoras;
  final int opinioes;
  final int comentarios;
  final int seguindo;
  final bool leuDaSemana;
  final String? editoraFavorita;
  final String? personagemFavorito;
}

/// Dias seguidos em [dias], contando de hoje ou, sem leitura hoje, de ontem.
int readingStreak(Iterable<DateTime> dias, {DateTime? now}) {
  final hoje = now ?? DateTime.now();
  final lidos = {for (final d in dias) DateTime(d.year, d.month, d.day)};
  var dia = DateTime(hoje.year, hoje.month, hoje.day);
  if (!lidos.contains(dia)) dia = DateTime(dia.year, dia.month, dia.day - 1);
  var total = 0;
  while (lidos.contains(dia)) {
    total++;
    dia = DateTime(dia.year, dia.month, dia.day - 1);
  }
  return total;
}

class Achievement {
  const Achievement(
    this.title,
    this.icon,
    this.value,
    this.goal,
    this.one,
    this.many,
  );

  final String title;
  final IconData icon;
  final int value;
  final int goal;
  final String one;
  final String many;

  bool get done => value >= goal;
  double get progress => (value / goal).clamp(0, 1).toDouble();

  /// "34 de 100 edições lidas" ou, já conquistada, "100 edições lidas".
  String get detail {
    final unidade = goal == 1 ? one : many;
    return done ? '$goal $unidade' : '$value de $goal $unidade';
  }
}

/// As conquistas do clube, com quanto falta para cada uma.
List<Achievement> achievementsOf(MemberStats s) => [
  Achievement(
    'Primeira página',
    Icons.auto_stories_rounded,
    s.lidas,
    1, //
    'edição lida',
    'edições lidas',
  ),
  Achievement(
    'Maratonista',
    Icons.bolt_rounded,
    s.lidas,
    25, //
    'edição lida',
    'edições lidas',
  ),
  Achievement(
    'Lenda do acervo',
    Icons.collections_bookmark_rounded,
    s.lidas,
    100, //
    'edição lida',
    'edições lidas',
  ),
  Achievement(
    'Explorador',
    Icons.explore_rounded,
    s.editoras,
    3, //
    'editora',
    'editoras',
  ),
  Achievement(
    'Voz do clube',
    Icons.forum_rounded,
    s.comentarios,
    5, //
    'comentário',
    'comentários',
  ),
  Achievement(
    'Curador',
    Icons.rate_review_rounded,
    s.opinioes,
    10, //
    'saga avaliada',
    'sagas avaliadas',
  ),
  Achievement(
    'Conectado',
    Icons.group_rounded,
    s.seguindo,
    3, //
    'pessoa seguida',
    'pessoas seguidas',
  ),
  Achievement(
    'Fiel ao clube',
    Icons.event_rounded,
    s.leuDaSemana ? 1 : 0,
    1, //
    'leitura da semana',
    'leituras da semana',
  ),
];

/// As duas mais perto de sair; com tudo conquistado, as últimas.
List<Achievement> nextAchievements(List<Achievement> todas) {
  final faltam = todas.where((a) => !a.done).toList()
    ..sort((a, b) => b.progress.compareTo(a.progress));
  return (faltam.isEmpty ? todas.reversed : faltam).take(2).toList();
}

class MemberProfile {
  const MemberProfile({
    required this.nome,
    this.bio = '',
    this.isAdmin = false,
    required this.avatarUrl,
    required this.seguidores,
    required this.seguindo,
    required this.sigo,
    required this.favoritas,
  });

  final String nome;
  final String bio;
  final bool isAdmin;
  final String? avatarUrl;
  final int seguidores;
  final int seguindo;
  final bool sigo;
  final List<Json> favoritas;
}

/// Quanto duas pessoas concordam sobre o que leram.
class Affinity {
  const Affinity({
    required this.porcento,
    required this.emComum,
    required this.sagas,
  });

  final int porcento;
  final int emComum;

  /// Sagas de que as duas gostaram.
  final List<Json> sagas;

  String get titulo => switch (porcento) {
    >= 75 => 'Vocês combinam muito',
    >= 50 => 'Vocês combinam bem',
    >= 25 => 'Vocês combinam um pouco',
    _ => 'Vocês têm gostos diferentes',
  };
}

class ProfileService {
  final _client = Supabase.instance.client;

  String get uid => _client.auth.currentUser?.id ?? '';

  Future<MemberProfile> loadProfile(String userId) async {
    final (perfil, seguidores, seguindo) = await (
      _client
          .from('perfis')
          .select('nome, bio, is_admin, avatar_url, top_sagas')
          .eq('id', userId)
          .single(),
      _client.from('seguidores').select('seguidor_id').eq('seguido_id', userId),
      _client.from('seguidores').select('seguido_id').eq('seguidor_id', userId),
    ).wait;
    return MemberProfile(
      nome: (perfil['nome'] as String?) ?? 'Membro',
      bio: (perfil['bio'] as String?) ?? '',
      isAdmin: perfil['is_admin'] == true,
      avatarUrl: perfil['avatar_url'] as String?,
      seguidores: seguidores.length,
      seguindo: seguindo.length,
      sigo: seguidores.any((r) => r['seguidor_id'] == uid),
      favoritas: await _sagasByIds([
        for (final id in (perfil['top_sagas'] as List<dynamic>?) ?? const [])
          if ('$id'.isNotEmpty) '$id',
      ]),
    );
  }

  Future<List<Json>> _sagasByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final rows = await _client
        .from('sagas')
        .select('*, capitulos(drive_file_id)')
        .inFilter('id', ids)
        .limit(1, referencedTable: 'capitulos');
    final porId = {for (final r in rows) r['id']: r};
    return [for (final id in ids.take(4)) ?porId[id]];
  }

  Future<void> saveProfile({required String nome, required String bio}) =>
      _client.from('perfis').update({'nome': nome, 'bio': bio}).eq('id', uid);

  Future<void> saveFavorites(List<Json> sagas) => _client
      .from('perfis')
      .update({
        'top_sagas': [for (final s in sagas) s['id']],
      })
      .eq('id', uid);

  Future<MemberStats> loadStats(String userId) async {
    final (historico, comentarios, avaliacoes, seguindo, semana) = await (
      LibraryService.fetchAll(
        (from, to) => _client
            .from('historico_leitura')
            .select(
              'pagina_atual, concluido, atualizado_em, '
              'capitulos(saga_id, sagas(personagens(nome, drive_folder_id, '
              'editora_id, editoras(nome))))',
            )
            .eq('usuario_id', userId)
            .order('capitulo_id')
            .range(from, to),
      ),
      _client.from('comentarios').count().eq('usuario_id', userId),
      _client
          .from('avaliacoes')
          .count()
          .eq('usuario_id', userId)
          .not('nota', 'is', null),
      _client.from('seguidores').count().eq('seguidor_id', userId),
      _client
          .from('clube_leitura_semana')
          .select('saga_id')
          .eq('ativo', true)
          .limit(1)
          .maybeSingle(),
    ).wait;

    var lidas = 0;
    var paginas = 0;
    var leuDaSemana = false;
    final dias = <DateTime>[];
    final editoras = <String, int>{};
    final personagens = <String, int>{};
    for (final h in historico) {
      if (h['concluido'] == true) lidas++;
      paginas += (h['pagina_atual'] as num?)?.toInt() ?? 0;
      final data = DateTime.tryParse((h['atualizado_em'] as String?) ?? '');
      if (data != null) dias.add(data.toLocal());
      final cap = h['capitulos'] as Map?;
      if (cap != null && cap['saga_id'] == semana?['saga_id']) {
        leuDaSemana = true;
      }
      final personagem = (cap?['sagas'] as Map?)?['personagens'];
      if (personagem is! Map) continue;
      final p = Json.from(personagem);
      if (p['nome'] case final String nome
          when nome.isNotEmpty && !isSagaCollection(p)) {
        personagens[nome] = (personagens[nome] ?? 0) + 1;
      }
      if ((p['editoras'] as Map?)?['nome'] case final String nome) {
        editoras[nome] = (editoras[nome] ?? 0) + 1;
      }
    }
    String? mais(Map<String, int> m) => m.isEmpty
        ? null
        : m.entries.reduce((a, b) => a.value >= b.value ? a : b).key;

    return MemberStats(
      lidas: lidas,
      paginas: paginas,
      sequencia: readingStreak(dias),
      editoras: editoras.length,
      opinioes: avaliacoes,
      comentarios: comentarios,
      seguindo: seguindo,
      leuDaSemana: leuDaSemana,
      editoraFavorita: mais(editoras),
      personagemFavorito: mais(personagens),
    );
  }

  /// Nulo quando não há saga avaliada pelas duas pessoas.
  Future<Affinity?> loadAffinity(String userId) async {
    final rows = await _client.rpc<dynamic>(
      'afinidade_usuario',
      params: {'p_target_id': userId},
    ) as List<dynamic>;
    if (rows.isEmpty) return null;
    final r = rows.first as Map;
    final emComum = (r['em_comum'] as num?)?.toInt() ?? 0;
    if (emComum == 0) return null;
    final titulos = {
      for (final t in (r['sagas_em_comum'] as List<dynamic>?) ?? const []) '$t',
    };
    return Affinity(
      porcento: (r['afinidade_pct'] as num?)?.toInt() ?? 0,
      emComum: emComum,
      sagas: titulos.isEmpty
          ? const []
          : await _client
                .from('sagas')
                .select('*, capitulos(drive_file_id)')
                .inFilter('titulo', titulos.take(4).toList())
                .limit(1, referencedTable: 'capitulos'),
    );
  }

  /// Avaliações com nota, da mais recente para a mais antiga.
  Future<List<Json>> loadOpinions(String userId) => _client
      .from('avaliacoes')
      .select('nota, resenha, sagas(*, capitulos(drive_file_id))')
      .eq('usuario_id', userId)
      .not('nota', 'is', null)
      .order('atualizado_em', ascending: false)
      .limit(1, referencedTable: 'sagas.capitulos')
      .limit(60);

  Future<void> setFollowing(String userId, {required bool follow}) => follow
      ? _client.from('seguidores').insert({
          'seguidor_id': uid,
          'seguido_id': userId,
        })
      : _client
            .from('seguidores')
            .delete()
            .eq('seguidor_id', uid)
            .eq('seguido_id', userId);

  /// Quem segue [userId] ou, com [following], quem [userId] segue.
  Future<List<Json>> loadFollows(
    String userId, {
    required bool following,
  }) async {
    final outro = following ? 'seguido_id' : 'seguidor_id';
    final rows = await _client
        .from('seguidores')
        .select('$outro, perfis!seguidores_${outro}_fkey(nome, avatar_url)')
        .eq(following ? 'seguidor_id' : 'seguido_id', userId)
        .order('criado_em', ascending: false);
    return [
      for (final r in rows)
        {
          'id': r[outro],
          'nome': (r['perfis'] as Map?)?['nome'] ?? 'Membro',
          'avatar_url': (r['perfis'] as Map?)?['avatar_url'],
        },
    ];
  }

  /// Guarda a foto e devolve o endereço dela.
  Future<String> uploadAvatar(Uint8List bytes) async {
    final path = '$uid/avatar.jpg';
    final avatars = _client.storage.from('avatars');
    await avatars.uploadBinary(
      path,
      bytes,
      fileOptions: const FileOptions(upsert: true, contentType: 'image/jpeg'),
    );
    // O caminho é sempre o mesmo; a data faz o aparelho buscar a foto nova.
    final url =
        '${avatars.getPublicUrl(path)}'
        '?t=${DateTime.now().millisecondsSinceEpoch}';
    await _client.from('perfis').update({'avatar_url': url}).eq('id', uid);
    return url;
  }
}
