import { FOLDER_MIME } from './acervo.ts';
import { emParalelo } from './paralelo.ts';
import { varrerPorEditora } from './partes.ts';

function assertEquals(actual: unknown, expected: unknown) {
  const [a, e] = [JSON.stringify(actual), JSON.stringify(expected)];
  if (a !== e) throw new Error(`esperado ${e}, veio ${a}`);
}

const espera = (ms: number) => new Promise((ok) => setTimeout(ok, ms));
const pastas = ['a', 'b', 'c'].map((id) => ({
  id,
  name: id.toUpperCase(),
  mimeType: FOLDER_MIME,
}));

async function comFetch(
  resposta: (editora: string, init: RequestInit) => Promise<Response>,
  teste: () => Promise<void>,
) {
  const original = globalThis.fetch;
  globalThis.fetch = (_url, init) =>
    resposta(JSON.parse(init!.body as string).editora, init!);
  try {
    await teste();
  } finally {
    globalThis.fetch = original;
  }
}

const parte = (removidos: number) =>
  new Response(JSON.stringify({
    ok: true,
    counts: { editoras: 1, personagens: 2, sagas: 3, capitulos: 4, removidos },
    atalhosSemAcesso: [],
  }));

Deno.test('emParalelo respeita o limite e para no primeiro erro', async () => {
  let juntas = 0;
  let maximo = 0;
  const feitas: number[] = [];
  let erro = '';
  await emParalelo([1, 2, 3, 4, 5, 6], 2, async (n) => {
    maximo = Math.max(maximo, ++juntas);
    await espera(5);
    juntas--;
    if (n === 3) throw new Error('falhou');
    feitas.push(n);
  }).catch((e) => (erro = e.message));
  assertEquals([maximo, juntas, erro], [2, 0, 'falhou']);
  assertEquals(feitas, [1, 2, 4]);
});

Deno.test('soma as partes e repassa a credencial', async () => {
  await comFetch(
    (_, init) => {
      assertEquals(new Headers(init.headers).get('x-cron-secret'), 's');
      return Promise.resolve(parte(1));
    },
    async () => {
      const r = await varrerPorEditora('http://f', { 'x-cron-secret': 's' }, pastas);
      assertEquals(r.counts, {
        editoras: 3,
        personagens: 6,
        sagas: 9,
        capitulos: 12,
        removidos: 3,
      });
      assertEquals(r.falhas, []);
    },
  );
});

Deno.test('uma editora que falha ou demora não impede as outras', async () => {
  await comFetch(
    (id, init) => {
      if (id === 'a') {
        return Promise.resolve(new Response('limite', { status: 546 }));
      }
      if (id === 'b') return Promise.resolve(parte(0));
      return new Promise((_, falhar) =>
        init.signal!.addEventListener('abort', () => falhar(init.signal!.reason))
      );
    },
    async () => {
      const r = await varrerPorEditora('http://f', {}, pastas, 50);
      assertEquals(r.counts.editoras, 1);
      assertEquals(r.falhas, ['A (546 limite)', 'C (tempo esgotado)']);
    },
  );
});
