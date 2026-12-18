import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  corsHeaders,
  getGoogleAccessToken,
  getServiceAccount,
  requireAuthenticatedPerfil,
} from '../_shared/google_drive.ts';

interface DriveItem {
  id: string;
  name: string;
  mimeType: string;
  size?: string;
  shortcutDetails?: {
    targetId?: string;
    targetMimeType?: string;
  };
}

const FOLDER_MIME = 'application/vnd.google-apps.folder';
const SHORTCUT_MIME = 'application/vnd.google-apps.shortcut';

function normalizeItem(raw: DriveItem): DriveItem {
  if (raw.mimeType === SHORTCUT_MIME && raw.shortcutDetails?.targetId) {
    return {
      id: raw.shortcutDetails.targetId,
      name: raw.name,
      mimeType: raw.shortcutDetails.targetMimeType ?? raw.mimeType,
      size: raw.size,
    };
  }
  return raw;
}

async function listFolderChildren(
  accessToken: string,
  folderId: string,
): Promise<DriveItem[]> {
  const items: DriveItem[] = [];
  let pageToken: string | undefined;

  do {
    const params = new URLSearchParams({
      q: `'${folderId}' in parents and trashed = false`,
      fields: 'nextPageToken, files(id, name, mimeType, size, shortcutDetails)',
      pageSize: '1000',
      supportsAllDrives: 'true',
      includeItemsFromAllDrives: 'true',
    });
    if (pageToken) params.set('pageToken', pageToken);

    const res = await fetch(
      `https://www.googleapis.com/drive/v3/files?${params.toString()}`,
      { headers: { Authorization: `Bearer ${accessToken}` } },
    );

    if (!res.ok) {
      const errText = await res.text();
      throw new Error(`Drive API (${folderId}): ${res.status} ${errText}`);
    }

    const json = await res.json();
    const batch = ((json.files ?? []) as DriveItem[]).map(normalizeItem);
    items.push(...batch);
    pageToken = json.nextPageToken as string | undefined;
  } while (pageToken);

  return items;
}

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

function stripComicExtension(filename: string): string {
  return filename.replace(/\.(cbz|cbr|pdf|zip)$/i, '');
}

function decodeXmlEntities(raw: string): string {
  return raw
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .trim();
}

function extractXmlTag(xml: string, tag: string): string {
  const m = xml.match(new RegExp(`<${tag}>([\\s\\S]*?)</${tag}>`, 'i'));
  return m ? decodeXmlEntities(m[1]) : '';
}

async function inflateRaw(data: Uint8Array): Promise<Uint8Array> {
  const ds = new DecompressionStream('deflate-raw');
  const writer = ds.writable.getWriter();
  writer.write(data);
  writer.close();
  const out = await new Response(ds.readable).arrayBuffer();
  return new Uint8Array(out);
}

