import {
  corsHeaders,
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

    if (!auth.perfil.is_admin) {
      return new Response(
        JSON.stringify({ error: 'Apenas administradores podem criar contas.' }),
        {
          status: 403,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        },
      );
    }

    const body = await req.json().catch(() => ({}));
    const email = (body.email as string | undefined)?.trim() ?? '';
    const password = (body.password as string | undefined) ?? '';
    const nome = (body.nome as string | undefined)?.trim() ?? '';
    const limiteAparelhos = Number(body.limite_aparelhos ?? 1) || 1;
    const isAdmin = Boolean(body.is_admin ?? false);

    if (isAdmin && !auth.perfil.dono) {
      return new Response(
        JSON.stringify({
          error: 'Só o dono do clube escolhe os administradores.',
        }),
        {
          status: 403,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        },
      );
    }

    if (!email || !email.includes('@')) {
      return new Response(JSON.stringify({ error: 'E-mail inválido.' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }
    if (password.length < 6) {
      return new Response(
        JSON.stringify({ error: 'A senha deve ter pelo menos 6 caracteres.' }),
        {
          status: 400,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        },
      );
    }
    if (!nome) {
      return new Response(JSON.stringify({ error: 'Nome obrigatório.' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    const { adminClient } = auth;
    const { data: created, error: createError } =
      await adminClient.auth.admin.createUser({
        email,
        password,
        email_confirm: true,
      });

    if (createError || !created.user) {
      return new Response(
        JSON.stringify({
          error: createError?.message ?? 'Erro ao criar usuário no Auth.',
        }),
        {
          status: 400,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        },
      );
    }

    const { error: perfilError } = await adminClient.from('perfis').insert({
      id: created.user.id,
      nome,
      is_admin: isAdmin,
      ativo: true,
      limite_aparelhos: limiteAparelhos,
    });

    if (perfilError) {
      await adminClient.auth.admin.deleteUser(created.user.id);
      return new Response(JSON.stringify({ error: perfilError.message }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    return new Response(
      JSON.stringify({ ok: true, id: created.user.id, email }),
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
