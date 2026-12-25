/**
 * Executa `tarefa` para cada item, no máximo `limite` ao mesmo tempo.
 * No primeiro erro não começa mais nenhuma, espera as que já estavam em
 * andamento e só então repassa o erro.
 */
export async function emParalelo<T>(
  itens: T[],
  limite: number,
  tarefa: (item: T) => Promise<void>,
): Promise<void> {
  const fila = [...itens];
  const erros: unknown[] = [];
  const trabalhar = async () => {
    while (fila.length > 0 && erros.length === 0) {
      try {
        await tarefa(fila.shift()!);
      } catch (err) {
        erros.push(err);
      }
    }
  };
  await Promise.all(Array.from({ length: limite }, trabalhar));
  if (erros.length > 0) throw erros[0];
}