async function tryExtractComicInfo(
  accessToken: string,
  item: DriveItem,
): Promise<{ sinopse: string; autor: string; tags: string[] } | null> {
  const lower = item.name.toLowerCase();
  if (!lower.endsWith('.cbz') && !lower.endsWith('.zip')) return null;

  const totalSize = Number.parseInt(item.size ?? '0', 10);
  if (!totalSize || totalSize < 22) return null;

  try {
    const tailStart = Math.max(0, totalSize - 65536);
    const tailRes = await fetch(
      `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(item.id)}?alt=media&supportsAllDrives=true`,
      {
        headers: {
          Authorization: `Bearer ${accessToken}`,
          Range: `bytes=${tailStart}-${totalSize - 1}`,
        },
      },
    );
    if (!tailRes.ok && tailRes.status !== 206) return null;
    const tail = new Uint8Array(await tailRes.arrayBuffer());
    const tv = new DataView(tail.buffer, tail.byteOffset, tail.byteLength);

    let eocdOffset = -1;
    for (let i = tail.length - 22; i >= 0; i--) {
      if (tv.getUint32(i, true) === 0x06054b50) {
        eocdOffset = i;
        break;
      }
    }
    if (eocdOffset < 0) return null;

    const cdOffset = tv.getUint32(eocdOffset + 16, true);
    const cdSize = tv.getUint32(eocdOffset + 12, true);
    const cdLocalStart = cdOffset - tailStart;
    if (cdLocalStart < 0 || cdLocalStart + cdSize > tail.length) return null;

    let pos = cdLocalStart;
    const cdEnd = cdLocalStart + cdSize;
    let found: { method: number; compSize: number; localOffset: number } | null = null;

    while (pos + 46 <= cdEnd) {
      if (tv.getUint32(pos, true) !== 0x02014b50) break;
      const method = tv.getUint16(pos + 10, true);
      const compSize = tv.getUint32(pos + 20, true);
      const nameLen = tv.getUint16(pos + 28, true);
      const extraLen = tv.getUint16(pos + 30, true);
      const commentLen = tv.getUint16(pos + 32, true);
      const localOffset = tv.getUint32(pos + 42, true);

      const name = new TextDecoder().decode(tail.subarray(pos + 46, pos + 46 + nameLen));
      if (name.toLowerCase().endsWith('comicinfo.xml') && compSize > 0 && compSize < 262144) {
        found = { method, compSize, localOffset };
        break;
      }
      pos += 46 + nameLen + extraLen + commentLen;
    }

    if (!found) return null;

    const chunkRes = await fetch(
      `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(item.id)}?alt=media&supportsAllDrives=true`,
      {
        headers: {
          Authorization: `Bearer ${accessToken}`,
          Range: `bytes=${found.localOffset}-${found.localOffset + 30 + 512 + found.compSize - 1}`,
        },
      },
    );
    if (!chunkRes.ok && chunkRes.status !== 206) return null;
    const chunk = new Uint8Array(await chunkRes.arrayBuffer());
    if (chunk.length < 30) return null;

    const lv = new DataView(chunk.buffer, chunk.byteOffset, chunk.byteLength);
    if (lv.getUint32(0, true) !== 0x04034b50) return null;
    const dataStart = 30 + lv.getUint16(26, true) + lv.getUint16(28, true);
    const dataEnd = dataStart + found.compSize;
    if (dataEnd > chunk.length) return null;

    const slice = chunk.subarray(dataStart, dataEnd);
    const rawXml = found.method === 0 ? slice : await inflateRaw(slice);
    const xml = new TextDecoder().decode(rawXml);

    const sinopse = extractXmlTag(xml, 'Summary');
    const writer = extractXmlTag(xml, 'Writer') || extractXmlTag(xml, 'Penciller');
    const rawTags = [extractXmlTag(xml, 'Tags'), extractXmlTag(xml, 'Genre')]
      .filter(Boolean)
      .join(',');
    const tags = Array.from(
      new Set(
        rawTags
          .split(/[,;]/)
          .map((t) => t.trim())
          .filter(Boolean),
      ),
    ).slice(0, 12);

    if (!sinopse && !writer && tags.length === 0) return null;
    return { sinopse, autor: writer, tags };
  } catch {
    return null;
  }
}

async function enrichSagaFromComicInfo(
  adminClient: ReturnType<typeof createClient>,
  accessToken: string,
  sagaRow: { id: string; sinopse?: string | null; autor?: string | null; tags?: string[] | null },
  firstComic?: DriveItem,
  budget?: { remaining: number },
): Promise<void> {
  if (!firstComic || (budget && budget.remaining <= 0)) return;
  const needsSinopse = !(sagaRow.sinopse ?? '').trim();
  const needsAutor = !(sagaRow.autor ?? '').trim();
  const needsTags = !sagaRow.tags || sagaRow.tags.length === 0;
  if (!needsSinopse && !needsAutor && !needsTags) return;

  if (budget) budget.remaining--;
  const info = await tryExtractComicInfo(accessToken, firstComic);
  if (!info) return;

  const update: Record<string, unknown> = {};
  if (needsSinopse && info.sinopse) update.sinopse = info.sinopse;
  if (needsAutor && info.autor) update.autor = info.autor;
  if (needsTags && info.tags.length > 0) update.tags = info.tags;
  if (Object.keys(update).length === 0) return;

  await adminClient.from('sagas').update(update).eq('id', sagaRow.id);
}

interface ComicWithPath {
  item: DriveItem;
  relativePath: string;
  subLabel: string;
}

