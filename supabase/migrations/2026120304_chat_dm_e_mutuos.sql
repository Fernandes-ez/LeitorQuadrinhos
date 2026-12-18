-- Suporte a conversas privadas 1-para-1 (DM) e adição de seguidores mútuos em grupos

alter table public.chat_grupos
  add column if not exists is_dm boolean not null default false;

-- Verifica se dois usuários se seguem mutuamente
create or replace function public.are_mutual_followers(
  p_user_a uuid,
  p_user_b uuid
)
returns boolean
language sql
security definer
stable
as $$
  select exists (
    select 1 from public.seguidores s1
    where s1.seguidor_id = p_user_a and s1.seguido_id = p_user_b
  ) and exists (
    select 1 from public.seguidores s2
    where s2.seguidor_id = p_user_b and s2.seguido_id = p_user_a
  );
$$;

-- Atualiza policy de inserção em chat_membros:
-- membros do grupo também podem adicionar amigos que se seguem mutuamente (exceto em DMs).
drop policy if exists "chat_membros_insert" on public.chat_membros;
create policy "chat_membros_insert" on public.chat_membros
  for insert with check (
    public.is_active_member()
    and exists (
      select 1 from public.chat_grupos g
      where g.id = grupo_id and not g.is_dm
    )
    and (
      (
        usuario_id = auth.uid()
        and exists (
          select 1 from public.chat_grupos g
          where g.id = grupo_id and not g.privado
        )
      )
      or public.is_chat_group_admin(grupo_id)
      or public.is_admin()
      or (
        public.is_chat_member(grupo_id)
        and public.are_mutual_followers(auth.uid(), usuario_id)
      )
    )
  );

-- Cria ou retorna uma conversa privada 1-para-1 (DM) entre o usuário atual e outro membro
create or replace function public.obter_ou_criar_dm(p_outro_usuario_id uuid)
returns uuid
language plpgsql
security definer
as $$
declare
  v_uid uuid := auth.uid();
  v_grupo_id uuid;
begin
  if v_uid is null or not public.is_active_member() then
    raise exception 'Acesso restrito a membros ativos.';
  end if;

  if p_outro_usuario_id is null or p_outro_usuario_id = v_uid then
    raise exception 'Destinatário inválido.';
  end if;

  select g.id into v_grupo_id
  from public.chat_grupos g
  join public.chat_membros m1 on m1.grupo_id = g.id and m1.usuario_id = v_uid
  join public.chat_membros m2 on m2.grupo_id = g.id and m2.usuario_id = p_outro_usuario_id
  where g.is_dm = true
  limit 1;

  if v_grupo_id is not null then
    return v_grupo_id;
  end if;

  insert into public.chat_grupos (nome, privado, is_dm, criado_por)
  values ('Conversa privada', true, true, v_uid)
  returning id into v_grupo_id;

  insert into public.chat_membros (grupo_id, usuario_id, papel)
  values
    (v_grupo_id, v_uid, 'admin'),
    (v_grupo_id, p_outro_usuario_id, 'admin')
  on conflict (grupo_id, usuario_id) do nothing;

  return v_grupo_id;
end;
$$;
