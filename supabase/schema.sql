-- Schema do Leitor de Quadrinhos (Clube Privado)
-- 1. PERFIS E CONTROLE DE ACESSO
create table public.perfis (
  id uuid references auth.users on delete cascade primary key,
  nome text not null,
  is_admin boolean default false,
  ativo boolean default true,
  limite_aparelhos int default 1,
  aparelhos jsonb default '[]'::jsonb,
  criado_em timestamp with time zone default now()
);

-- 2. EDITORAS (Nivel 1)
create table public.editoras (
  id uuid default gen_random_uuid() primary key,
  drive_folder_id text unique not null,
  nome text not null,
  logo_drive_id text,
  cor_destaque text default '#E62429',
  tipo text not null default 'hq' check (tipo in ('hq', 'manga')),
  ordem_exibicao int default 1,
  criado_em timestamp with time zone default now()
);

-- 3. PERSONAGENS / FRANQUIAS (Nivel 2)
create table public.personagens (
  id uuid default gen_random_uuid() primary key,
  editora_id uuid references public.editoras(id) on delete cascade not null,
  drive_folder_id text unique not null,
  nome text not null,
  icone_drive_id text,
  criado_em timestamp with time zone default now()
);

-- 4. SAGAS / ARCOS (Nivel 3)
create table public.sagas (
  id uuid default gen_random_uuid() primary key,
  personagem_id uuid references public.personagens(id) on delete cascade not null,
  drive_folder_id text unique not null,
  titulo text not null,
  sinopse text default '',
  autor text default '',
  ordem_leitura int default 1,
  capa_drive_id text,
  tags text[] default '{}',
  criado_em timestamp with time zone default now()
);

-- 5. CAPITULOS (.CBZ)
create table public.capitulos (
  id uuid default gen_random_uuid() primary key,
  saga_id uuid references public.sagas(id) on delete cascade not null,
  drive_file_id text unique not null,
  numero int not null,
  titulo text not null,
  tamanho_bytes bigint,
  criado_em timestamp with time zone default now()
);

-- 6. HISTORICO DE LEITURA
create table public.historico_leitura (
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  capitulo_id uuid references public.capitulos(id) on delete cascade not null,
  pagina_atual int default 1,
  concluido boolean default false,
  atualizado_em timestamp with time zone default now(),
  primary key (usuario_id, capitulo_id)
);

-- 7. AVALIACOES E REACOES (-1: Nao curti, 1: Curti, 2: Amei)
create table public.avaliacoes (
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  saga_id uuid references public.sagas(id) on delete cascade not null,
  nota int not null check (nota in (-1, 1, 2)),
  favorito boolean default false,
  atualizado_em timestamp with time zone default now(),
  primary key (usuario_id, saga_id)
);

-- 8. COMENTARIOS E SPOILERS POR CAPITULO
create table public.comentarios (
  id uuid default gen_random_uuid() primary key,
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  capitulo_id uuid references public.capitulos(id) on delete cascade not null,
  texto text not null,
  contem_spoiler boolean default false,
  criado_em timestamp with time zone default now()
);

-- 9. LISTAS TEMATICAS
create table public.listas_tematicas (
  id uuid default gen_random_uuid() primary key,
  titulo text not null,
  descricao text default '',
  capa_drive_id text,
  ordem int default 1,
  criado_em timestamp with time zone default now()
);

create table public.listas_sagas (
  lista_id uuid references public.listas_tematicas(id) on delete cascade not null,
  saga_id uuid references public.sagas(id) on delete cascade not null,
  primary key (lista_id, saga_id)
);

-- 10. MODO FOCO / GUIDED VIEW
create table public.paineis_leitura (
  id uuid default gen_random_uuid() primary key,
  capitulo_id uuid references public.capitulos(id) on delete cascade not null,
  pagina_index int not null,
  ordem_painel int not null,
  pos_x numeric not null,
  pos_y numeric not null,
  largura numeric not null,
  altura numeric not null
);

-- TODO (Fase 1): habilitar RLS e criar policies em todas as tabelas.
