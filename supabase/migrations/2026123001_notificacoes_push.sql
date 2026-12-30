-- Notificações push no celular e no navegador. Gatilhos põem cada aviso em
-- push_fila e chamam a função "push", que esvazia a fila e entrega.

create extension if not exists pg_net;

-- Um endereço de entrega por aparelho ou navegador.
create table if not exists public.push_inscricoes (
  endpoint text primary key
    -- A função entrega neste endereço: só valem os serviços de push conhecidos.
    check (
      char_length(endpoint) <= 1000
      and endpoint ~ '^https://(fcm\.googleapis\.com|[a-z0-9.-]+\.push\.services\.mozilla\.com|[a-z0-9.-]+\.push\.apple\.com|[a-z0-9.-]+\.notify\.windows\.com)/'
    ),
  usuario_id uuid not null references auth.users(id) on delete cascade,
  p256dh text not null check (char_length(p256dh) between 80 and 100),
  auth text not null check (char_length(auth) between 16 and 40),
  plataforma text not null check (plataforma in ('android', 'web')),
  criado_em timestamptz not null default now()
);

create index if not exists idx_push_inscricoes_usuario
  on public.push_inscricoes (usuario_id, criado_em);

-- O que a pessoa não quer receber. Sem linha, recebe tudo.
create table if not exists public.push_preferencias (
  usuario_id uuid primary key default auth.uid()
    references public.perfis(id) on delete cascade,
  desligados text[] not null default '{}'
    check (desligados <@ array['edicoes', 'social', 'conversas'])
);

create table if not exists public.push_fila (
  id bigint generated always as identity primary key,
  usuario_id uuid not null references auth.users(id) on delete cascade,
  -- Nulo vale para todos os aparelhos da pessoa.
  plataforma text,
  titulo text not null,
  corpo text not null,
  -- Tela que o toque abre, como "admin" ou "chat:<id>".
  destino text not null,
  -- Um aviso novo com a mesma marca toma o lugar do anterior.
  marca text not null,
  criado_em timestamptz not null default now()
);

-- Chaves que identificam o clube nos serviços de push. A função "push" as cria
-- na primeira chamada.
create table if not exists public.push_chaves (
  id boolean primary key default true check (id),
  chaves jsonb not null
);

-- Até onde as edições novas já foram avisadas.
create table if not exists public.push_edicoes (
  id boolean primary key default true check (id),
  avisado_ate timestamptz not null default now()
);
insert into public.push_edicoes default values on conflict do nothing;

alter table public.push_inscricoes enable row level security;
alter table public.push_preferencias enable row level security;
alter table public.push_fila enable row level security;
alter table public.push_chaves enable row level security;
alter table public.push_edicoes enable row level security;

revoke all on public.push_inscricoes, public.push_preferencias,
  public.push_fila, public.push_chaves, public.push_edicoes
  from anon, authenticated;
grant all on public.push_inscricoes, public.push_preferencias,
  public.push_fila, public.push_chaves, public.push_edicoes
  to service_role;
grant select, insert, update on public.push_preferencias to authenticated;

drop policy if exists "push_preferencias_own" on public.push_preferencias;
create policy "push_preferencias_own" on public.push_preferencias
  for all using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());

