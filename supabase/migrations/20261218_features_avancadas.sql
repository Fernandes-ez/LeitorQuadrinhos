-- Features avançadas: página compartilhada no chat, ordens de leitura (crossovers) e leitura da semana

-- 1. Página compartilhada no chat
alter table public.chat_mensagens
  add column if not exists pagina int;

-- 2. Ordens de Leitura / Crossovers (por capítulo)
alter table public.listas_tematicas
  add column if not exists is_ordem_leitura boolean default false;

create table if not exists public.listas_capitulos (
  lista_id uuid references public.listas_tematicas(id) on delete cascade not null,
  capitulo_id uuid references public.capitulos(id) on delete cascade not null,
  ordem int not null default 1,
  nota text default '',
  primary key (lista_id, capitulo_id)
);

alter table public.listas_capitulos enable row level security;

drop policy if exists "listas_capitulos_select_member" on public.listas_capitulos;
create policy "listas_capitulos_select_member" on public.listas_capitulos
  for select using (public.is_active_member());

drop policy if exists "listas_capitulos_admin_all" on public.listas_capitulos;
create policy "listas_capitulos_admin_all" on public.listas_capitulos
  for all using (public.is_admin()) with check (public.is_admin());

-- 3. Leitura da Semana (Clube)
create table if not exists public.clube_leitura_semana (
  id uuid default gen_random_uuid() primary key,
  saga_id uuid references public.sagas(id) on delete cascade not null,
  titulo_destaque text default 'Leitura da Semana',
  descricao text default '',
  ativo boolean default true,
  criado_por uuid references public.perfis(id) on delete set null,
  criado_em timestamp with time zone default now()
);

alter table public.clube_leitura_semana enable row level security;

drop policy if exists "clube_leitura_select_member" on public.clube_leitura_semana;
create policy "clube_leitura_select_member" on public.clube_leitura_semana
  for select using (public.is_active_member());

drop policy if exists "clube_leitura_admin_all" on public.clube_leitura_semana;
create policy "clube_leitura_admin_all" on public.clube_leitura_semana
  for all using (public.is_admin()) with check (public.is_admin());

-- RPC: progresso comparativo dos membros na Leitura da Semana
create or replace function public.progresso_leitura_semana(p_saga_id uuid)
returns table (
  usuario_id uuid,
  nome text,
  capitulos_concluidos bigint,
  total_capitulos bigint
)
language sql
security definer
set search_path = public
as $$
  with total as (
    select count(*)::bigint as qtd
    from public.capitulos
    where saga_id = p_saga_id
  )
  select
    p.id as usuario_id,
    p.nome,
    count(h.capitulo_id) filter (where h.concluido = true)::bigint as capitulos_concluidos,
    (select qtd from total) as total_capitulos
  from public.perfis p
  join public.historico_leitura h on h.usuario_id = p.id
  join public.capitulos c on c.id = h.capitulo_id and c.saga_id = p_saga_id
  where p.ativo = true
    and public.is_active_member()
  group by p.id, p.nome
  having count(h.capitulo_id) > 0
  order by capitulos_concluidos desc, p.nome asc
  limit 12;
$$;
