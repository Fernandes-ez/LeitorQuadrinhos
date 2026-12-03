-- Recursos sociais: respostas, curtidas em comentários, marcação de spoiler por membros,
-- seguidores e leitura de perfil público entre membros ativos.

-- 1. Respostas em comentários (parent_id)
alter table public.comentarios
  add column if not exists parent_id uuid references public.comentarios(id) on delete cascade;

-- 2. Curtidas em comentários
create table if not exists public.comentarios_curtidas (
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  comentario_id uuid references public.comentarios(id) on delete cascade not null,
  criado_em timestamp with time zone default now(),
  primary key (usuario_id, comentario_id)
);

alter table public.comentarios_curtidas enable row level security;

drop policy if exists "comentarios_curtidas_select_member" on public.comentarios_curtidas;
create policy "comentarios_curtidas_select_member" on public.comentarios_curtidas
  for select using (public.is_active_member());

drop policy if exists "comentarios_curtidas_own_all" on public.comentarios_curtidas;
create policy "comentarios_curtidas_own_all" on public.comentarios_curtidas
  for all using (auth.uid() = usuario_id and public.is_active_member())
  with check (auth.uid() = usuario_id and public.is_active_member());

-- 3. Seguidores entre membros
create table if not exists public.seguidores (
  seguidor_id uuid references public.perfis(id) on delete cascade not null,
  seguido_id uuid references public.perfis(id) on delete cascade not null,
  criado_em timestamp with time zone default now(),
  primary key (seguidor_id, seguido_id),
  check (seguidor_id <> seguido_id)
);

alter table public.seguidores enable row level security;

drop policy if exists "seguidores_select_member" on public.seguidores;
create policy "seguidores_select_member" on public.seguidores
  for select using (public.is_active_member());

drop policy if exists "seguidores_own_all" on public.seguidores;
create policy "seguidores_own_all" on public.seguidores
  for all using (auth.uid() = seguidor_id and public.is_active_member())
  with check (auth.uid() = seguidor_id and public.is_active_member());

-- 4. Permitir que membros ativos vejam nome/perfil e recém-lidos de outros membros
drop policy if exists "perfis_select_own_or_admin" on public.perfis;
drop policy if exists "perfis_select_member" on public.perfis;
create policy "perfis_select_member" on public.perfis
  for select using (public.is_active_member());

drop policy if exists "historico_select_member" on public.historico_leitura;
create policy "historico_select_member" on public.historico_leitura
  for select using (public.is_active_member());

-- 5. RPC para qualquer membro ativo marcar um comentário como spoiler
create or replace function public.marcar_comentario_spoiler(
  p_comentario_id uuid,
  p_spoiler boolean default true
)
returns void
language plpgsql
security definer
as $$
begin
  if not public.is_active_member() then
    raise exception 'Acesso restrito a membros ativos.';
  end if;

  if p_spoiler then
    update public.comentarios
    set contem_spoiler = true
    where id = p_comentario_id;
  else
    -- Só o autor ou admin pode desmarcar spoiler
    update public.comentarios
    set contem_spoiler = false
    where id = p_comentario_id
      and (usuario_id = auth.uid() or public.is_admin());
  end if;
end;
$$;
