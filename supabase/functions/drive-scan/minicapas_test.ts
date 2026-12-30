import { pedirMinicapas } from './minicapas.ts';

function igual(obtido: unknown, esperado: unknown) {
  if (obtido !== esperado) {
    throw new Error(`esperado ${esperado}, obtido ${obtido}`);
  }
}

Deno.test('pede só as minicapas, sem varrer de novo', async () => {
  let corpo = '';
  let autorizacao: string | null = null;
  const ok = await pedirMinicapas('abc\n', (_, init) => {
    corpo = String(init?.body);
    autorizacao = new Headers(init?.headers).get('authorization');
    return Promise.resolve(new Response(null, { status: 204 }));
  });
  igual(ok, true);
  igual(autorizacao, 'Bearer abc');
  igual(corpo, '{"ref":"main","inputs":{"pular_varredura":"true"}}');
});

Deno.test('sem token, recusa ou queda da rede não derrubam a varredura', async () => {
  igual(await pedirMinicapas(undefined), false);
  igual(
    await pedirMinicapas('x', () =>
      Promise.resolve(new Response('{}', { status: 401 }))),
    false,
  );
  igual(
    await pedirMinicapas('x', () => Promise.reject(new Error('rede'))),
    false,
  );
});
