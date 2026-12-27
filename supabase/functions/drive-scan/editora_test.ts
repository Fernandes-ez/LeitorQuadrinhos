import { type Acervo, type DriveItem, FOLDER_MIME } from '../_shared/acervo.ts';
import { varrerEditora } from './editora.ts';

function assertEquals(actual: unknown, expected: unknown) {
  const [a, e] = [JSON.stringify(actual), JSON.stringify(expected)];
  if (a !== e) throw new Error(`esperado ${e}, veio ${a}`);
}

// deno-lint-ignore no-explicit-any
type Linha = Record<string, any>;

/** Banco de mentira com o pedaço do supabase-js que a varredura usa. */
class Banco {
  gravadas = 0;
  constructor(readonly tabelas: Record<string, Linha[]>) {}

  from(tabela: string) {
    const banco = this;
    const linhas = () => (banco.tabelas[tabela] ??= []);
    const filtros: ((l: Linha) => boolean)[] = [];
    let acao = () => linhas().filter((l) => filtros.every((f) => f(l)));
    const q = {
      select: () => q,
      order: () => q,
      range: (de: number, ate: number) => {
        const antes = acao;
        acao = () => antes().slice(de, ate + 1);
        return q;
      },
      eq: (c: string, v: unknown) => (filtros.push((l) => l[c] === v), q),
      in: (c: string, v: unknown[]) => (filtros.push((l) => v.includes(l[c])), q),
      upsert: (novas: Linha | Linha[], { onConflict: k }: { onConflict: string }) => {
        const feitas = [novas].flat().map((n) => {
          banco.gravadas++;
          const atual = linhas().find((l) => l[k] === n[k]);
          if (atual) return Object.assign(atual, n);
          const nova = { id: `id-${n[k]}`, ...n };
          linhas().push(nova);
          return nova;
        });
        acao = () => feitas;
        return q;
      },
      delete: () => {
        acao = () => {
          const saem = linhas().filter((l) => filtros.every((f) => f(l)));
          banco.tabelas[tabela] = linhas().filter((l) => !saem.includes(l));
          return saem;
        };
        return q;
      },
      single: () => Promise.resolve({ data: acao()[0], error: null }),
      then: (ok: (r: unknown) => void) => ok({ data: acao(), error: null }),
    };
    return q;
  }

  chaves(tabela: string, chave: string) {
    return (this.tabelas[tabela] ?? []).map((l) => l[chave]).sort();
  }
}

const pasta = (id: string): DriveItem => ({ id, name: id, mimeType: FOLDER_MIME });
const arquivo = (
  id: string,
  name: string,
  mimeType = 'application/zip',
): DriveItem => ({
  id,
  name,
  mimeType,
  size: '10',
});

function drive(
  pastas: Record<string, DriveItem[] | null>,
  incompletas: string[] = [],
) {
  return {
    listar: (id: string) =>
      id in pastas
        ? Promise.resolve(pastas[id])
        : Promise.reject(new Error(`Drive falhou em ${id}`)),
    estaIncompleta: (id: string) => incompletas.includes(id),
  } as unknown as Acervo;
}

const varrer = (banco: Banco, acervo: Acervo) =>
  varrerEditora(banco, acervo, pasta('ed'));

Deno.test('grava o que é novo e não regrava o que não mudou', async () => {
  const banco = new Banco({});
  const acervo = drive({
    ed: [pasta('p')],
    p: [pasta('s')],
    s: [arquivo('c2', 'Cap 2.cbz'), arquivo('c10', 'Cap 10.cbz')],
  });
  const counts = await varrer(banco, acervo);
  assertEquals(counts, {
    editoras: 1,
    personagens: 1,
    sagas: 1,
    capitulos: 2,
    removidos: 0,
  });
  assertEquals(banco.tabelas.capitulos.map((c) => c.numero), [2, 10]);
  banco.gravadas = 0;
  await varrer(banco, acervo);
  assertEquals(banco.gravadas, 1); // só a própria editora
});

Deno.test('CBR não convertido não entra, mas o que já estava fica', async () => {
  const banco = new Banco({});
  await varrer(
    banco,
    drive({ ed: [pasta('p')], p: [pasta('s')], s: [arquivo('c1', '1.cbz')] }),
  );
  await varrer(
    banco,
    drive({
      ed: [pasta('p')],
      p: [pasta('s'), pasta('so-cbr')],
      s: [arquivo('c1', '1.cbr'), arquivo('c2', '2.cbr'), arquivo('c3', '3.cbz')],
      'so-cbr': [arquivo('c4', '4.cbr')],
    }),
  );
  assertEquals(banco.chaves('capitulos', 'drive_file_id'), ['c1', 'c3']);
  assertEquals(banco.chaves('sagas', 'drive_folder_id'), ['s']);
});

