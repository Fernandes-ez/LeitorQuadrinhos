-- Feed: respostas e curtidas nos comentários e marcações com @ em posts e
-- comentários. O texto guarda "@Nome" por extenso, e "marcas" diz a que cada
-- nome leva; versões antigas do app mostram só o texto.

-- Cada marca: {"tipo", "id", "nome"} e, nas pastas dentro de uma saga, "pasta"
-- (o id é o da saga).
create or replace function public.marcas_validas(p_marcas jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  m jsonb;
begin
  if p_marcas is null or jsonb_typeof(p_marcas) <> 'array'
    or jsonb_array_length(p_marcas) > 20
    or octet_length(p_marcas::text) > 8000 then
    return false;
  end if;
  for m in select * from jsonb_array_elements(p_marcas) loop
    if jsonb_typeof(m) <> 'object'
      or coalesce(m->>'tipo', '')
        not in ('pessoa', 'editora', 'personagem', 'saga', 'pasta')
      or coalesce(m->>'id', '') !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      or coalesce(m->>'nome', '') = '' then
      return false;
    end if;
  end loop;
  return true;
end;
$$;

alter table public.feed_posts
  add column if not exists marcas jsonb not null default '[]',
  drop constraint if exists chk_feed_posts_marcas,
  add constraint chk_feed_posts_marcas check (public.marcas_validas(marcas));

alter table public.feed_comentarios
  add column if not exists marcas jsonb not null default '[]',
  drop constraint if exists chk_feed_comentarios_marcas,
  add constraint chk_feed_comentarios_marcas
    check (public.marcas_validas(marcas)),
  -- O comentário que abre a conversa. Apagar ele apaga as respostas.
  add column if not exists parent_id uuid
    references public.feed_comentarios(id) on delete cascade,
  -- O comentário a que se respondeu, que pode ser outra resposta.
  add column if not exists resposta_a uuid
    references public.feed_comentarios(id) on delete set null;

create index if not exists idx_feed_comentarios_post
  on public.feed_comentarios (post_id, criado_em);
create index if not exists idx_feed_comentarios_parent
  on public.feed_comentarios (parent_id);
create index if not exists idx_feed_comentarios_resposta
  on public.feed_comentarios (resposta_a);

-- O app só diz a que comentário responde; a conversa sai daqui.
create or replace function public.feed_situar_resposta()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.parent_id := null;
  if new.resposta_a is not null then
    select coalesce(c.parent_id, c.id) into new.parent_id
    from public.feed_comentarios c
    where c.id = new.resposta_a and c.post_id = new.post_id;
    if new.parent_id is null then
      raise exception 'O comentário não existe mais.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists feed_situar_resposta on public.feed_comentarios;
create trigger feed_situar_resposta
  before insert on public.feed_comentarios
  for each row execute function public.feed_situar_resposta();

-- A chave é própria, e não o par de ids: com o par, a API veria esta tabela
-- como um segundo caminho de feed_comentarios a perfis, e as versões do app já
-- instaladas, que pedem "perfis(nome)", deixariam de carregar os comentários.
create table if not exists public.feed_comentarios_curtidas (
  id uuid default gen_random_uuid() primary key,
  usuario_id uuid not null references public.perfis(id) on delete cascade,
  comentario_id uuid not null
    references public.feed_comentarios(id) on delete cascade,
  criado_em timestamptz not null default now(),
  unique (comentario_id, usuario_id)
);

alter table public.feed_comentarios_curtidas enable row level security;

drop policy if exists "feed_comentarios_curtidas_select_member"
  on public.feed_comentarios_curtidas;
create policy "feed_comentarios_curtidas_select_member"
  on public.feed_comentarios_curtidas
  for select using (public.is_active_member());

drop policy if exists "feed_comentarios_curtidas_own"
  on public.feed_comentarios_curtidas;
create policy "feed_comentarios_curtidas_own"
  on public.feed_comentarios_curtidas
  for all using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());

grant select, insert, delete on public.feed_comentarios_curtidas
  to authenticated;

