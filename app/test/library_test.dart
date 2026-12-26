import 'package:leitor_quadrinhos/features/library/data/library_service.dart';
import 'package:leitor_quadrinhos/features/search/data/catalog_index.dart';
import 'package:leitor_quadrinhos/shared/text_utils.dart';
import 'package:flutter_test/flutter_test.dart';

const _saga = {'id': 's', 'titulo': 'Guardião'};
final _edicoes = [
  for (final n in [3, 1, 2]) {'id': 'c$n', 'saga_id': 's', 'numero': n},
];

Json _lido(int n, {bool concluido = true, int pagina = 9}) => {
      'pagina_atual': pagina,
      'concluido': concluido,
      'atualizado_em': '2026-12-0${n}T10:00:00Z',
      'capitulos': {..._edicoes.firstWhere((c) => c['numero'] == n), 'sagas': _saga},
    };

Json _catalogo(String id, String titulo, String editora, String tipo,
        List<String> tags) =>
    {
      'id': id,
      'titulo': titulo,
      'autor': 'Lia Campos',
      'tags': tags,
      'personagens': {
        'id': 'p$id',
        'nome': 'Herói $id',
        'editora_id': editora,
        'editoras': {'id': editora, 'nome': 'Selo $editora', 'tipo': tipo},
      },
    };

void main() {
  group('progresso por saga', () {
    test('edição aberta continua na página salva', () {
      final p = buildProgress(
          [_lido(2, concluido: false, pagina: 5), _lido(1)], _edicoes).single;
      expect(p.atual!['id'], 'c2');
      expect(p.pagina, 5);
      expect((p.lidas, p.total, p.concluida), (1, 3, false));
    });

    test('edição terminada leva à próxima não lida', () {
      final p = buildProgress([_lido(1)], _edicoes).single;
      expect(p.atual!['id'], 'c2');
      expect(p.pagina, isNull);
      expect(p.atual!['sagas'], _saga);
    });

    test('quem pulou uma edição volta a ela no fim', () {
      final p = buildProgress([_lido(3), _lido(1)], _edicoes).single;
      expect(p.atual!['id'], 'c2');
    });

    test('todas lidas conclui a saga', () {
      final p =
          buildProgress([_lido(3), _lido(2), _lido(1)], _edicoes).single;
      expect(p.concluida, isTrue);
    });

    test('saga tirada de Continuar lendo volta quando é lida de novo', () {
      final antes = buildProgress([_lido(1)], _edicoes).single;
      final ocultas = {'s': antes.atualizadoEm.toIso8601String()};
      expect(LibraryService.isHidden(antes, ocultas), isTrue);
      final depois = buildProgress([_lido(2), _lido(1)], _edicoes).single;
      expect(LibraryService.isHidden(depois, ocultas), isFalse);
    });
  });

  group('busca', () {
    final index = CatalogIndex(
      sagas: [
        _catalogo('1', 'O Coração', 'a', 'hq', ['noir']),
        _catalogo('2', 'Coração de Aço', 'a', 'hq', ['magia']),
        _catalogo('3', 'Mar de Estrelas', 'b', 'manga', ['magia']),
      ],
      editoras: [
        {'id': 'a', 'nome': 'Selo a', 'tipo': 'hq'},
        {'id': 'b', 'nome': 'Selo b', 'tipo': 'manga'},
        {'id': 'c', 'nome': 'Vazia', 'tipo': 'hq'},
      ],
    );

    test('ignora acentos e traz primeiro o que começa com o texto', () {
      expect(index.search('coracao').sagas.map((s) => s['id']), ['2', '1']);
    });

    test('filtra por tipo e acha por assunto', () {
      expect(index.search('magia').sagas, hasLength(2));
      expect(
          index.search('magia', tipo: 'manga').sagas.single['id'], '3');
      expect(index.assuntos.first, 'magia');
    });

    test('esconde editora sem sagas', () {
      expect(index.editorasDe(null).map((e) => e['id']), ['a', 'b']);
    });

    test('a pasta Sagas não conta como personagem', () {
      final saga = _catalogo('4', 'Evento', 'a', 'hq', []);
      (saga['personagens'] as Map)['nome'] = 'Sagas';
      final comPasta = CatalogIndex(sagas: [saga], editoras: []);
      expect(comPasta.search('sagas').personagens, isEmpty);
      expect(comPasta.search('evento').sagas, hasLength(1));
    });

    test('o filtro de edições aceita acentos e não deixa curinga passar', () {
      expect(editionPattern('sao%'), '%s___%');
    });
  });

  test('dia relativo', () {
    final agora = DateTime(2026, 12, 25, 9);
    String dia(DateTime d) => relativeDay(d.toIso8601String(), now: agora);
    expect(dia(DateTime(2026, 12, 25, 1)), 'hoje');
    expect(dia(DateTime(2026, 12, 24, 23)), 'ontem');
    expect(dia(DateTime(2026, 12, 21)), 'segunda');
    expect(dia(DateTime(2026, 12, 1)), '01/12');
    expect(relativeDay(null), '');
  });
}
