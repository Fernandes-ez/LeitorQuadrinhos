import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

import { corsHeaders } from '../_shared/google_drive.ts';

/// Teto de pedidos em aberto: a função é pública, e isto impede que alguém
/// crie contas sem fim.
const MAX_PENDENTES = 50;

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

/// Autocadastro: cria a conta sem perfil. Sem perfil o banco não libera nada,
/// até um administrador aceitar a solicitação.
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return json({ error: 'Método não permitido.' }, 405);
  }

  try {
    const body = await req.json().catch(() => null) ?? {};
    const texto = (v: unknown) => (typeof v === 'string' ? v.trim() : '');
    const nome = texto(body.nome);
    const email = texto(body.email).toLowerCase();
    const mensagem = texto(body.mensagem);
    const password = typeof body.password === 'string' ? body.password : '';

    if (nome.length < 2 || nome.length > 60) {
      return json({ error: 'Informe um nome de 2 a 60 letras.' }, 400);
    }
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return json({ error: 'E-mail inválido.' }, 400);
    }
    if (password.length < 6 || password.length > 72) {
      return json({ error: 'A senha deve ter de 6 a 72 caracteres.' }, 400);
    }
    if (mensagem.length > 280) {
      return json({ error: 'A mensagem pode ter até 280 letras.' }, 400);
    }

    const admin = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    );

    const { count, error: countError } = await admin
      .from('solicitacoes_cadastro')
      .select('id', { count: 'exact', head: true })
      .eq('status', 'pendente');
    if (countError) throw countError;
    if ((count ?? 0) >= MAX_PENDENTES) {
      return json(
        { error: 'Há muitas solicitações em espera. Tente mais tarde.' },
        429,
      );
    }

    const { data: created, error: createError } =
      await admin.auth.admin.createUser({
        email,
        password,
        email_confirm: true,
      });
    if (createError || !created.user) {
      if (createError?.code === 'email_exists') {
        return json(
          { error: 'Este e-mail já tem cadastro. Tente entrar com ele.' },
          409,
        );
      }
      if (createError?.code === 'weak_password') {
        return json({ error: 'Escolha uma senha mais forte.' }, 400);
      }
      throw createError ?? new Error('Conta não criada.');
    }

    const { error: insertError } = await admin
      .from('solicitacoes_cadastro')
      .insert({ id: created.user.id, nome, email, mensagem });
    if (insertError) {
      await admin.auth.admin.deleteUser(created.user.id);
      throw insertError;
    }

    return json({ ok: true });
  } catch (err) {
    console.error('signup-request', err);
    return json(
      { error: 'Não foi possível enviar a solicitação. Tente de novo.' },
      500,
    );
  }
});