-- As pastas dentro das sagas só existem no título das edições, como em
-- "Anuais • Edição 1". Vai em um valor só, para não esbarrar no limite de
-- linhas da API.
create or replace function public.pastas_das_sagas()
returns jsonb
language sql
stable
set search_path = public
as $$
  select coalesce(
    jsonb_agg(jsonb_build_object('saga_id', saga_id, 'pasta', pasta)),
    '[]'::jsonb
  )
  from (
    select distinct saga_id, substring(titulo from '^(.+) • ') as pasta
    from public.capitulos
    where titulo like '%_ • %'
  ) p
  where pasta is not null;
$$;

-- Pessoas marcadas cujo nome está mesmo no texto.
create or replace function public.pessoas_marcadas(p_marcas jsonb, p_texto text)
returns uuid[]
language sql
immutable
set search_path = public
as $$
  select coalesce(array_agg(distinct (m->>'id')::uuid), '{}')
  from jsonb_array_elements(p_marcas) m
  where m->>'tipo' = 'pessoa' and strpos(p_texto, '@' || (m->>'nome')) > 0;
$$;

-- Cada pessoa recebe um aviso só por comentário: o de resposta, o de menção ou
-- o de comentário no post dela, nesta ordem.
create or replace function public.push_ao_comentar_post()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_post record;
  v_respondido uuid;
  v_nome text;
  v_corpo text;
  v_avisados uuid[] := array[new.usuario_id];
  v_marcados uuid[];
begin
  select usuario_id, contem_spoiler into v_post
  from public.feed_posts where id = new.post_id;
  select nome into v_nome from public.perfis where id = new.usuario_id;
  v_corpo := case when v_post.contem_spoiler
    then 'O post tem spoiler. Toque para ver.' else new.texto end;

  select usuario_id into v_respondido
  from public.feed_comentarios where id = new.resposta_a;
  if v_respondido <> all (v_avisados) then
    perform public.push_enfileirar(
      array[v_respondido], 'social', v_nome || ' respondeu seu comentário',
      v_corpo, 'post:' || new.post_id, 'comentario:' || new.id
    );
    v_avisados := v_avisados || v_respondido;
  end if;

  v_marcados := array(
    select unnest(public.pessoas_marcadas(new.marcas, new.texto))
    except select unnest(v_avisados)
  );
  if cardinality(v_marcados) > 0 then
    perform public.push_enfileirar(
      v_marcados, 'social', v_nome || ' mencionou você em um comentário',
      v_corpo, 'post:' || new.post_id, 'comentario:' || new.id
    );
    v_avisados := v_avisados || v_marcados;
  end if;

  if v_post.usuario_id <> all (v_avisados) then
    perform public.push_enfileirar(
      array[v_post.usuario_id], 'social', v_nome || ' comentou no seu post',
      new.texto, 'post:' || new.post_id, 'comentario:' || new.id
    );
  end if;
  return null;
end;
$$;

create or replace function public.push_ao_mencionar_em_post()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.push_enfileirar(
    array_remove(
      public.pessoas_marcadas(new.marcas, new.texto), new.usuario_id
    ),
    'social',
    (select nome from public.perfis where id = new.usuario_id)
      || ' mencionou você em um post',
    case when new.contem_spoiler
      then 'O post tem spoiler. Toque para ver.' else new.texto end,
    'post:' || new.id, 'mencao:' || new.id
  );
  return null;
end;
$$;

drop trigger if exists push_mencao_post on public.feed_posts;
create trigger push_mencao_post
  after insert on public.feed_posts
  for each row when (new.marcas <> '[]'::jsonb)
  execute function public.push_ao_mencionar_em_post();

revoke all on function
  public.feed_situar_resposta(),
  public.pessoas_marcadas(jsonb, text),
  public.push_ao_comentar_post(),
  public.push_ao_mencionar_em_post(),
  public.pastas_das_sagas()
  from public, anon, authenticated;
grant execute on function public.pastas_das_sagas() to authenticated;
