const WORKFLOW =
  'https://api.github.com/repos/Fernandes-ez/LeitorQuadrinhos/actions/workflows/drive-scan-cron.yml/dispatches';

/**
 * Pede ao GitHub Actions que gere agora as minicapas que faltam: reduzir
 * imagens não cabe no limite de CPU das Edge Functions.
 *
 * Devolve se o pedido foi aceito. Uma falha aqui não invalida a varredura,
 * porque a rotina automática gera as minicapas mais tarde.
 */
export async function pedirMinicapas(
  token: string | undefined,
  buscar: typeof fetch = fetch,
): Promise<boolean> {
  if (!token) {
    console.warn('GITHUB_ACTIONS_TOKEN não configurado; minicapas adiadas.');
    return false;
  }
  try {
    const res = await buscar(WORKFLOW, {
      method: 'POST',
      headers: {
        Accept: 'application/vnd.github+json',
        Authorization: `Bearer ${token.trim()}`,
        'Content-Type': 'application/json',
        'User-Agent': 'AlexandriaComics',
      },
      body: JSON.stringify({ ref: 'main', inputs: { pular_varredura: 'true' } }),
      signal: AbortSignal.timeout(8_000),
    });
    await res.body?.cancel();
    if (!res.ok) console.error(`GitHub recusou gerar minicapas: ${res.status}`);
    return res.ok;
  } catch (err) {
    console.error('Falha ao pedir minicapas ao GitHub:', err);
    return false;
  }
}
