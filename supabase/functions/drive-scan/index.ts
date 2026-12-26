import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  corsHeaders,
  getGoogleAccessToken,
  getServiceAccount,
  requireAuthenticatedPerfil,
} from '../_shared/google_drive.ts';
import { Acervo, type DriveItem, FOLDER_MIME } from '../_shared/acervo.ts';
import { emParalelo } from '../_shared/paralelo.ts';
import {
  type Contagem,
  contagemZerada,
  varrerPorEditora,
} from '../_shared/partes.ts';

const PERSONAGENS_JUNTOS = 4;
const SAGAS_JUNTAS = 3;
const MANGAS_JUNTOS = 6;

function findImageId(items: DriveItem[], prefix: string): string | null {
  const lower = prefix.toLowerCase();
  const exact = items.find(
    (item) =>
      item.mimeType !== FOLDER_MIME &&
      item.name.toLowerCase().startsWith(lower),
  );
  if (exact) return exact.id;

  const anyImage = items.find((item) => {
    if (item.mimeType === FOLDER_MIME) return false;
    const n = item.name.toLowerCase();
    return (
      n.endsWith('.jpg') ||
      n.endsWith('.jpeg') ||
      n.endsWith('.png') ||
      n.endsWith('.webp')
    );
  });
  return anyImage?.id ?? null;
}

const COMIC_EXTENSIONS = ['.cbz', '.cbr', '.pdf', '.zip'];

function isComicFile(item: DriveItem): boolean {
  if (item.mimeType === FOLDER_MIME) return false;
  const lower = item.name.toLowerCase();
  return COMIC_EXTENSIONS.some((ext) => lower.endsWith(ext));
}

/** O app não abre RAR: o .cbr espera virar .cbz para entrar no catálogo. */
function aguardaConversao(item: DriveItem): boolean {
  return item.name.toLowerCase().endsWith('.cbr');
}

/** Só há arquivos à espera de conversão: a saga apareceria vazia. */
function soAguardando(items: DriveItem[]): boolean {
  return items.length > 0 && items.every(aguardaConversao);
}

function stripComicExtension(filename: string): string {
  return filename.replace(/\.(cbz|cbr|pdf|zip)$/i, '');
}

interface ComicWithPath {
  item: DriveItem;
  relativePath: string;
  subLabel: string;
}

async function listComicFilesRecursive(
  acervo: Acervo,
  folderId: string,
  depth = 0,
  prefix = '',
): Promise<
  { items: DriveItem[]; comics: ComicWithPath[]; completo: boolean } | null
> {
  const items = await acervo.listar(folderId);
  if (!items) return null;
  let completo = !acervo.estaIncompleta(folderId);
  const comics: ComicWithPath[] = items
    .filter(isComicFile)
    .map((item) => ({
      item,
      relativePath: prefix ? `${prefix}/${item.name}` : item.name,
      subLabel: prefix,
    }));

  // Suporta até 3 níveis extras dentro da saga (ex: Volumes / Edições / Arcos)
  if (depth < 3) {
    const subfolders = items
      .filter((i) => i.mimeType === FOLDER_MIME)
      .sort((a, b) =>
        a.name.localeCompare(b.name, undefined, { numeric: true })
      );
    for (const sub of subfolders) {
      const nextPrefix = prefix ? `${prefix} • ${sub.name}` : sub.name;
      const nested = await listComicFilesRecursive(
        acervo,
        sub.id,
        depth + 1,
        nextPrefix,
      );
      if (!nested?.completo) completo = false;
      if (nested) comics.push(...nested.comics);
    }
  }

  // O mesmo arquivo pode chegar por dois caminhos; o banco recusaria o lote.
  const vistos = new Set<string>();
  const unicos = comics.filter(
    (c) => !vistos.has(c.item.id) && vistos.add(c.item.id),
  );
  return { items, comics: unicos, completo };
}

function parseChapterNumber(filename: string, fallbackIndex: number): number {
  const match = filename.match(/(\d+)/);
  if (match) {
    const parsed = Number.parseInt(match[1], 10);
    if (!Number.isNaN(parsed)) return parsed;
  }
  return fallbackIndex;
}

async function pruneMissingByKey(
  // deno-lint-ignore no-explicit-any
  adminClient: any,
  table: string,
  keyCol: string,
  activeKeys: string[],
  parentCol?: string,
  parentId?: string,
): Promise<number> {
  let query = adminClient.from(table).select(`id, ${keyCol}`);
  if (parentCol && parentId) {
    query = query.eq(parentCol, parentId);
  }
  const { data: existing, error } = await query;
  if (error || !existing) return 0;

  const activeSet = new Set(activeKeys);
  const staleIds = (existing as Array<Record<string, string>>)
    .filter((row) => !activeSet.has(row[keyCol]))
    .map((row) => row.id);

  if (staleIds.length === 0) return 0;
  await adminClient.from(table).delete().in('id', staleIds);
  return staleIds.length;
}

