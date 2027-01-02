import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

export const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type, range',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  // O leitor na Web precisa ler estes cabeçalhos para abrir página por página.
  'Access-Control-Expose-Headers': 'Content-Range, Content-Length, Accept-Ranges',
  'Access-Control-Max-Age': '7200',
};

export interface ServiceAccount {
  client_email: string;
  private_key: string;
}

export function getServiceAccount(): ServiceAccount {
  const raw = Deno.env.get('GOOGLE_SERVICE_ACCOUNT_JSON');
  if (!raw) {
    throw new Error('Secret GOOGLE_SERVICE_ACCOUNT_JSON não configurado.');
  }
  const parsed = JSON.parse(raw) as ServiceAccount;
  if (!parsed.client_email || !parsed.private_key) {
    throw new Error('GOOGLE_SERVICE_ACCOUNT_JSON inválido.');
  }
  return parsed;
}

function base64UrlEncode(input: Uint8Array | string): string {
  const bytes =
    typeof input === 'string' ? new TextEncoder().encode(input) : input;
  let binary = '';
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const cleaned = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, '')
    .replace(/-----END PRIVATE KEY-----/g, '')
    .replace(/\s+/g, '');
  const binary = atob(cleaned);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes.buffer;
}

let cachedAccessToken: string | null = null;
let cachedTokenExpiresAt = 0;

export async function getGoogleAccessToken(
  sa: ServiceAccount,
): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedAccessToken && now < cachedTokenExpiresAt - 120) {
    return cachedAccessToken;
  }

  const header = base64UrlEncode(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claim = base64UrlEncode(
    JSON.stringify({
      iss: sa.client_email,
      scope: 'https://www.googleapis.com/auth/drive.readonly',
      aud: 'https://oauth2.googleapis.com/token',
      exp: now + 3600,
      iat: now,
    }),
  );

  const unsignedToken = `${header}.${claim}`;
  const key = await crypto.subtle.importKey(
    'pkcs8',
    pemToArrayBuffer(sa.private_key),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );

  const signature = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    key,
    new TextEncoder().encode(unsignedToken),
  );

  const assertion = `${unsignedToken}.${base64UrlEncode(new Uint8Array(signature))}`;

  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Erro ao autenticar Service Account: ${res.status} ${text}`);
  }

  const data = await res.json();
  cachedAccessToken = data.access_token as string;
  cachedTokenExpiresAt = now + ((data.expires_in as number | undefined) ?? 3600);
  return cachedAccessToken;
}

export async function requireAuthenticatedPerfil(req: Request) {
  const authHeader = req.headers.get('Authorization');
  if (!authHeader) {
    return { error: 'Token de autenticação ausente.', status: 401 };
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY')!;
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;

  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
  });

  const {
    data: { user },
    error: userError,
  } = await userClient.auth.getUser();

  if (userError || !user) {
    return { error: 'Sessão inválida ou expirada.', status: 401 };
  }

  const adminClient = createClient(supabaseUrl, serviceRoleKey);
  const { data: perfil, error: perfilError } = await adminClient
    .from('perfis')
    .select('id, nome, is_admin, dono, ativo, banimentos(ate)')
    .eq('id', user.id)
    .maybeSingle();

  if (perfilError || !perfil) {
    return { error: 'Perfil não encontrado.', status: 403 };
  }

  if (!perfil.ativo) {
    return { error: 'Conta desativada pelo administrador.', status: 403 };
  }

  // Há no máximo um banimento por pessoa, e por isso vem um objeto.
  const banimento = perfil.banimentos as unknown as
    | { ate: string | null }
    | null;
  if (banimento?.ate && new Date(banimento.ate) > new Date()) {
    return { error: 'Conta banida temporariamente.', status: 403 };
  }

  return { adminClient, perfil, user };
}
