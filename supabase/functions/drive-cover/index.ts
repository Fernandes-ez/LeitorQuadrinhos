import {
  corsHeaders,
  getGoogleAccessToken,
  getServiceAccount,
  requireAuthenticatedPerfil,
} from '../_shared/google_drive.ts';

const IMAGE_EXTS = ['.jpg', '.jpeg', '.png', '.webp', '.gif'];

function getMimeType(filename: string): string {
  const lower = filename.toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.gif')) return 'image/gif';
  return 'image/jpeg';
}

function isImageName(filename: string): boolean {
  const lower = filename.toLowerCase();
  if (lower.includes('__macosx') || lower.endsWith('/')) return false;
  return IMAGE_EXTS.some((ext) => lower.endsWith(ext));
}

async function inflateRaw(data: Uint8Array): Promise<Uint8Array> {
  const ds = new DecompressionStream('deflate-raw');
  const writer = ds.writable.getWriter();
  writer.write(new Uint8Array(data));
  writer.close();
  const out = await new Response(ds.readable).arrayBuffer();
  return new Uint8Array(out);
}

async function fetchDriveRange(
  accessToken: string,
  fileId: string,
  rangeHeader: string,
): Promise<{ bytes: Uint8Array; totalSize: number | null } | null> {
  const res = await fetch(
    `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}?alt=media&supportsAllDrives=true`,
    {
      headers: {
        Authorization: `Bearer ${accessToken}`,
        Range: rangeHeader,
      },
    },
  );
  if (!res.ok && res.status !== 206) return null;
  const contentRange = res.headers.get('Content-Range');
  let totalSize: number | null = null;
  if (contentRange) {
    const match = contentRange.match(/\/(\d+)$/);
    if (match) totalSize = Number.parseInt(match[1], 10);
  }
  return { bytes: new Uint8Array(await res.arrayBuffer()), totalSize };
}

/**
 * Caminho rápido: percorre headers locais (PK\x03\x04) no início do arquivo.
 */
async function extractFromPrefix(
  bytes: Uint8Array,
): Promise<{ data: Uint8Array; mime: string } | null> {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let offset = 0;

  while (offset + 30 <= bytes.length) {
    if (view.getUint32(offset, true) !== 0x04034b50) break;

    const flags = view.getUint16(offset + 6, true);
    const method = view.getUint16(offset + 8, true);
    const compSize = view.getUint32(offset + 18, true);
    const nameLen = view.getUint16(offset + 26, true);
    const extraLen = view.getUint16(offset + 28, true);

    const nameStart = offset + 30;
    const dataStart = nameStart + nameLen + extraLen;
    if (nameStart + nameLen > bytes.length) break;

    const filename = new TextDecoder().decode(
      bytes.subarray(nameStart, nameStart + nameLen),
    );

    if ((flags & 0x08) !== 0 && compSize === 0) {
      return null; // Precisa ler o Central Directory
    }

    const dataEnd = dataStart + compSize;
    if (dataEnd > bytes.length) break;

    if (isImageName(filename) && compSize > 0) {
      const slice = bytes.subarray(dataStart, dataEnd);
      if (method === 0) return { data: slice, mime: getMimeType(filename) };
      if (method === 8) {
        return { data: await inflateRaw(slice), mime: getMimeType(filename) };
      }
    }

    offset = dataEnd;
  }

  return null;
}

/**
 * Fallback robusto: lê o Central Directory no final do ZIP (últimos 64 KB)
 * para encontrar exatamente o offset e tamanho da primeira imagem.
 */
