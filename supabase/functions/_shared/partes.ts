import type { DriveItem } from './acervo.ts';
import { emParalelo } from './paralelo.ts';

export const contagemZerada = () => ({
  editoras: 0,
  personagens: 0,
  sagas: 0,
  capitulos: 0,
  removidos: 0,
});
export type Contagem = ReturnType<typeof contagemZerada>;

/** Folga para responder antes do teto de 150 s do Supabase. */
const PRAZO_MS = 140_000;
const EDITORAS_JUNTAS = 3;

/**
 * Varre cada editora em uma chamada própria da função, cada uma com o seu
 * limite de tempo. Uma editora que falha não impede as outras.
 */
export async function varrerPorEditora(
  url: string,
  headers: Record<string, string>,
  editoras: DriveItem[],
  prazoMs = PRAZO_MS,
) {
  const prazo = AbortSignal.timeout(prazoMs);
  const counts = contagemZerada();
  const atalhosSemAcesso: string[] = [];
  const falhas: string[] = [];

  await emParalelo(editoras, EDITORAS_JUNTAS, async (editora) => {
    try {
      const res = await fetch(url, {
        method: 'POST',
        headers: { ...headers, 'Content-Type': 'application/json' },
        body: JSON.stringify({ editora: editora.id }),
        signal: prazo,
      });
      const texto = await res.text();
      if (!res.ok) throw new Error(`${res.status} ${texto.slice(0, 200)}`);
      const parte = JSON.parse(texto);
      for (const k of Object.keys(counts) as (keyof Contagem)[]) {
        counts[k] += parte.counts[k];
      }
      atalhosSemAcesso.push(...parte.atalhosSemAcesso);
    } catch (err) {
      const motivo = prazo.aborted
        ? 'tempo esgotado'
        : err instanceof Error
        ? err.message
        : String(err);
      falhas.push(`${editora.name} (${motivo})`);
    }
  });

  return { counts, atalhosSemAcesso, falhas };
}