-- Põe um aviso na fila de cada pessoa que tem aparelho inscrito e quer este
-- tipo. Os tipos "cadastro" e "teste" chegam também a quem ainda não é membro.
-- Uma falha aqui nunca desfaz o que a pessoa estava fazendo.
create or replace function public.push_enfileirar(
  p_usuarios uuid[],
  p_tipo text,
  p_titulo text,
  p_corpo text,
  p_destino text,
  p_marca text,
  p_plataforma text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.push_fila
    (usuario_id, plataforma, titulo, corpo, destino, marca)
  select u.id, p_plataforma, left(p_titulo, 100), left(p_corpo, 240),
    p_destino, p_marca
  from (select distinct unnest(p_usuarios) as id) u
  where exists (
      select 1 from public.push_inscricoes i
      where i.usuario_id = u.id
        and (p_plataforma is null or i.plataforma = p_plataforma)
    )
    and (
      p_tipo in ('cadastro', 'teste')
      or exists (select 1 from public.perfis p where p.id = u.id and p.ativo)
    )
    and not exists (
      select 1 from public.push_preferencias f
      where f.usuario_id = u.id and p_tipo = any (f.desligados)
    );

  if found then
    -- Só sai depois que a transação termina.
    perform net.http_post(
      url := 'https://rawqqjuzkepqlefryhde.supabase.co/functions/v1/push',
      body := '{}'::jsonb
    );
  end if;
exception when others then
  raise warning 'push_enfileirar: %', sqlerrm;
end;
$$;

-- Entrega à função "push" uma leva da fila, já com os endereços.
create or replace function public.push_retirar(p_limite int default 200)
returns table (
  endpoint text, p256dh text, auth text,
  titulo text, corpo text, destino text, marca text
)
language sql
security definer
set search_path = public
as $$
  with leva as (
    delete from public.push_fila
    where id in (
      select id from public.push_fila
      order by id
      limit p_limite
      for update skip locked
    )
    returning *
  )
  select i.endpoint, i.p256dh, i.auth, l.titulo, l.corpo, l.destino, l.marca
  from leva l
  join public.push_inscricoes i
    on i.usuario_id = l.usuario_id
    and (l.plataforma is null or l.plataforma = i.plataforma)
  -- Um aviso que ficou parado por muito tempo já não interessa.
  where l.criado_em > now() - interval '1 day'
  order by l.id;
$$;

-- Inscreve o aparelho na conta atual. Se ele era de outra conta, muda de dono.
create or replace function public.push_inscrever(
  p_endpoint text,
  p_p256dh text,
  p_auth text,
  p_plataforma text,
  p_confirmar boolean default false
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Entre na conta para ativar as notificações.';
  end if;

  insert into public.push_inscricoes
    (endpoint, usuario_id, p256dh, auth, plataforma)
  values (p_endpoint, v_uid, p_p256dh, p_auth, p_plataforma)
  on conflict (endpoint) do update
  set usuario_id = excluded.usuario_id,
      p256dh = excluded.p256dh,
      auth = excluded.auth,
      plataforma = excluded.plataforma,
      criado_em = now();

  -- Endereços velhos do mesmo aparelho se acumulam: valem os 10 mais novos.
  delete from public.push_inscricoes
  where usuario_id = v_uid
    and endpoint not in (
      select i.endpoint from public.push_inscricoes i
      where i.usuario_id = v_uid
      order by i.criado_em desc
      limit 10
    );

  if p_confirmar then
    perform public.push_enfileirar(
      array[v_uid], 'teste', 'Notificações ativadas',
      'É por aqui que o clube avisa você.', 'inicio', 'teste'
    );
  end if;
end;
$$;

create or replace function public.push_desinscrever(p_endpoint text)
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.push_inscricoes
  where endpoint = p_endpoint and usuario_id = auth.uid();
$$;

-- Avisa as edições que entraram desde a última vez, em um aviso só por pessoa.
-- Quem segue alguma das sagas recebe o aviso delas; os outros, o do acervo.
create or replace function public.avisar_edicoes_novas()
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_desde timestamptz;
  v_ate timestamptz;
  v_total int;
  r record;
begin
  select avisado_ate into v_desde from public.push_edicoes for update;
  select max(criado_em), count(*) into v_ate, v_total
  from public.capitulos where criado_em > v_desde;
  if v_total = 0 then
    return 0;
  end if;
  update public.push_edicoes set avisado_ate = v_ate;

  for r in
    with novas as (
      select s.id, s.titulo, count(*)::int as n, min(c.numero) as numero
      from public.capitulos c
      join public.sagas s on s.id = c.saga_id
      where c.criado_em > v_desde
      group by s.id, s.titulo
    ),
    por_pessoa as (
      select u.usuario_id, n.*,
        exists (
          select 1 from public.sagas_seguidas g
          where g.usuario_id = u.usuario_id and g.saga_id = n.id
        ) as segue
      from (select distinct usuario_id from public.push_inscricoes) u
      cross join novas n
    ),
    escolhidas as (
      select *, bool_or(segue) over (partition by usuario_id) as tem_seguida
      from por_pessoa
    ),
    numeradas as (
      select *, row_number() over (
        partition by usuario_id order by n desc, titulo
      ) as pos
      from escolhidas
      where segue or not tem_seguida
    )
    select usuario_id, bool_and(segue) as segue,
      count(*)::int as sagas, sum(n)::int as edicoes,
      min(id::text) as saga_id, min(titulo) as titulo, min(numero) as numero,
      string_agg(titulo, ', ' order by pos) filter (where pos <= 3) as nomes
    from numeradas
    group by usuario_id
  loop
    perform public.push_enfileirar(
      array[r.usuario_id],
      'edicoes',
      case
        when r.sagas = 1 and r.edicoes = 1 then r.titulo || ' ganhou edição nova'
        when r.sagas = 1 then r.titulo || ' ganhou ' || r.edicoes || ' edições'
        when r.segue then 'Edições novas nas sagas que você segue'
        else r.edicoes || ' edições novas no acervo'
      end,
      case
        when r.sagas = 1 and r.edicoes = 1
          then 'A edição ' || r.numero || ' já está no acervo.'
        when r.sagas = 1 then 'Já estão no acervo.'
        when r.sagas > 3 then r.nomes || ' e mais ' || (r.sagas - 3)
          || case when r.sagas = 4 then ' saga.' else ' sagas.' end
        else r.nomes || '.'
      end,
      case
        when r.sagas = 1 then 'saga:' || r.saga_id
        when r.segue then 'avisos'
        else 'inicio'
      end,
      'edicoes'
    );
  end loop;
  return v_total;
end;
$$;

-- Gatilhos: um por acontecimento.

create or replace function public.push_ao_pedir_cadastro()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    perform public.push_enfileirar(
      array(select id from public.perfis where is_admin and ativo),
      'pedidos', 'Novo pedido de cadastro',
      new.nome || ' quer entrar no clube.', 'admin', 'cadastro:' || new.id
    );
  elsif new.status = 'aceita' then
    perform public.push_enfileirar(
      array[new.id], 'cadastro', 'Cadastro aceito',
      'Você já faz parte do clube. Entre e comece a ler.',
      'inicio', 'cadastro'
    );
  elsif new.status = 'recusada' then
    perform public.push_enfileirar(
      array[new.id], 'cadastro', 'Resposta ao seu cadastro',
      'O administrador do clube não aceitou sua solicitação.',
      'inicio', 'cadastro'
    );
  end if;
  return null;
end;
$$;

drop trigger if exists push_cadastro_novo on public.solicitacoes_cadastro;
create trigger push_cadastro_novo
  after insert on public.solicitacoes_cadastro
  for each row execute function public.push_ao_pedir_cadastro();
drop trigger if exists push_cadastro_resposta on public.solicitacoes_cadastro;
create trigger push_cadastro_resposta
  after update of status on public.solicitacoes_cadastro
  for each row when (old.status is distinct from new.status)
  execute function public.push_ao_pedir_cadastro();

create or replace function public.push_ao_pedir_edicao()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    perform public.push_enfileirar(
      array(
        select id from public.perfis
        where is_admin and ativo and id <> new.usuario_id
      ),
      'pedidos',
      (select nome from public.perfis where id = new.usuario_id)
        || case when new.tipo = 'envio'
          then ' enviou uma edição' else ' pediu uma edição' end,
      new.titulo, 'admin', 'pedido:' || new.id
    );
  elsif new.status <> 'aberto'
    and new.respondido_por is distinct from new.usuario_id then
    perform public.push_enfileirar(
      array[new.usuario_id], 'pedidos',
      case new.status
        when 'aprovado' then 'Seu envio foi aprovado'
        when 'adicionado' then 'Já está no acervo'
        else case when new.tipo = 'envio'
          then 'Resposta ao seu envio' else 'Resposta ao seu pedido' end
      end,
      new.titulo || case new.status
        when 'aprovado' then ' vai entrar no acervo.'
        when 'adicionado' then case when new.tipo = 'envio'
          then ' entrou no acervo, graças ao seu envio.'
          else ' entrou no acervo, como você pediu.' end
        else ' não vai entrar no acervo por enquanto.'
      end,
      'avisos', 'pedido:' || new.id
    );
  end if;
  return null;
end;
$$;

drop trigger if exists push_pedido_novo on public.pedidos_acervo;
create trigger push_pedido_novo
  after insert on public.pedidos_acervo
  for each row execute function public.push_ao_pedir_edicao();
drop trigger if exists push_pedido_resposta on public.pedidos_acervo;
create trigger push_pedido_resposta
  after update of status on public.pedidos_acervo
  for each row when (old.status is distinct from new.status)
  execute function public.push_ao_pedir_edicao();

create or replace function public.push_ao_seguir()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.push_enfileirar(
    array[new.seguido_id], 'social', 'Novo seguidor',
    (select nome from public.perfis where id = new.seguidor_id)
      || ' começou a seguir você.',
    'pessoa:' || new.seguidor_id, 'seguidor:' || new.seguidor_id
  );
  return null;
end;
$$;

drop trigger if exists push_seguidor on public.seguidores;
create trigger push_seguidor
  after insert on public.seguidores
  for each row execute function public.push_ao_seguir();

create or replace function public.push_ao_comentar_post()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_autor uuid;
begin
  select usuario_id into v_autor from public.feed_posts where id = new.post_id;
  if v_autor <> new.usuario_id then
    perform public.push_enfileirar(
      array[v_autor], 'social',
      (select nome from public.perfis where id = new.usuario_id)
        || ' comentou no seu post',
      new.texto, 'post:' || new.post_id, 'comentario:' || new.id
    );
  end if;
  return null;
end;
$$;

drop trigger if exists push_comentario_post on public.feed_comentarios;
create trigger push_comentario_post
  after insert on public.feed_comentarios
  for each row execute function public.push_ao_comentar_post();

create or replace function public.push_ao_responder_comentario()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_autor uuid;
begin
  select usuario_id into v_autor from public.comentarios where id = new.parent_id;
  if v_autor <> new.usuario_id then
    perform public.push_enfileirar(
      array[v_autor], 'social',
      (select nome from public.perfis where id = new.usuario_id)
        || ' respondeu seu comentário',
      case when new.contem_spoiler
        then 'A resposta contém spoiler. Toque para ver.' else new.texto end,
      'avisos', 'comentario:' || new.id
    );
  end if;
  return null;
end;
$$;

drop trigger if exists push_resposta_comentario on public.comentarios;
create trigger push_resposta_comentario
  after insert on public.comentarios
  for each row when (new.parent_id is not null)
  execute function public.push_ao_responder_comentario();

create or replace function public.push_ao_conversar()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_nome text;
  v_grupo record;
  v_texto text;
begin
  select nome into v_nome from public.perfis where id = new.usuario_id;
  select nome, is_dm into v_grupo from public.chat_grupos where id = new.grupo_id;
  v_texto := coalesce(nullif(trim(new.texto), ''), 'Compartilhou uma leitura');
  perform public.push_enfileirar(
    array(
      select usuario_id from public.chat_membros
      where grupo_id = new.grupo_id and usuario_id <> new.usuario_id
    ),
    'conversas',
    case when v_grupo.is_dm then v_nome else v_grupo.nome end,
    case when v_grupo.is_dm then v_texto else v_nome || ': ' || v_texto end,
    'chat:' || new.grupo_id, 'chat:' || new.grupo_id
  );
  return null;
end;
$$;

drop trigger if exists push_mensagem on public.chat_mensagens;
create trigger push_mensagem
  after insert on public.chat_mensagens
  for each row execute function public.push_ao_conversar();

create or replace function public.push_ao_escolher_leitura()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.push_enfileirar(
    array(
      select id from public.perfis
      where ativo and id is distinct from new.criado_por
    ),
    'edicoes', 'Nova leitura da semana',
    (select titulo from public.sagas where id = new.saga_id),
    'saga:' || new.saga_id, 'semana'
  );
  return null;
end;
$$;

drop trigger if exists push_leitura_semana on public.clube_leitura_semana;
create trigger push_leitura_semana
  after insert on public.clube_leitura_semana
  for each row when (new.ativo)
  execute function public.push_ao_escolher_leitura();

create or replace function public.push_ao_lancar_versao()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.push_enfileirar(
    array(select id from public.perfis where ativo),
    'app', 'Nova versão do app',
    'A versão ' || new.versao || ' está pronta para baixar.',
    'inicio', 'versao', 'android'
  );
  return null;
end;
$$;

drop trigger if exists push_versao on public.app_versoes;
create trigger push_versao
  after insert on public.app_versoes
  for each row when (new.plataforma = 'android')
  execute function public.push_ao_lancar_versao();

-- Só o servidor enfileira, retira e avisa edições; o app só cuida da inscrição.
revoke all on function
  public.push_enfileirar(uuid[], text, text, text, text, text, text),
  public.push_retirar(int),
  public.avisar_edicoes_novas(),
  public.push_inscrever(text, text, text, text, boolean),
  public.push_desinscrever(text),
  public.push_ao_pedir_cadastro(),
  public.push_ao_pedir_edicao(),
  public.push_ao_seguir(),
  public.push_ao_comentar_post(),
  public.push_ao_responder_comentario(),
  public.push_ao_conversar(),
  public.push_ao_escolher_leitura(),
  public.push_ao_lancar_versao()
  from public, anon, authenticated;
grant execute on function
  public.push_retirar(int),
  public.avisar_edicoes_novas()
  to service_role;
grant execute on function
  public.push_inscrever(text, text, text, text, boolean),
  public.push_desinscrever(text)
  to authenticated;
