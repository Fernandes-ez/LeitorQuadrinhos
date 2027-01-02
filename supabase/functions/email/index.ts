import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
// @deno-types="npm:@types/nodemailer@8"
import nodemailer from 'npm:nodemailer@11';

import { montarEmail } from '../_shared/emails.ts';
import { corsHeaders } from '../_shared/google_drive.ts';

const LEVA = 10;

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

/// Envia, pelo Gmail do clube, os e-mails que estão em email_fila. Não recebe
/// nada de quem chama, por isso não exige credencial.
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return json({ error: 'Método não permitido.' }, 405);
  }

  const usuario = Deno.env.get('EMAIL_USUARIO')?.trim();
  // O Google mostra a senha de app em grupos de quatro letras.
  const senha = Deno.env.get('EMAIL_SENHA')?.replace(/\s/g, '');
  if (!usuario || !senha) {
    // A fila espera; nada se perde até a senha ser cadastrada.
    return json({ error: 'Envio de e-mail não configurado.' }, 503);
  }

  // As funções do Supabase não alcançam as portas 25 e 587.
  const correio = nodemailer.createTransport({
    host: 'smtp.gmail.com',
    port: 465,
    secure: true,
    auth: { user: usuario, pass: senha },
    connectionTimeout: 15_000,
  });

  try {
    const admin = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    );
    let enviados = 0;
    let falhas = 0;

    while (true) {
      const { data: leva, error } = await admin.rpc('email_retirar', {
        p_limite: LEVA,
      });
      if (error) throw error;
      if (leva.length === 0) break;

      for (const item of leva) {
        try {
          const { assunto, html, texto } = montarEmail(item);
          await correio.sendMail({
            from: { name: 'Alexandria Comics', address: usuario },
            to: { name: '', address: item.email },
            subject: assunto,
            html,
            text: texto,
          });
          enviados++;
        } catch (err) {
          falhas++;
          console.error('email', item.tipo, String(err));
          continue;
        }
        const { error: erroAoApagar } = await admin
          .from('email_fila')
          .delete()
          .eq('id', item.id);
        if (erroAoApagar) console.error('email: fila', erroAoApagar);
      }
    }
    return json({ ok: falhas === 0, enviados, falhas });
  } catch (err) {
    console.error('email', err);
    return json({ error: 'Não foi possível enviar os e-mails.' }, 500);
  } finally {
    correio.close();
  }
});
