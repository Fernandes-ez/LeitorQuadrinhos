-- Social & Feed v3: Feed do Clube, Enquetes, Listas de Membros, Meta Anual, Seguir Sagas, Curtidas em Resenhas, Afinidade e Ranking Mensal

-- 1. Meta anual de leitura no perfil
alter table public.perfis
  add column if not exists meta_anual_capitulos int default 0;

-- 2. Listas curadas por membros
alter table public.listas_tematicas
  add column if not exists criado_por uuid references public.perfis(id) on delete set null;

drop policy if exists "listas_tematicas_member_insert" on public.listas_tematicas;
create policy "listas_tematicas_member_insert" on public.listas_tematicas
  for insert with check (public.is_active_member() and criado_por = auth.uid());

drop policy if exists "listas_tematicas_member_own" on public.listas_tematicas;
create policy "listas_tematicas_member_own" on public.listas_tematicas
  for all using (criado_por = auth.uid() or public.is_admin())
  with check (criado_por = auth.uid() or public.is_admin());

drop policy if exists "listas_sagas_member_own" on public.listas_sagas;
create policy "listas_sagas_member_own" on public.listas_sagas
  for all using (
    exists (
      select 1 from public.listas_tematicas l
      where l.id = lista_id and (l.criado_por = auth.uid() or public.is_admin())
    )
  )
  with check (
    exists (
      select 1 from public.listas_tematicas l
      where l.id = lista_id and (l.criado_por = auth.uid() or public.is_admin())
    )
  );

-- 3. Feed Social e Momentos
create table if not exists public.feed_posts (
  id uuid default gen_random_uuid() primary key,
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  tipo text not null default 'post',
  texto text not null default '',
  saga_id uuid references public.sagas(id) on delete set null,
  capitulo_id uuid references public.capitulos(id) on delete set null,
  pagina int,
  contem_spoiler boolean default false,
  criado_em timestamp with time zone default now()
);

create index if not exists idx_feed_posts_criado on public.feed_posts (criado_em desc);

alter table public.feed_posts enable row level security;

drop policy if exists "feed_posts_select_member" on public.feed_posts;
create policy "feed_posts_select_member" on public.feed_posts
  for select using (public.is_active_member());

drop policy if exists "feed_posts_insert_own" on public.feed_posts;
create policy "feed_posts_insert_own" on public.feed_posts
  for insert with check (public.is_active_member() and usuario_id = auth.uid());

drop policy if exists "feed_posts_delete_own" on public.feed_posts;
create policy "feed_posts_delete_own" on public.feed_posts
  for delete using (usuario_id = auth.uid() or public.is_admin());

create table if not exists public.feed_curtidas (
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  post_id uuid references public.feed_posts(id) on delete cascade not null,
  criado_em timestamp with time zone default now(),
  primary key (usuario_id, post_id)
);

alter table public.feed_curtidas enable row level security;

drop policy if exists "feed_curtidas_select_member" on public.feed_curtidas;
create policy "feed_curtidas_select_member" on public.feed_curtidas
  for select using (public.is_active_member());

drop policy if exists "feed_curtidas_own" on public.feed_curtidas;
create policy "feed_curtidas_own" on public.feed_curtidas
  for all using (usuario_id = auth.uid()) with check (usuario_id = auth.uid());

create table if not exists public.feed_comentarios (
  id uuid default gen_random_uuid() primary key,
  post_id uuid references public.feed_posts(id) on delete cascade not null,
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  texto text not null,
  criado_em timestamp with time zone default now()
);

alter table public.feed_comentarios enable row level security;

drop policy if exists "feed_comentarios_select_member" on public.feed_comentarios;
create policy "feed_comentarios_select_member" on public.feed_comentarios
  for select using (public.is_active_member());

drop policy if exists "feed_comentarios_insert_own" on public.feed_comentarios;
create policy "feed_comentarios_insert_own" on public.feed_comentarios
  for insert with check (public.is_active_member() and usuario_id = auth.uid());

drop policy if exists "feed_comentarios_delete_own" on public.feed_comentarios;
create policy "feed_comentarios_delete_own" on public.feed_comentarios
  for delete using (usuario_id = auth.uid() or public.is_admin());

-- 4. Enquete da Próxima Leitura da Semana
create table if not exists public.enquetes_semana (
  id uuid default gen_random_uuid() primary key,
  titulo text not null default 'Qual será a próxima Leitura da Semana?',
  ativa boolean default true,
  criado_por uuid references public.perfis(id) on delete set null,
  criado_em timestamp with time zone default now()
);

alter table public.enquetes_semana enable row level security;

drop policy if exists "enquetes_select_member" on public.enquetes_semana;
create policy "enquetes_select_member" on public.enquetes_semana
  for select using (public.is_active_member());

drop policy if exists "enquetes_admin_all" on public.enquetes_semana;
create policy "enquetes_admin_all" on public.enquetes_semana
  for all using (public.is_admin()) with check (public.is_admin());

create table if not exists public.enquetes_opcoes (
  id uuid default gen_random_uuid() primary key,
  enquete_id uuid references public.enquetes_semana(id) on delete cascade not null,
  saga_id uuid references public.sagas(id) on delete cascade not null
);

alter table public.enquetes_opcoes enable row level security;