/** Varre uma editora inteira: personagens, sagas e capítulos. */
async function varrerEditora(
  // deno-lint-ignore no-explicit-any
  adminClient: any,
  acervo: Acervo,
  editoraFolder: DriveItem,
): Promise<Contagem> {
  const counts = contagemZerada();
  // Separado do `await` porque somas em paralelo se perderiam no `+=`.
  const remover = async (
    table: string,
    keyCol: string,
    activeKeys: string[],
    parentCol: string,
    parentId: string,
  ) => {
    const n = await pruneMissingByKey(
      adminClient,
      table,
      keyCol,
      activeKeys,
      parentCol,
      parentId,
    );
    counts.removidos += n;
  };

  const editoraItems = await acervo.listar(editoraFolder.id);
  // Atalho sem acesso: mantém no catálogo o que já existia.
  if (!editoraItems) return counts;
  const logoId = findImageId(editoraItems, 'logo.');

  const { data: editoraRow, error: edErr } = await adminClient
    .from('editoras')
    .upsert(
      {
        drive_folder_id: editoraFolder.id,
        nome: editoraFolder.name,
        logo_drive_id: logoId,
      },
      { onConflict: 'drive_folder_id' },
    )
    .select('id, tipo')
    .single();

  if (edErr) throw edErr;
  counts.editoras++;

  const isMangaRoot =
    editoraRow.tipo === 'manga' || /mang[aá]/i.test(editoraFolder.name);

  if (isMangaRoot && editoraRow.tipo !== 'manga') {
    await adminClient
      .from('editoras')
      .update({ tipo: 'manga' })
      .eq('id', editoraRow.id);
  }

  if (isMangaRoot) {
    // Estrutura de Mangás: Mangás -> Nome do Mangá (saga) -> capítulos
    const { data: mangaPersonagem, error: mpErr } = await adminClient
      .from('personagens')
      .upsert(
        {
          editora_id: editoraRow.id,
          drive_folder_id: editoraFolder.id,
          nome: editoraFolder.name,
          icone_drive_id: logoId,
        },
        { onConflict: 'drive_folder_id' },
      )
      .select('id')
      .single();

    if (mpErr) throw mpErr;
    counts.personagens++;

    const mangaFolders = editoraItems.filter(
      (i) => i.mimeType === FOLDER_MIME,
    );

    await emParalelo(mangaFolders, MANGAS_JUNTOS, async (mangaFolder) => {
      const conteudo = await listComicFilesRecursive(
        acervo,
        mangaFolder.id,
      );
      if (!conteudo) return;
      const { items: mangaItems, comics: rawComics, completo } = conteudo;
      if (soAguardando(rawComics.map((c) => c.item))) return;
      const capaId =
        findImageId(mangaItems, 'capa.') ??
        findImageId(mangaItems, 'icone.');

      const { data: sagaRow, error: saErr } = await adminClient
        .from('sagas')
        .upsert(
          {
            personagem_id: mangaPersonagem.id,
            drive_folder_id: mangaFolder.id,
            titulo: mangaFolder.name,
            capa_drive_id: capaId,
            ordem_leitura: parseChapterNumber(mangaFolder.name, 1),
          },
          { onConflict: 'drive_folder_id' },
        )
        .select('id, sinopse, autor, tags')
        .single();

      if (saErr) throw saErr;
      counts.sagas++;

      const cbzFiles = rawComics.sort((a, b) =>
        a.relativePath.localeCompare(b.relativePath, undefined, {
          numeric: true,
        })
      );

      const hasSubfolders = cbzFiles.some((c) => c.subLabel.length > 0);
      if (cbzFiles.length > 0) {
        const capRows = cbzFiles.flatMap((entry, idx) => {
          if (aguardaConversao(entry.item)) return [];
          const baseTitle = stripComicExtension(entry.item.name);
          const titulo = entry.subLabel
            ? `${entry.subLabel} • ${baseTitle}`
            : baseTitle;
          const numero = hasSubfolders
            ? idx + 1
            : parseChapterNumber(entry.item.name, idx + 1);
          return {
            saga_id: sagaRow.id,
            drive_file_id: entry.item.id,
            numero,
            titulo,
            tamanho_bytes: entry.item.size
              ? Number(entry.item.size)
              : null,
          };
        });

        const { error: capErr } = await adminClient
          .from('capitulos')
          .upsert(capRows, { onConflict: 'drive_file_id' });

        if (capErr) throw capErr;
        counts.capitulos += capRows.length;
      }

      if (completo) {
        await remover(
          'capitulos',
          'drive_file_id',
          cbzFiles.map((e) => e.item.id),
          'saga_id',
          sagaRow.id,
        );
      }
    });

    await remover(
      'sagas',
      'drive_folder_id',
      mangaFolders.map((f) => f.id),
      'personagem_id',
      mangaPersonagem.id,
    );

    // Remove personagens antigos criados quando a pasta era tratada como HQ
    await adminClient
      .from('personagens')
      .delete()
      .eq('editora_id', editoraRow.id)
      .neq('drive_folder_id', editoraFolder.id);

    return counts;
  }

  // Nível 2: Personagens / Franquias
  const personagemFolders = editoraItems.filter(
    (i) => i.mimeType === FOLDER_MIME,
  );

  await emParalelo(personagemFolders, PERSONAGENS_JUNTOS, async (personagemFolder) => {
    const personagemItems = await acervo.listar(personagemFolder.id);
    if (!personagemItems) return;
    const iconeId = findImageId(personagemItems, 'icone.');

    const { data: personagemRow, error: peErr } = await adminClient
      .from('personagens')
      .upsert(
        {
          editora_id: editoraRow.id,
          drive_folder_id: personagemFolder.id,
          nome: personagemFolder.name,
          icone_drive_id: iconeId,
        },
        { onConflict: 'drive_folder_id' },
      )
      .select('id')
      .single();

    if (peErr) throw peErr;
    counts.personagens++;

    // Arquivos direto no nível 2 (comum em Mangás: Editora -> Obra -> capítulos)
    const directComics = personagemItems
      .filter(isComicFile)
      .sort((a, b) =>
        a.name.localeCompare(b.name, undefined, { numeric: true })
      );

    if (directComics.length > 0 && !soAguardando(directComics)) {
      const { data: directSagaRow, error: dsErr } = await adminClient
        .from('sagas')
        .upsert(
          {
            personagem_id: personagemRow.id,
            drive_folder_id: personagemFolder.id,
            titulo: personagemFolder.name,
            capa_drive_id: iconeId,
          },
          { onConflict: 'drive_folder_id' },
        )
        .select('id, sinopse, autor, tags')
        .single();

      if (dsErr) throw dsErr;
      counts.sagas++;

      const capRows = directComics.flatMap((cbz, idx) => {
        if (aguardaConversao(cbz)) return [];
        return [{
          saga_id: directSagaRow.id,
          drive_file_id: cbz.id,
          numero: parseChapterNumber(cbz.name, idx + 1),
          titulo: stripComicExtension(cbz.name),
          tamanho_bytes: cbz.size ? Number(cbz.size) : null,
        }];
      });

      const { error: capErr } = await adminClient
        .from('capitulos')
        .upsert(capRows, { onConflict: 'drive_file_id' });

      if (capErr) throw capErr;
      counts.capitulos += capRows.length;

      if (!acervo.estaIncompleta(personagemFolder.id)) {
        await remover(
          'capitulos',
          'drive_file_id',
          directComics.map((c) => c.id),
          'saga_id',
          directSagaRow.id,
        );
      }
    }

    // Nível 3: Sagas / Arcos
    const sagaFolders = personagemItems.filter(
      (i) => i.mimeType === FOLDER_MIME,
    );

    await emParalelo(sagaFolders, SAGAS_JUNTAS, async (sagaFolder) => {
      const conteudo = await listComicFilesRecursive(
        acervo,
        sagaFolder.id,
      );
      if (!conteudo) return;
      const { items: sagaItems, comics: rawComics, completo } = conteudo;
      if (soAguardando(rawComics.map((c) => c.item))) return;
      const capaId = findImageId(sagaItems, 'capa.');

      const ordemLeitura = parseChapterNumber(sagaFolder.name, 1);
      const { data: sagaRow, error: saErr } = await adminClient
        .from('sagas')
        .upsert(
          {
            personagem_id: personagemRow.id,
            drive_folder_id: sagaFolder.id,
            titulo: sagaFolder.name,
            capa_drive_id: capaId,
            ordem_leitura: ordemLeitura,
          },
          { onConflict: 'drive_folder_id' },
        )
        .select('id, sinopse, autor, tags')
        .single();

      if (saErr) throw saErr;
      counts.sagas++;

      // Capítulos (.cbz, .cbr, .pdf, .zip) em lote ordenados por caminho relativo
      const cbzFiles = rawComics.sort((a, b) =>
        a.relativePath.localeCompare(b.relativePath, undefined, {
          numeric: true,
        })
      );

      const hasSubfolders = cbzFiles.some((c) => c.subLabel.length > 0);
      if (cbzFiles.length > 0) {
        const capRows = cbzFiles.flatMap((entry, idx) => {
          if (aguardaConversao(entry.item)) return [];
          const baseTitle = stripComicExtension(entry.item.name);
          const titulo = entry.subLabel
            ? `${entry.subLabel} • ${baseTitle}`
            : baseTitle;
          const numero = hasSubfolders
            ? idx + 1
            : parseChapterNumber(entry.item.name, idx + 1);
          return {
            saga_id: sagaRow.id,
            drive_file_id: entry.item.id,
            numero,
            titulo,
            tamanho_bytes: entry.item.size
              ? Number(entry.item.size)
              : null,
          };
        });

        const { error: capErr } = await adminClient
          .from('capitulos')
          .upsert(capRows, { onConflict: 'drive_file_id' });

        if (capErr) throw capErr;
        counts.capitulos += capRows.length;
      }

      if (completo) {
        await remover(
          'capitulos',
          'drive_file_id',
          cbzFiles.map((e) => e.item.id),
          'saga_id',
          sagaRow.id,
        );
      }
    });

    const activeSagaFolders = [
      ...sagaFolders.map((f) => f.id),
      ...(directComics.length > 0 ||
          acervo.estaIncompleta(personagemFolder.id)
        ? [personagemFolder.id]
        : []),
    ];
    await remover(
      'sagas',
      'drive_folder_id',
      activeSagaFolders,
      'personagem_id',
      personagemRow.id,
    );
  });

  await remover(
    'personagens',
    'drive_folder_id',
    personagemFolders.map((f) => f.id),
    'editora_id',
    editoraRow.id,
  );
  return counts;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    const cronHeader = req.headers.get('x-cron-secret');
    const expectedCron = Deno.env.get('DRIVE_SCAN_CRON_SECRET');
    let adminClient;

    if (
      cronHeader &&
      expectedCron &&
      expectedCron.length >= 16 &&
      cronHeader === expectedCron
    ) {
      adminClient = createClient(
        Deno.env.get('SUPABASE_URL')!,
        Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
      );
    } else {
      const auth = await requireAuthenticatedPerfil(req);
      if ('error' in auth) {
        return new Response(JSON.stringify({ error: auth.error }), {
          status: auth.status,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        });
      }

      if (!auth.perfil.is_admin) {
        return new Response(
          JSON.stringify({ error: 'Apenas administradores podem escanear.' }),
          {
            status: 403,
            headers: { ...corsHeaders, 'Content-Type': 'application/json' },
          },
        );
      }
      adminClient = auth.adminClient;
    }

    const rootFolderId = Deno.env.get('DRIVE_ROOT_FOLDER_ID');
    if (!rootFolderId) {
      throw new Error('Secret DRIVE_ROOT_FOLDER_ID não configurado.');
    }

    const acervo = new Acervo(await getGoogleAccessToken(getServiceAccount()));

    const rootItems = (await acervo.listar(rootFolderId)) ?? [];
    const editoraFolders = rootItems.filter((i) => i.mimeType === FOLDER_MIME);
    // Raiz vazia é sinal de problema no Drive, não de acervo apagado.
    if (editoraFolders.length === 0) {
      throw new Error('Nenhuma pasta de editora encontrada na raiz do acervo.');
    }

    const { editora: editoraId } = await req.json().catch(() => ({}));
    if (editoraId) {
      const editoraFolder = editoraFolders.find((f) => f.id === editoraId);
      if (!editoraFolder) throw new Error('Editora não encontrada no acervo.');
      const counts = await varrerEditora(adminClient, acervo, editoraFolder);
      const { atalhosSemAcesso } = acervo;
      return new Response(
        JSON.stringify({ ok: true, counts, atalhosSemAcesso }),
        { headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
      );
    }

    // Repassa a credencial de quem chamou: cada parte confere o acesso de novo.
    const credenciais: Record<string, string> = {};
    for (const nome of ['authorization', 'apikey', 'x-cron-secret']) {
      const valor = req.headers.get(nome);
      if (valor) credenciais[nome] = valor;
    }
    const { counts, atalhosSemAcesso, falhas } = await varrerPorEditora(
      `${Deno.env.get('SUPABASE_URL')}/functions/v1/drive-scan`,
      credenciais,
      editoraFolders,
    );
    if (falhas.length > 0) {
      throw new Error(
        `Não terminou de varrer: ${falhas.join('; ')}. ` +
          'O que já estava no catálogo foi mantido.',
      );
    }

    // Só remove editoras depois que todas as partes terminaram.
    counts.removidos += await pruneMissingByKey(
      adminClient,
      'editoras',
      'drive_folder_id',
      editoraFolders.map((f) => f.id),
    );

    return new Response(
      JSON.stringify({ ok: true, counts, atalhosSemAcesso }),
      { headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
    );
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    return new Response(JSON.stringify({ error: message }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
});