Deno.test('sem extensão, ou com ela errada, vale o tipo do Drive', async () => {
  const banco = new Banco({});
  const pdf = 'application/pdf';
  const rar = 'application/x-rar';
  await varrer(
    banco,
    drive({
      ed: [pasta('p')],
      p: [pasta('s'), pasta('so-rar')],
      s: [
        arquivo('c1', 'Desafio Infinito 1', pdf),
        arquivo('c2', 'Capítulo 2.HU', pdf),
        arquivo('c5', 'Capítulo 2.pdt', pdf),
        arquivo('c3', '#03. Capítulo 885', pdf),
        arquivo('c4', 'Capítulo 4.cbz', 'application/octet-stream'),
        arquivo('r1', '#05. Capítulo 884', rar),
        arquivo('r2', 'Capítulo 199.cbt', rar),
        arquivo('x1', 'desktop.ini', 'application/octet-stream'),
        arquivo('x2', 'capa', 'image/jpeg'),
      ],
      'so-rar': [arquivo('r3', '#18. Capítulo 885', rar)],
    }),
  );
  const titulos = Object.fromEntries(
    banco.tabelas.capitulos.map((c) => [c.drive_file_id, c.titulo]),
  );
  assertEquals(banco.chaves('capitulos', 'drive_file_id'), [
    'c1',
    'c2',
    'c3',
    'c4',
    'c5',
  ]);
  assertEquals(
    ['c1', 'c2', 'c5', 'c3', 'c4'].map((c) => titulos[c]),
    [
      'Desafio Infinito 1',
      'Capítulo 2.HU',
      'Capítulo 2',
      '#03. Capítulo 885',
      'Capítulo 4',
    ],
  );
  assertEquals(banco.chaves('sagas', 'drive_folder_id'), ['s']);
});

Deno.test('edições soltas na editora formam uma saga com o nome dela', async () => {
  const banco = new Banco({});
  const p = [arquivo('c3', '1.cbz')];
  await varrer(
    banco,
    drive({
      ed: [arquivo('c1', 'The Boys - 1.pdf'), arquivo('c2', 'The Boys - 2.pdf'), pasta('p')],
      p,
    }),
  );
  assertEquals(banco.chaves('personagens', 'drive_folder_id'), ['ed', 'p']);
  assertEquals(banco.chaves('sagas', 'drive_folder_id'), ['ed', 'p']);
  assertEquals(banco.chaves('capitulos', 'drive_file_id'), ['c1', 'c2', 'c3']);

  await varrer(banco, drive({ ed: [pasta('p')], p }));
  assertEquals(banco.chaves('personagens', 'drive_folder_id'), ['p']);
});

Deno.test('remove o que saiu, preserva o que mudou de saga ou não abriu', async () => {
  const banco = new Banco({});
  await varrer(
    banco,
    drive({
      ed: [pasta('p'), pasta('fechado')],
      p: [pasta('s1'), pasta('s2'), pasta('s3'), pasta('s4')],
      s1: [arquivo('muda', '1.cbz'), arquivo('sai', '2.cbz')],
      s2: [arquivo('b', '1.cbz')],
      s3: [arquivo('some', '1.cbz'), arquivo('resta', '2.cbz')],
      s4: [arquivo('d', '1.cbz')],
      fechado: [pasta('sf')],
      sf: [arquivo('f', '1.cbz')],
    }),
  );
  banco.tabelas.capitulos.find((c) => c.drive_file_id === 'muda')!.id = 'com-progresso';

  const counts = await varrer(
    banco,
    drive({
      ed: [pasta('p'), pasta('fechado')],
      p: [pasta('s1'), pasta('s2'), pasta('s3')],
      s1: [],
      s2: [arquivo('b', '1.cbz'), arquivo('muda', '2.cbz')],
      s3: [arquivo('resta', '2.cbz')],
      fechado: null,
    }, ['s3']),
  );
  const muda = banco.tabelas.capitulos.find((c) => c.drive_file_id === 'muda')!;
  assertEquals([muda.id, muda.saga_id], ['com-progresso', 'id-s2']);
  assertEquals(banco.chaves('sagas', 'drive_folder_id'), ['s1', 's2', 's3', 'sf']);
  assertEquals(
    banco.chaves('capitulos', 'drive_file_id').filter((c) => c !== 'd'),
    ['b', 'f', 'muda', 'resta', 'some'],
  );
  assertEquals(counts.removidos, 2);
});

Deno.test('leitura que falha no meio não altera o catálogo', async () => {
  const banco = new Banco({});
  await varrer(
    banco,
    drive({ ed: [pasta('p')], p: [pasta('s')], s: [arquivo('c', '1.cbz')] }),
  );
  let erro = '';
  await varrer(banco, drive({ ed: [pasta('p')], p: [pasta('nova')] }))
    .catch((e) => (erro = e.message));
  assertEquals(erro, 'Drive falhou em nova');
  assertEquals(banco.chaves('sagas', 'drive_folder_id'), ['s']);
});

Deno.test('corrige o nome sem perder a saga nem a ordem de leitura', async () => {
  const banco = new Banco({});
  const saga = (name: string) =>
    drive({
      ed: [pasta('p')],
      p: [{ ...pasta('s'), name }],
      s: [arquivo('c', '1.cbz')],
    });
  await varrer(banco, saga('antigo'));
  banco.tabelas.sagas[0].id = 'com-favorito';
  const counts = await varrer(banco, saga('16 - Batman_ Morte em Família'));
  const { id, titulo, ordem_leitura } = banco.tabelas.sagas[0];
  assertEquals(
    [id, titulo, ordem_leitura, counts.removidos],
    ['com-favorito', 'Batman: Morte em Família', 16, 0],
  );
});
