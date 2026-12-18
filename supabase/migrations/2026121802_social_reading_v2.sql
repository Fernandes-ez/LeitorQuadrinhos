-- Social & Leitura v2: Top 4 Favoritos, Mini-Resenhas + Clima, Buddy Read e Marcadores com Notas

-- 1. Top 4 Favoritos fixados no Perfil
alter table public.perfis
  add column if not exists top_sagas uuid[] default '{}';

-- 2. Mini-Resenha e Tags de Clima nas Avaliações
alter table public.avaliacoes
  add column if not exists resenha text default '',
  add column if not exists climas text[] default '{}';

-- 3. Buddy Read (Leitura Conjunta vinculada a Grupo ou DM)
alter table public.chat_grupos
  add column if not exists buddy_saga_id uuid references public.sagas(id) on delete set null;

create or replace function public.buddy_read_progresso(p_grupo_id uuid)
returns table (
  usuario_id uuid,
  nome text,
  ultimo_capitulo_numero numeric,
  capitulos_concluidos bigint,
  total_capitulos bigint
)
language sql
security definer
set search_path = public
as $$
  with grp as (
    select buddy_saga_id
    from public.chat_grupos
    where id = p_grupo_id
  ),
  total as (
    select count(*)::bigint as qtd
    from public.capitulos c, grp g
    where c.saga_id = g.buddy_saga_id
  )
  select
    p.id as usuario_id,
    p.nome,
    coalesce(max(c.numero), 0) as ultimo_capitulo_numero,
    count(h.capitulo_id) filter (where h.concluido = true)::bigint as capitulos_concluidos,
    (select qtd from total) as total_capitulos
  from public.chat_membros m
  join public.perfis p on p.id = m.usuario_id
  cross join grp g
  left join public.capitulos c on c.saga_id = g.buddy_saga_id
  left join public.historico_leitura h on h.usuario_id = p.id and h.capitulo_id = c.id
  where m.grupo_id = p_grupo_id
    and public.is_chat_member(p_grupo_id)
    and g.buddy_saga_id is not null
  group by p.id, p.nome
  order by capitulos_concluidos desc, p.nome asc;
$$;

-- 4. Marcadores pessoais com notas
create table if not exists public.marcadores_leitura (
  id uuid default gen_random_uuid() primary key,
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  capitulo_id uuid references public.capitulos(id) on delete cascade not null,
  pagina int not null,
  nota text default '',
  criado_em timestamp with time zone default now(),
  unique (usuario_id, capitulo_id, pagina)
);

alter table public.marcadores_leitura enable row level security;

drop policy if exists "marcadores_own_all" on public.marcadores_leitura;
create policy "marcadores_own_all" on public.marcadores_leitura
  for all using (usuario_id = auth.uid()) with check (usuario_id = auth.uid());
