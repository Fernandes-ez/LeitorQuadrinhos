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
  if (lower.includes('__macosx')) return false;
  return IMAGE_EXTS.some((ext) => lower.endsWith(ext));
}

async function inflateRaw(data: Uint8Array): Promise<Uint8Array> {
  const ds = new DecompressionStream('deflate-raw');
  const writer = ds.writable.getWriter();
  writer.write(data);
  writer.close();
  const out = await new Response(ds.readable).arrayBuffer();
  return new Uint8Array(out);
}

/**
 * Percorre os headers locais (PK\x03\x04) no início de um .cbz/.zip
 * e extrai a primeira imagem encontrada sem baixar o arquivo inteiro.
 */
async function extractFirstImageFromZipPrefix(
  bytes: Uint8Array,
): Promise<{ data: Uint8Array; mime: string } | null> {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let offset = 0;

  while (offset + 30 <= bytes.length) {
    const sig = view.getUint32(offset, true);
    if (sig !== 0x04034b50) break;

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

    // Se usa data descriptor (bit 3) com compSize 0, não dá para pular sem ler tudo
    if ((flags & 0x08) !== 0 && compSize === 0) break;

    const dataEnd = dataStart + compSize;
    if (dataEnd > bytes.length) break;

    if (isImageName(filename) && compSize > 0) {
      const slice = bytes.subarray(dataStart, dataEnd);
      if (method === 0) {
        return { data: slice, mime: getMimeType(filename) };
      }
      if (method === 8) {
        const inflated = await inflateRaw(slice);
        return { data: inflated, mime: getMimeType(filename) };
      }
    }

    offset = dataEnd;
  }

  return null;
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
    if (!fileId) {
      return new Response(
        JSON.stringify({ error: 'Parâmetro fileId obrigatório.' }),
        {
          status: 400,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        },
      );
    }

    const accessToken = await getGoogleAccessToken(getServiceAccount());
    // Baixa apenas os primeiros 1.5 MB do arquivo para extrair a capa rapidamente
    const driveRes = await fetch(
      `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}?alt=media&supportsAllDrives=true`,
      {
        headers: {
          Authorization: `Bearer ${accessToken}`,
          Range: 'bytes=0-1572863',
        },
      },
    );

    if (!driveRes.ok && driveRes.status !== 206) {
      return new Response(null, { status: 404, headers: corsHeaders });
    }

    const bytes = new Uint8Array(await driveRes.arrayBuffer());
    const image = await extractFirstImageFromZipPrefix(bytes);
    if (!image) {
      return new Response(null, { status: 404, headers: corsHeaders });
    }

    const headers = new Headers(corsHeaders);
    headers.set('Content-Type', image.mime);
    headers.set('Cache-Control', 'public, max-age=86400');

    return new Response(image.data, { status: 200, headers });
  } catch {
    return new Response(null, { status: 404, headers: corsHeaders });
  }
});
