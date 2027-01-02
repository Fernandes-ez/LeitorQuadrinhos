import {
  corsHeaders,
  requireAuthenticatedPerfil,
} from '../_shared/google_drive.ts';

const SITE = 'https://alexandriaaa.netlify.app';

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

/// Manda ao e-mail cadastrado o link com que um membro escolhe uma senha nova
/// ou, com `acao: 'link'`, devolve o link para o administrador copiar. A senha
/// atual continua valendo até a troca.
///
/// O texto do e-mail fica no Supabase, em Auth > Templates > Reset password, e
/// leva ao mesmo endereço montado aqui.
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return json({ error: 'Método não permitido.' }, 405);
  }

  try {
    const auth = await requireAuthenticatedPerfil(req);
    if ('error' in auth) return json({ error: auth.error }, auth.status);
    if (!auth.perfil.is_admin) {
      return json(
        { error: 'Apenas administradores podem resetar senhas.' },
        403,
      );
    }

    const body = await req.json().catch(() => null) ?? {};
    const id = typeof body.id === 'string' ? body.id : '';
    if (!/^[0-9a-f-]{36}$/i.test(id)) {
      return json({ error: 'Membro inválido.' }, 400);
    }

    const { adminClient } = auth;
    const { data: conta, error: contaError } =
      await adminClient.auth.admin.getUserById(id);
    const email = conta?.user?.email;
    if (contaError || !email) {
      return json({ error: 'Esta conta não tem e-mail cadastrado.' }, 404);
    }

    if (body.acao !== 'link') {
      const { error } = await adminClient.auth.resetPasswordForEmail(email);
      if (!error) return json({ email });
      console.error('admin-reset-password: envio', error);
      return error.status === 429
        ? json({ error: 'Um link já saiu há pouco. Espere um minuto.' }, 429)
        : json(
          { error: 'O e-mail não saiu. Copie o link e mande por outro meio.' },
          502,
        );
    }

    // Com o link, outro administrador entraria na conta do dono.
    if (!auth.perfil.dono) {
      const { data: alvo, error: alvoError } = await adminClient
        .from('perfis')
        .select('dono')
        .eq('id', id)
        .maybeSingle();
      if (alvoError) throw alvoError;
      if (alvo?.dono) {
        return json({ error: 'O link do dono só vai por e-mail.' }, 403);
      }
    }

    const { data, error } = await adminClient.auth.admin.generateLink({
      type: 'recovery',
      email,
    });
    if (error || !data.properties) {
      throw error ?? new Error('Link não criado.');
    }

    // O código só é gasto quando a pessoa salva a senha nova, e não quando o
    // leitor de e-mail abre o endereço para conferir.
    const link = `${SITE}/?senha=${
      encodeURIComponent(data.properties.hashed_token)
    }`;
    return json({ email, link });
  } catch (err) {
    console.error('admin-reset-password', err);
    return json({ error: 'Não deu para criar o link. Tente de novo.' }, 500);
  }
});
