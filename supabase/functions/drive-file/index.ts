import {
  corsHeaders,
  getGoogleAccessToken,
  getServiceAccount,
  requireAuthenticatedPerfil,
} from '../_shared/google_drive.ts';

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
    let fileId = url.searchParams.get('fileId');

    if (!fileId && req.method === 'POST') {
      const body = await req.json().catch(() => ({}));
      fileId = body.fileId as string | undefined ?? null;
    }

    if (!fileId || !/^[a-zA-Z0-9_-]{10,120}$/.test(fileId)) {
      return new Response(JSON.stringify({ error: 'Parâmetro fileId inválido.' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    const accessToken = await getGoogleAccessToken(getServiceAccount());
    const driveHeaders: Record<string, string> = {
      Authorization: `Bearer ${accessToken}`,
    };
    const rangeHeader = req.headers.get('Range');
    if (rangeHeader) {
      driveHeaders['Range'] = rangeHeader;
    }

    const driveRes = await fetch(
      `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}?alt=media&supportsAllDrives=true`,
      { headers: driveHeaders },
    );

    if (!driveRes.ok && driveRes.status !== 206) {
      const errText = await driveRes.text();
      return new Response(
        JSON.stringify({ error: `Drive API: ${driveRes.status} ${errText}` }),
        {
          status: driveRes.status,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        },
      );
    }

    const headers = new Headers(corsHeaders);
    headers.set(
      'Content-Type',
      driveRes.headers.get('Content-Type') ?? 'application/octet-stream',
    );
    headers.set('Cache-Control', 'private, max-age=86400');
    for (const h of ['Content-Length', 'Content-Range', 'Accept-Ranges', 'ETag']) {
      const val = driveRes.headers.get(h);
      if (val) headers.set(h, val);
    }

    return new Response(driveRes.body, { status: driveRes.status, headers });
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    return new Response(JSON.stringify({ error: message }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
});