async function listComicFilesRecursive(
  accessToken: string,
  folderId: string,
  depth = 0,
  prefix = '',
): Promise<{ items: DriveItem[]; comics: ComicWithPath[] }> {
  const items = await listFolderChildren(accessToken, folderId);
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
        accessToken,
        sub.id,
        depth + 1,
        nextPrefix,
      );
      comics.push(...nested.comics);
    }
  }

  return { items, comics };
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

    const accessToken = await getGoogleAccessToken(getServiceAccount());

    const counts = {
      editoras: 0,
      personagens: 0,
      sagas: 0,
      capitulos: 0,
      removidos: 0,
    };
    const comicInfoBudget = { remaining: 5 };

    // Nível 1: Editoras
    const rootItems = await listFolderChildren(accessToken, rootFolderId);
    const editoraFolders = rootItems.filter((i) => i.mimeType === FOLDER_MIME);

    for (const editoraFolder of editoraFolders) {
      const editoraItems = await listFolderChildren(
        accessToken,
        editoraFolder.id,
      );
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

        for (const mangaFolder of mangaFolders) {
          const { items: mangaItems, comics: rawComics } =
              await listComicFilesRecursive(accessToken, mangaFolder.id);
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
          await enrichSagaFromComicInfo(
            adminClient,
            accessToken,
            sagaRow,
            cbzFiles[0]?.item,
            comicInfoBudget,
          );

          const hasSubfolders = cbzFiles.some((c) => c.subLabel.length > 0);
          if (cbzFiles.length > 0) {
            const capRows = cbzFiles.map((entry, idx) => {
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

          counts.removidos += await pruneMissingByKey(
            adminClient,
            'capitulos',
            'drive_file_id',
            cbzFiles.map((e) => e.item.id),
            'saga_id',
            sagaRow.id,
          );
        }

        counts.removidos += await pruneMissingByKey(
          adminClient,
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

        continue;
      }

      // Nível 2: Personagens / Franquias
      const personagemFolders = editoraItems.filter(
        (i) => i.mimeType === FOLDER_MIME,
      );

      for (const personagemFolder of personagemFolders) {
        const personagemItems = await listFolderChildren(
          accessToken,
          personagemFolder.id,
        );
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

        if (directComics.length > 0) {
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
          await enrichSagaFromComicInfo(
            adminClient,
            accessToken,
            directSagaRow,
            directComics[0],
            comicInfoBudget,
          );

          const capRows = directComics.map((cbz, idx) => ({
            saga_id: directSagaRow.id,
            drive_file_id: cbz.id,
            numero: parseChapterNumber(cbz.name, idx + 1),
            titulo: stripComicExtension(cbz.name),
            tamanho_bytes: cbz.size ? Number(cbz.size) : null,
          }));

          const { error: capErr } = await adminClient
            .from('capitulos')
            .upsert(capRows, { onConflict: 'drive_file_id' });

          if (capErr) throw capErr;
          counts.capitulos += capRows.length;

          counts.removidos += await pruneMissingByKey(
            adminClient,
            'capitulos',
            'drive_file_id',
            directComics.map((c) => c.id),
            'saga_id',
            directSagaRow.id,
          );
        }

        // Nível 3: Sagas / Arcos
        const sagaFolders = personagemItems.filter(
          (i) => i.mimeType === FOLDER_MIME,
        );

        for (const sagaFolder of sagaFolders) {
          const { items: sagaItems, comics: rawComics } =
              await listComicFilesRecursive(accessToken, sagaFolder.id);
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
          await enrichSagaFromComicInfo(
            adminClient,
            accessToken,
            sagaRow,
            cbzFiles[0]?.item,
            comicInfoBudget,
          );

          const hasSubfolders = cbzFiles.some((c) => c.subLabel.length > 0);
          if (cbzFiles.length > 0) {
            const capRows = cbzFiles.map((entry, idx) => {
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

          counts.removidos += await pruneMissingByKey(
            adminClient,
            'capitulos',
            'drive_file_id',
            cbzFiles.map((e) => e.item.id),
            'saga_id',
            sagaRow.id,
          );
        }

        const activeSagaFolders = [
          ...sagaFolders.map((f) => f.id),
          ...(directComics.length > 0 ? [personagemFolder.id] : []),
        ];
        counts.removidos += await pruneMissingByKey(
          adminClient,
          'sagas',
          'drive_folder_id',
          activeSagaFolders,
          'personagem_id',
          personagemRow.id,
        );
      }

      counts.removidos += await pruneMissingByKey(
        adminClient,
        'personagens',
        'drive_folder_id',
        personagemFolders.map((f) => f.id),
        'editora_id',
        editoraRow.id,
      );
    }

    counts.removidos += await pruneMissingByKey(
      adminClient,
      'editoras',
      'drive_folder_id',
      editoraFolders.map((f) => f.id),
    );

    return new Response(JSON.stringify({ ok: true, counts }), {
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    return new Response(JSON.stringify({ error: message }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
});