async function extractViaCentralDirectory(
  accessToken: string,
  fileId: string,
  totalSize: number | null,
): Promise<{ data: Uint8Array; mime: string } | null> {
  if (!totalSize || totalSize < 22) return null;
  const tailStart = Math.max(0, totalSize - 65536);
  const tailRes = await fetchDriveRange(
    accessToken,
    fileId,
    `bytes=${tailStart}-${totalSize - 1}`,
  );
  const tail = tailRes?.bytes;
  if (!tail || tail.length < 22) return null;

  const view = new DataView(tail.buffer, tail.byteOffset, tail.byteLength);

  // Localiza End of Central Directory (PK\x05\x06) de trás para frente
  let eocdOffset = -1;
  for (let i = tail.length - 22; i >= 0; i--) {
    if (view.getUint32(i, true) === 0x06054b50) {
      eocdOffset = i;
      break;
    }
  }
  if (eocdOffset === -1) return null;

  const cdSize = view.getUint32(eocdOffset + 12, true);
  const cdOffset = view.getUint32(eocdOffset + 16, true);
  if (cdSize === 0 || cdSize > 2_000_000) return null;

  const cdRes = await fetchDriveRange(
    accessToken,
    fileId,
    `bytes=${cdOffset}-${cdOffset + cdSize - 1}`,
  );
  const cdBytes = cdRes?.bytes;
  if (!cdBytes) return null;

  const cdView = new DataView(
    cdBytes.buffer,
    cdBytes.byteOffset,
    cdBytes.byteLength,
  );

  let pos = 0;
  let bestEntry: {
    name: string;
    method: number;
    compSize: number;
    localOffset: number;
  } | null = null;

  while (pos + 46 <= cdBytes.length) {
    if (cdView.getUint32(pos, true) !== 0x02014b50) break;

    const method = cdView.getUint16(pos + 10, true);
    const compSize = cdView.getUint32(pos + 20, true);
    const nameLen = cdView.getUint16(pos + 28, true);
    const extraLen = cdView.getUint16(pos + 30, true);
    const commentLen = cdView.getUint16(pos + 32, true);
    const localOffset = cdView.getUint32(pos + 42, true);

    const name = new TextDecoder().decode(
      cdBytes.subarray(pos + 46, pos + 46 + nameLen),
    );

    if (isImageName(name) && compSize > 0 && (method === 0 || method === 8)) {
      if (
        !bestEntry ||
        name.localeCompare(bestEntry.name, undefined, { numeric: true }) < 0
      ) {
        bestEntry = { name, method, compSize, localOffset };
      }
    }

    pos += 46 + nameLen + extraLen + commentLen;
  }

  if (!bestEntry) return null;

  // Baixa exatamente o header local + bytes comprimidos da 1ª imagem
  const chunkRes = await fetchDriveRange(
    accessToken,
    fileId,
    `bytes=${bestEntry.localOffset}-${bestEntry.localOffset + 30 + 512 + bestEntry.compSize - 1}`,
  );
  const chunk = chunkRes?.bytes;
  if (!chunk || chunk.length < 30) return null;

  const lv = new DataView(chunk.buffer, chunk.byteOffset, chunk.byteLength);
  if (lv.getUint32(0, true) !== 0x04034b50) return null;

  const nameLen = lv.getUint16(26, true);
  const extraLen = lv.getUint16(28, true);
  const dataStart = 30 + nameLen + extraLen;
  const dataEnd = dataStart + bestEntry.compSize;
  if (dataEnd > chunk.length) return null;

  const slice = chunk.subarray(dataStart, dataEnd);
  if (bestEntry.method === 0) {
    return { data: slice, mime: getMimeType(bestEntry.name) };
  }
  return {
    data: await inflateRaw(slice),
    mime: getMimeType(bestEntry.name),
  };
}

async function fetchDriveThumbnail(
  accessToken: string,
  fileId: string,
): Promise<{ data: Uint8Array; mime: string } | null> {
  const metaRes = await fetch(
    `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}?fields=thumbnailLink&supportsAllDrives=true`,
    { headers: { Authorization: `Bearer ${accessToken}` } },
  );
  if (!metaRes.ok) return null;
  const meta = (await metaRes.json()) as { thumbnailLink?: string };
  if (!meta.thumbnailLink) return null;

  const thumbUrl = meta.thumbnailLink.replace(/=s\d+$/, '=s640');
  const imgRes = await fetch(thumbUrl, {
    headers: { Authorization: `Bearer ${accessToken}` },
  });
  if (!imgRes.ok) return null;
  return {
    data: new Uint8Array(await imgRes.arrayBuffer()),
    mime: imgRes.headers.get('Content-Type') ?? 'image/jpeg',
  };
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    const auth = await requireAuthenticatedPerfil(req);
    if ('error' in auth) {
      return new Response(JSON.stringify({ error: auth.error }), {
        status: auth.status,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    const url = new URL(req.url);
    const fileId = url.searchParams.get('fileId');
    if (!fileId || !/^[a-zA-Z0-9_-]{10,120}$/.test(fileId)) {
      return new Response(
        JSON.stringify({ error: 'Parâmetro fileId inválido.' }),
        {
          status: 400,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        },
      );
    }

    // Miniatura pronta: evita abrir o arquivo no Drive e pesa bem menos.
    const { data: miniatura } = await auth.adminClient.storage
      .from('capas')
      .download(`${fileId}.webp`);
    if (miniatura) {
      return new Response(miniatura, {
        headers: {
          ...corsHeaders,
          'Content-Type': 'image/webp',
          'Cache-Control': 'private, max-age=2592000',
        },
      });
    }

    const accessToken = await getGoogleAccessToken(getServiceAccount());
    const prefixRes = await fetchDriveRange(
      accessToken,
      fileId,
      'bytes=0-524287',
    );

    let image = prefixRes ? await extractFromPrefix(prefixRes.bytes) : null;
    if (!image) {
      image = await extractViaCentralDirectory(
        accessToken,
        fileId,
        prefixRes?.totalSize ?? null,
      );
    }
    if (!image) {
      image = await fetchDriveThumbnail(accessToken, fileId);
    }

    if (!image) {
      return new Response(null, { status: 404, headers: corsHeaders });
    }

    const headers = new Headers(corsHeaders);
    headers.set('Content-Type', image.mime);
    headers.set('Cache-Control', 'private, max-age=604800');

    return new Response(new Uint8Array(image.data), { status: 200, headers });
  } catch {
    return new Response(null, { status: 404, headers: corsHeaders });
  }
});
