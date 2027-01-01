import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/features/catalog/presentation/saga_detail_page.dart';
import 'package:leitor_quadrinhos/features/feed/data/feed_service.dart';
import 'package:leitor_quadrinhos/features/feed/data/mentions.dart';
import 'package:leitor_quadrinhos/features/feed/presentation/mention_field.dart';
import 'package:leitor_quadrinhos/features/notifications/data/notices_service.dart';
import 'package:leitor_quadrinhos/features/search/data/catalog_index.dart';

Mention _pessoa(String nome) =>
    Mention(kind: MentionKind.pessoa, id: nome, nome: nome);

Json _saga(String id, String titulo, String personagem, {String? pasta}) => {
  'id': id,
  'titulo': titulo,
  'personagem_id': personagem,
  'drive_folder_id': pasta ?? id,
  'personagens': {
    'id': personagem,
    'nome': personagem,
    'drive_folder_id': personagem,
    'editora_id': 'm',
    'editoras': {'id': 'm', 'nome': 'Marvel', 'tipo': 'hq'},
  },
};

void main() {
  group('texto com marcas', () {
    test('o nome mais longo ganha e palavras maiores não contam', () {
      final marcas = [_pessoa('Ana'), _pessoa('Ana Lima')];
      final partes = splitMentions('Oi @Ana Lima, @Ana e @Anabela', marcas);
      expect(partes.map((p) => p.text), [
        'Oi ',
        '@Ana Lima',
        ', ',
        '@Ana',
        ' e @Anabela',
      ]);
      expect(partes.map((p) => p.mention?.nome), [
        null,
        'Ana Lima',
        null,
        'Ana',
        null,
      ]);
    });

    test('só ficam as marcas que continuam no texto', () {
      final marcas = [_pessoa('Ana'), _pessoa('Bruno')];
      expect(usedMentions('@Bruno e @Bruno', marcas).map((m) => m.nome), [
        'Bruno',
      ]);
    });

    test('ignora marcas estragadas vindas do banco', () {
      expect(
        Mention.parseAll([
          {'tipo': 'saga', 'id': 's', 'nome': 'Farol'},
          {'tipo': 'outro', 'id': 's', 'nome': 'x'},
          {'tipo': 'saga', 'nome': 'x'},
          3,
        ]).map((m) => m.nome),
        ['Farol'],
      );
      expect(Mention.parseAll(null), isEmpty);
    });
  });

  test('sabe quando há um @ sendo escrito', () {
    final ana = [_pessoa('Ana')];
    String? query(String t, [List<Mention> m = const []]) =>
        activeMention(t, t.length, m)?.query;
    expect(query('Oi @'), '');
    expect(query('Oi @guerra civ'), 'guerra civ');
    expect(query('ana@email'), isNull);
    expect(query('sem nada'), isNull);
    expect(query('@Ana adorei', ana), isNull);
    expect(query('@Ana e @Br', ana), 'Br');
  });

  test('acha pessoas, editora, personagem, saga e pasta', () {
    final index = CatalogIndex(
      sagas: [
        _saga('1', 'Guerra Civil', 'Sagas'),
        _saga('2', 'Homem-Aranha (2018)', 'Homem-Aranha'),
        // A pasta do personagem é a própria saga.
        _saga('3', 'Visão', 'Visão', pasta: 'Visão'),
      ],
      editoras: [
        {'id': 'm', 'nome': 'Marvel'},
      ],
    );
    final fonte = MentionSource([
      ...MentionSource.fromPeople([
        {'id': 'a', 'nome': 'Mara'},
      ]),
      ...MentionSource.fromCatalog(index, [
        {'saga_id': '2', 'pasta': 'Anuais'},
        {'saga_id': 'sumiu', 'pasta': 'x'},
      ]),
    ]);
    List<(MentionKind, String)> busca(String q) => [
      for (final m in fonte.search(q)) (m.kind, m.nome),
    ];
    expect(busca(''), [(MentionKind.pessoa, 'Mara')]);
    expect(busca('mar'), [
      (MentionKind.pessoa, 'Mara'),
      (MentionKind.editora, 'Marvel'),
      (MentionKind.personagem, 'Sagas: Marvel'),
    ]);
    expect(busca('homem aranha'), [
      (MentionKind.personagem, 'Homem-Aranha'),
      (MentionKind.saga, 'Homem-Aranha (2018)'),
      (MentionKind.pasta, 'Homem-Aranha (2018): Anuais'),
    ]);
    expect(busca('anuais').single.$1, MentionKind.pasta);
    expect(busca('visao'), [(MentionKind.saga, 'Visão')]);
    expect(busca('civil'), [(MentionKind.saga, 'Guerra Civil')]);
  });

  test('o campo troca o @ pela marca e distingue nomes iguais', () {
    final campo = MentionController(load: () async => MentionSource(const []));
    void escreve(String t) => campo.value = TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: t.length),
    );
    escreve('Li @gue');
    campo.pick(const Mention(kind: MentionKind.saga, id: '1', nome: 'Guerra'));
    expect(campo.text, 'Li @Guerra ');
    expect(campo.active, isNull);

    campo.startMention();
    expect(campo.text, 'Li @Guerra @');
    campo.pick(
      const Mention(
        kind: MentionKind.saga,
        id: '2',
        nome: 'Guerra',
        detalhe: 'Saga, DC',
      ),
    );
    expect(campo.text, 'Li @Guerra @Guerra (Saga, DC) ');
    expect(campo.marcas.map((m) => m.id), ['1', '2']);

    campo.prepend(_pessoa('Ana'));
    expect(campo.text, startsWith('@Ana Li @Guerra'));
    escreve('nada');
    expect(campo.marcas, isEmpty);
  });

  test('as respostas ficam na conversa certa, com as curtidas', () {
    final c = buildThreads([
      {'id': '1', 'usuario_id': 'a', 'feed_comentarios_curtidas': null},
      {
        'id': '2',
        'usuario_id': 'b',
        'feed_comentarios_curtidas': [
          {'usuario_id': 'eu'},
          {'usuario_id': 'a'},
        ],
      },
      {'id': '3', 'usuario_id': 'a', 'parent_id': '1'},
      {'id': '4', 'usuario_id': 'b', 'parent_id': '1'},
    ], 'eu');
    expect(c.map((x) => x.id), ['1', '2']);
    expect(c.first.respostas.map((x) => x.id), ['3', '4']);
    expect((c.last.likes, c.last.liked), (2, true));
  });

  test('um comentário gera um aviso só, o mais direto', () {
    Notice n(NoticeKind k, String? id) => Notice(
      kind: k,
      destaque: 'Ana',
      texto: '',
      criadoEm: '2027-01-01T10:00:00Z',
      comentarioId: id,
    );
    expect(
      dropRepeated([
        n(NoticeKind.comment, '1'),
        n(NoticeKind.reply, '1'),
        n(NoticeKind.mention, '1'),
        n(NoticeKind.comment, '2'),
        n(NoticeKind.mention, '2'),
        n(NoticeKind.like, null),
      ]).map((x) => x.kind),
      [NoticeKind.reply, NoticeKind.mention, NoticeKind.like],
    );
  });

  test('a pasta marcada inclui as pastas dentro dela', () {
    bool em(String titulo) => inEditionGroup({'titulo': titulo}, 'Anuais');
    expect(em('Anuais • Edição 1'), isTrue);
    expect(em('Anuais • 2018 • Edição 1'), isTrue);
    expect(em('Anuais antigos • Edição 1'), isFalse);
    expect(em('Edição 1'), isFalse);
  });
}
