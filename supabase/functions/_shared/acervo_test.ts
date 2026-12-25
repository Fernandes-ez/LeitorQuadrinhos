import { Acervo, FOLDER_MIME, SHORTCUT_MIME } from './acervo.ts';

function assertEquals(actual: unknown, expected: unknown) {
  const [a, e] = [JSON.stringify(actual), JSON.stringify(expected)];
  if (a !== e) throw new Error(`esperado ${e}, veio ${a}`);
}

type Resposta = { status?: number; body: unknown };

/** Drive de mentira: `pastas` responde às listagens e `arquivos` às buscas. */
async function comDrive(
  pastas: Record<string, Resposta>,
  arquivos: Record<string, Resposta>,
  teste: () => Promise<void>,
) {
  const original = globalThis.fetch;
  globalThis.fetch = (input, init) => {
    const req = new Request(input as string, init);
    const url = new URL(req.url);
    const pasta = url.searchParams.get('q')?.match(/^'([^']+)'/)?.[1];
    const r = pasta ? pastas[pasta] : arquivos[url.pathname.split('/').pop()!];
    const { status, body } = r ?? { status: 404, body: 'File not found' };
    return Promise.resolve(
      new Response(JSON.stringify(body), { status: status ?? 200 }),
    );
  };
  try {
    await teste();
  } finally {
    globalThis.fetch = original;
  }
}

const atalho = (name: string, targetId: string, targetMimeType: string) => ({
  id: `atalho-${targetId}`,
  name,
  mimeType: SHORTCUT_MIME,
  shortcutDetails: { targetId, targetMimeType },
});
const cbz = (id: string, name: string) => ({
  id,
  name,
  mimeType: 'application/zip',
  size: '10',
});
const lista = (...files: unknown[]) => ({ body: { files } });

Deno.test('segue atalho de pasta', async () => {
  await comDrive(
    {
      raiz: lista(atalho('Batman', 'alheia', FOLDER_MIME)),
      alheia: lista(cbz('c1', 'Batman 1.cbz')),
    },
    {},
    async () => {
      const acervo = new Acervo('t');
      const [pasta] = (await acervo.listar('raiz'))!;
      assertEquals(pasta, { id: 'alheia', name: 'Batman', mimeType: FOLDER_MIME });
      assertEquals((await acervo.listar('alheia'))!.map((i) => i.id), ['c1']);
      assertEquals(acervo.atalhosSemAcesso, []);
    },
  );
});

for (const [caso, resposta] of [
  ['404', { status: 404, body: 'File not found' }],
  ['lista vazia', lista()],
] as [string, Resposta][]) {
  Deno.test(`atalho de pasta sem acesso (${caso}) é pulado`, async () => {
    await comDrive(
      { raiz: lista(atalho('Perdida', 'negada', FOLDER_MIME)), negada: resposta },
      {},
      async () => {
        const acervo = new Acervo('t');
        await acervo.listar('raiz');
        assertEquals(await acervo.listar('negada'), null);
        assertEquals(acervo.atalhosSemAcesso, ['Perdida']);
      },
    );
  });
}

Deno.test('excesso de pedidos e pasta própria sem acesso interrompem', async () => {
  await comDrive(
    {
      raiz: lista(atalho('Cheia', 'cota', FOLDER_MIME)),
      cota: { status: 403, body: 'userRateLimitExceeded' },
    },
    {},
    async () => {
      const acervo = new Acervo('t');
      await acervo.listar('raiz');
      for (const id of ['cota', 'inexistente']) {
        let falhou = false;
        await acervo.listar(id).catch(() => (falhou = true));
        assertEquals(falhou, true);
      }
    },
  );
});

Deno.test('atalho de arquivo traz nome e tamanho, sem repetir nem travar', async () => {
  await comDrive(
    {
      raiz: lista(
        cbz('c1', 'A 1.cbz'),
        atalho('A 1 de novo.cbz', 'c1', 'application/zip'),
        atalho('Edição dois', 'c2', 'application/zip'),
        atalho('Sumiu.cbz', 'c3', 'application/zip'),
      ),
    },
    {
      c1: { body: cbz('c1', 'A 1.cbz') },
      c2: { body: { ...cbz('c2', 'A 2.cbz'), size: '99' } },
    },
    async () => {
      const acervo = new Acervo('t');
      const itens = (await acervo.listar('raiz'))!;
      assertEquals(itens.map((i) => [i.name, i.size]), [
        ['A 1.cbz', '10'],
        ['A 2.cbz', '99'],
      ]);
      assertEquals(acervo.estaIncompleta('raiz'), true);
      assertEquals(acervo.atalhosSemAcesso, ['Sumiu.cbz']);
    },
  );
});