drop policy if exists "enquetes_opcoes_select_member" on public.enquetes_opcoes;
create policy "enquetes_opcoes_select_member" on public.enquetes_opcoes
  for select using (public.is_active_member());

drop policy if exists "enquetes_opcoes_admin_all" on public.enquetes_opcoes;
create policy "enquetes_opcoes_admin_all" on public.enquetes_opcoes
  for all using (public.is_admin()) with check (public.is_admin());

create table if not exists public.enquetes_votos (
  enquete_id uuid references public.enquetes_semana(id) on delete cascade not null,
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  opcao_id uuid references public.enquetes_opcoes(id) on delete cascade not null,
  criado_em timestamp with time zone default now(),
  primary key (enquete_id, usuario_id)
);

alter table public.enquetes_votos enable row level security;

drop policy if exists "enquetes_votos_select_member" on public.enquetes_votos;
create policy "enquetes_votos_select_member" on public.enquetes_votos
  for select using (public.is_active_member());

drop policy if exists "enquetes_votos_own" on public.enquetes_votos;
create policy "enquetes_votos_own" on public.enquetes_votos
  for all using (usuario_id = auth.uid()) with check (usuario_id = auth.uid());

-- 5. Seguir Sagas (alerta de novos capítulos)
create table if not exists public.sagas_seguidas (
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  saga_id uuid references public.sagas(id) on delete cascade not null,
  criado_em timestamp with time zone default now(),
  primary key (usuario_id, saga_id)
);

alter table public.sagas_seguidas enable row level security;

drop policy if exists "sagas_seguidas_own" on public.sagas_seguidas;
create policy "sagas_seguidas_own" on public.sagas_seguidas
  for all using (usuario_id = auth.uid()) with check (usuario_id = auth.uid());

-- 6. Curtidas em Mini-Resenhas
create table if not exists public.avaliacoes_curtidas (
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  avaliacao_usuario_id uuid not null,
  saga_id uuid references public.sagas(id) on delete cascade not null,
  criado_em timestamp with time zone default now(),
  primary key (usuario_id, avaliacao_usuario_id, saga_id)
);

alter table public.avaliacoes_curtidas enable row level security;

drop policy if exists "avaliacoes_curtidas_select_member" on public.avaliacoes_curtidas;
create policy "avaliacoes_curtidas_select_member" on public.avaliacoes_curtidas
  for select using (public.is_active_member());

drop policy if exists "avaliacoes_curtidas_own" on public.avaliacoes_curtidas;
create policy "avaliacoes_curtidas_own" on public.avaliacoes_curtidas
  for all using (usuario_id = auth.uid()) with check (usuario_id = auth.uid());

-- 7. RPC: Afinidade de gosto entre o usuário logado e outro membro
create or replace function public.afinidade_usuario(p_target_id uuid)
returns table (
  afinidade_pct int,
  em_comum bigint,
  sagas_em_comum text[]
)
language sql
security definer
set search_path = public
as $$
  with pares as (
    select
      a.saga_id,
      s.titulo,
      a.nota as minha_nota,
      b.nota as nota_alvo
    from public.avaliacoes a
    join public.avaliacoes b
      on b.saga_id = a.saga_id and b.usuario_id = p_target_id
    join public.sagas s on s.id = a.saga_id
    where a.usuario_id = auth.uid()
      and public.is_active_member()
  )
  select
    case
      when count(*) = 0 then 0
      else round(
        (count(*) filter (where (minha_nota > 0 and nota_alvo > 0) or (minha_nota < 0 and nota_alvo < 0))::numeric / count(*)::numeric) * 100
      )::int
    end as afinidade_pct,
    count(*)::bigint as em_comum,
    coalesce(
      array_agg(titulo) filter (where minha_nota >= 1 and nota_alvo >= 1),
      '{}'::text[]
    ) as sagas_em_comum
  from pares;
$$;

-- 8. RPC: Ranking mensal do clube
create or replace function public.ranking_mensal_clube()
returns table (
  usuario_id uuid,
  nome text,
  capitulos_mes bigint,
  resenhas_mes bigint
)
language sql
security definer
set search_path = public
as $$
  with inicio_mes as (
    select date_trunc('month', now()) as dt
  )
  select
    p.id as usuario_id,
    p.nome,
    count(distinct h.capitulo_id) filter (
      where h.concluido = true and h.atualizado_em >= (select dt from inicio_mes)
    )::bigint as capitulos_mes,
    count(distinct a.saga_id) filter (
      where coalesce(trim(a.resenha), '') <> '' and a.atualizado_em >= (select dt from inicio_mes)
    )::bigint as resenhas_mes
  from public.perfis p
  left join public.historico_leitura h on h.usuario_id = p.id
  left join public.avaliacoes a on a.usuario_id = p.id
  where p.ativo = true
    and public.is_active_member()
  group by p.id, p.nome
  having count(distinct h.capitulo_id) filter (
    where h.concluido = true and h.atualizado_em >= (select dt from inicio_mes)
  ) > 0
     or count(distinct a.saga_id) filter (
    where coalesce(trim(a.resenha), '') <> '' and a.atualizado_em >= (select dt from inicio_mes)
  ) > 0
  order by capitulos_mes desc, resenhas_mes desc, p.nome asc
  limit 15;
$$;
