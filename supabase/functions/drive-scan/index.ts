import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  corsHeaders,
  getGoogleAccessToken,
  getServiceAccount,
  requireAuthenticatedPerfil,
} from '../_shared/google_drive.ts';
import { Acervo, FOLDER_MIME } from '../_shared/acervo.ts';
import { varrerPorEditora } from '../_shared/partes.ts';
import { pedirMinicapas } from './minicapas.ts';
import { varrerEditora } from './editora.ts';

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
    let peloCron = false;

    if (
      cronHeader &&
      expectedCron &&
      expectedCron.length >= 16 &&
      cronHeader === expectedCron
    ) {
      peloCron = true;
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

    // O acervo já está salvo: sem o aviso, a próxima varredura avisa.
    const { error: avisoErr } = await adminClient.rpc('avisar_edicoes_novas');
    if (avisoErr) console.error('avisar_edicoes_novas', avisoErr);

    // A rotina do GitHub já gera as minicapas depois de varrer.
    const minicapas = !peloCron &&
      await pedirMinicapas(Deno.env.get('GITHUB_ACTIONS_TOKEN'));

    return new Response(
      JSON.stringify({ ok: true, counts, atalhosSemAcesso, minicapas }),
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
