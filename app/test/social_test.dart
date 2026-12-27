import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/features/catalog/presentation/saga_review_sheet.dart';
import 'package:leitor_quadrinhos/features/chat/data/chat_timeline.dart';
import 'package:leitor_quadrinhos/features/notifications/data/notices_service.dart';
import 'package:leitor_quadrinhos/features/profile/data/profile_service.dart';
import 'package:leitor_quadrinhos/shared/text_utils.dart';

Json _curtida(String alvo, String nome, int hora) => {
  'alvo': alvo,
  'pessoa': {'id': nome, 'nome': nome},
  'criado_em': '2026-12-26T${hora.toString().padLeft(2, '0')}:00:00Z',
  'texto': 'seu post',
};

Json _edicao(int numero, {String saga = 's', int dia = 20}) => {
  'id': '$saga$numero',
  'saga_id': saga,
  'numero': numero,
  'criado_em': '2026-12-${dia}T15:00:00Z',
  'sagas': {'id': saga, 'titulo': 'Farol'},
};

Json _msg(String id, String autor, DateTime quando) => {
  'id': id,
  'usuario_id': autor,
  'criado_em': quando.toUtc().toIso8601String(),
};

void main() {
  group('avisos', () {
    test('curtidas no mesmo alvo viram um aviso, com a mais recente', () {
      final avisos = groupLikes([
        _curtida('p1', 'Ana', 10),
        _curtida('p1', 'Bruno', 12),
        _curtida('p1', 'Carla', 11),
        _curtida('p2', 'Ana', 9),
      ]);
      expect(avisos, hasLength(2));
      expect(avisos.first.destaque, 'Bruno e mais 2');
      expect(avisos.first.texto, 'curtiram seu post');
      expect(avisos.first.criadoEm, contains('T12'));
      expect((avisos.last.destaque, avisos.last.texto), (
        'Ana',
        'curtiu seu post',
      ));
    });

    test('duas pessoas aparecem pelo nome', () {
      final aviso = groupLikes([
        _curtida('p1', 'Ana', 10),
        _curtida('p1', 'Bruno', 12),
      ]).single;
      expect(aviso.destaque, 'Bruno e Ana');
    });

    test('edições do mesmo dia se juntam por saga', () {
      expect(groupReleases([_edicao(4)]).single.texto, 'ganhou a edição 4');
      expect(
        groupReleases([_edicao(5), _edicao(4)]).single.texto,
        'ganhou 2 edições, a 4 e a 5',
      );
      expect(
        groupReleases([for (var n = 9; n > 4; n--) _edicao(n)]).single.texto,
        'ganhou 5 edições, da 5 à 9',
      );
      expect(
        groupReleases([_edicao(1), _edicao(2, dia: 22), _edicao(1, saga: 't')]),
        hasLength(3),
      );
    });
  });

  group('conversa', () {
    final hoje = DateTime(2026, 12, 26, 18);
    test('separa os dias e marca as novas', () {
      final linha = buildTimeline(
        [
          _msg('1', 'a', DateTime(2026, 12, 25, 21)),
          _msg('2', 'a', DateTime(2026, 12, 25, 22)),
          _msg('3', 'a', DateTime(2026, 12, 26, 9)),
          _msg('4', 'b', DateTime(2026, 12, 26, 10)),
        ],
        firstNewId: '4',
        newCount: 1,
        now: hoje,
      );
      expect(
        linha.map(
          (e) => switch (e) {
            ChatDay(:final label) => label,
            ChatNewLine(:final count) => 'novas $count',
            ChatMessage(:final data, :final showName) =>
              '${data['id']}${showName ? ' com nome' : ''}',
          },
        ),
        [
          'Ontem',
          '1 com nome',
          '2',
          'Hoje',
          '3 com nome',
          'novas 1',
          '4 com nome',
        ],
      );
    });
  });

  group('opinião no Feed', () {
    test('ida e volta mantém texto, nota e climas', () {
      final texto = reviewPostText((
        nota: 2,
        resenha: 'Bom demais [mesmo]',
        climas: ['Sombrio'],
        publicar: true,
      ));
      final lido = parseReviewPost(texto);
      expect(lido.texto, 'Bom demais [mesmo]');
      expect(lido.detalhes, ['Amei', 'Sombrio']);
    });

    test('texto comum não perde nada', () {
      expect(parseReviewPost('Só texto').texto, 'Só texto');
      expect(parseReviewPost('Só texto').detalhes, isEmpty);
    });
  });

  group('perfil', () {
    final hoje = DateTime(2026, 12, 26, 8);
    test('a sequência vale até ontem e para no primeiro dia sem leitura', () {
      DateTime d(int dia) => DateTime(2026, 12, dia, 20);
      expect(readingStreak([d(26), d(25), d(23)], now: hoje), 2);
      expect(readingStreak([d(25), d(24)], now: hoje), 2);
      expect(readingStreak([d(24)], now: hoje), 0);
    });

    test('mostra primeiro as conquistas mais próximas', () {
      final todas = achievementsOf(
        const MemberStats(lidas: 20, comentarios: 1, editoras: 1),
      );
      expect(nextAchievements(todas).map((a) => a.title), [
        'Maratonista',
        'Explorador',
      ]);
      expect(todas[1].detail, '20 de 25 edições lidas');
      expect(todas.first.detail, '1 edição lida');
    });
  });

  test('datas curtas e listas de nomes', () {
    final agora = DateTime(2026, 12, 26, 15);
    String em(DateTime d) => relativeTime(d.toIso8601String(), now: agora);
    expect(em(DateTime(2026, 12, 26, 14, 59, 40)), 'agora');
    expect(em(DateTime(2026, 12, 26, 14, 30)), 'há 30 min');
    expect(em(DateTime(2026, 12, 26, 12)), 'há 3 h');
    expect(em(DateTime(2026, 12, 25, 23)), 'ontem');
    expect(joinNames(['Ana', 'Bruno', 'Carla']), 'Ana, Bruno e Carla');
  });
}
