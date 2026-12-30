import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  ApplicationServer,
  exportApplicationServerKey,
  exportVapidKeys,
  generateVapidKeys,
  importVapidKeys,
  PushMessageError,
  Urgency,
} from 'jsr:@negrel/webpush@0.5.0';

import { corsHeaders } from '../_shared/google_drive.ts';
import { emParalelo } from '../_shared/paralelo.ts';

/// Os serviços de push pedem um contato de quem envia.
const CONTATO = 'https://alexandriaaa.netlify.app';
const VALIDADE_S = 3 * 24 * 60 * 60;
const LEVA = 200;
const ENVIOS_JUNTOS = 20;

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

// deno-lint-ignore no-explicit-any
async function carregarChaves(admin: any): Promise<CryptoKeyPair> {
  const ler = async () => {
    const { data, error } = await admin
      .from('push_chaves')
      .select('chaves')
      .maybeSingle();
    if (error) throw error;
    return data?.chaves;
  };
  let chaves = await ler();
  if (!chaves) {
    const novas = await exportVapidKeys(
      await generateVapidKeys({ extractable: true }),
    );
    // Se duas chamadas criarem ao mesmo tempo, vale a primeira gravada.
    const { error } = await admin
      .from('push_chaves')
      .upsert({ id: true, chaves: novas }, { ignoreDuplicates: true });
    if (error) throw error;
    chaves = await ler();
  }
  return await importVapidKeys(chaves, { extractable: true });
}

/// GET devolve a chave pública, para o aparelho se inscrever. POST esvazia a
/// fila; não recebe nada de quem chama, por isso não exige credencial.
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    const admin = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    );
    const vapidKeys = await carregarChaves(admin);

    if (req.method === 'GET') {
      return json({ chave: await exportApplicationServerKey(vapidKeys) });
    }
    if (req.method !== 'POST') {
      return json({ error: 'Método não permitido.' }, 405);
    }

    const servidor = await ApplicationServer.new({
      contactInformation: CONTATO,
      vapidKeys,
    });
    let enviados = 0;
    let falhas = 0;
    const encerrados = new Set<string>();

    while (true) {
      const { data: avisos, error } = await admin.rpc('push_retirar', {
        p_limite: LEVA,
      });
      if (error) throw error;
      if (avisos.length === 0) break;

      // deno-lint-ignore no-explicit-any
      await emParalelo(avisos, ENVIOS_JUNTOS, async (a: any) => {
        if (encerrados.has(a.endpoint)) return;
        try {
          await servidor
            .subscribe({
              endpoint: a.endpoint,
              keys: { p256dh: a.p256dh, auth: a.auth },
            })
            .pushTextMessage(
              JSON.stringify({
                titulo: a.titulo,
                corpo: a.corpo,
                destino: a.destino,
                marca: a.marca,
              }),
              { ttl: VALIDADE_S, urgency: Urgency.High },
            );
          enviados++;
        } catch (err) {
          falhas++;
          const status = err instanceof PushMessageError
            ? err.response.status
            : 0;
          // O app foi desinstalado ou a permissão foi retirada.
          if (status === 404 || status === 410) encerrados.add(a.endpoint);
          else console.error('push', new URL(a.endpoint).host, String(err));
        }
      });
    }

    for (const endpoint of encerrados) {
      await admin.from('push_inscricoes').delete().eq('endpoint', endpoint);
    }
    return json({ ok: true, enviados, falhas });
  } catch (err) {
    console.error('push', err);
    return json({ error: 'Não foi possível enviar as notificações.' }, 500);
  }
});
