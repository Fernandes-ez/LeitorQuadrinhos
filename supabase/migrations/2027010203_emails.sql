-- E-mails do clube: confirmação do endereço no cadastro, resposta ao cadastro
-- e banimento. Gatilhos põem cada um em email_fila e chamam a função "email",
-- que envia. O de senha nova é do próprio Supabase e não passa por aqui.

alter table public.solicitacoes_cadastro
  add column if not exists email_confirmado_em timestamptz;

-- Código do link de confirmação. Fica fora de solicitacoes_cadastro porque a
-- pessoa lê a própria linha de lá, e o código só pode chegar pelo e-mail.
create table if not exists public.cadastro_confirmacoes (
  usuario_id uuid primary key
    references public.solicitacoes_cadastro(id) on delete cascade,
  codigo uuid not null unique default gen_random_uuid(),
  envios int not null default 1,
  enviado_em timestamptz not null default now()
);

create table if not exists public.email_fila (
  id bigint generated always as identity primary key,
  usuario_id uuid not null references auth.users(id) on delete cascade,
  tipo text not null
    check (tipo in ('confirmacao', 'aceito', 'recusado', 'banimento')),
  tentativas int not null default 0,
  -- Enquanto uma chamada envia, as outras não pegam o mesmo e-mail.
  livre_em timestamptz not null default now(),
  criado_em timestamptz not null default now()
);

alter table public.cadastro_confirmacoes enable row level security;
alter table public.email_fila enable row level security;
revoke all on public.cadastro_confirmacoes, public.email_fila
  from anon, authenticated;
grant all on public.cadastro_confirmacoes, public.email_fila to service_role;

-- Uma falha aqui nunca desfaz o que estava sendo feito.
create or replace function public.email_enfileirar(p_usuario uuid, p_tipo text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  -- O conteúdo é lido na hora do envio: um igual que ainda espera sobra.
  delete from public.email_fila where usuario_id = p_usuario and tipo = p_tipo;
  insert into public.email_fila (usuario_id, tipo) values (p_usuario, p_tipo);
  -- Só sai depois que a transação termina.
  perform net.http_post(
    url := 'https://rawqqjuzkepqlefryhde.supabase.co/functions/v1/email',
    body := '{}'::jsonb
  );
exception when others then
  raise warning 'email_enfileirar: %', sqlerrm;
end;
$$;

-- Entrega à função "email" uma leva da fila, com o que cada e-mail diz. Quem
-- envia apaga a linha; a que falhou volta a ficar livre em dois minutos.
create or replace function public.email_retirar(p_limite int default 10)
returns table (
  id bigint, tipo text, email text, nome text,
  codigo uuid, motivo text, ate timestamptz
)
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
begin
  -- Sai da fila o que envelheceu, falhou demais ou deixou de valer.
  delete from public.email_fila f
  where f.livre_em <= now()
    and (
      f.criado_em < now() - interval '3 days'
      or f.tentativas >= 5
      or not case f.tipo
        when 'banimento' then exists (
          select 1 from public.banimentos b
          where b.usuario_id = f.usuario_id
            and (b.ate is null or b.ate > now())
        )
        else exists (
          select 1 from public.solicitacoes_cadastro s
          where s.id = f.usuario_id
            and case f.tipo
              when 'aceito' then s.status = 'aceita'
              when 'recusado' then s.status = 'recusada'
              else s.status = 'pendente' and s.email_confirmado_em is null
            end
        )
      end
    );

  return query
  with leva as (
    update public.email_fila f
    set tentativas = f.tentativas + 1,
        livre_em = now() + interval '2 minutes'
    where f.id in (
      select q.id from public.email_fila q
      where q.livre_em <= now()
      order by q.id
      limit p_limite
      for update skip locked
    )
    returning f.id, f.tipo, f.usuario_id
  )
  select l.id, l.tipo, u.email::text, coalesce(p.nome, s.nome, ''),
    c.codigo, b.motivo, b.ate
  from leva l
  join auth.users u on u.id = l.usuario_id
  left join public.perfis p on p.id = l.usuario_id
  left join public.solicitacoes_cadastro s on s.id = l.usuario_id
  left join public.cadastro_confirmacoes c on c.usuario_id = l.usuario_id
  left join public.banimentos b on b.usuario_id = l.usuario_id
  order by l.id;
end;
$$;

create or replace function public.email_ao_mudar_cadastro()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.cadastro_confirmacoes (usuario_id) values (new.id);
    perform public.email_enfileirar(new.id, 'confirmacao');
  elsif new.status = 'aceita' then
    perform public.email_enfileirar(new.id, 'aceito');
  elsif new.status = 'recusada' then
    perform public.email_enfileirar(new.id, 'recusado');
  end if;
  return null;
end;
$$;

drop trigger if exists email_cadastro_novo on public.solicitacoes_cadastro;
create trigger email_cadastro_novo
  after insert on public.solicitacoes_cadastro
  for each row execute function public.email_ao_mudar_cadastro();
drop trigger if exists email_cadastro_resposta on public.solicitacoes_cadastro;
create trigger email_cadastro_resposta
  after update of status on public.solicitacoes_cadastro
  for each row when (old.status is distinct from new.status)
  execute function public.email_ao_mudar_cadastro();

create or replace function public.email_ao_banir()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.email_enfileirar(new.usuario_id, 'banimento');
  return null;
end;
$$;

drop trigger if exists email_banimento on public.banimentos;
create trigger email_banimento
  after insert or update on public.banimentos
  for each row execute function public.email_ao_banir();

-- Aberta pelo link do e-mail, sem login. Abrir de novo também dá certo.
create or replace function public.confirmar_email_cadastro(p_codigo uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.solicitacoes_cadastro s
  set email_confirmado_em = coalesce(s.email_confirmado_em, now())
  from public.cadastro_confirmacoes c
  where c.codigo = p_codigo and s.id = c.usuario_id;
  return found;
end;
$$;

-- Manda o link de novo a quem espera a resposta do cadastro.
create or replace function public.reenviar_confirmacao_cadastro()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_conf public.cadastro_confirmacoes;
begin
  if not exists (
    select 1 from public.solicitacoes_cadastro
    where id = v_uid and status = 'pendente' and email_confirmado_em is null
  ) then
    raise exception 'Seu e-mail já está confirmado ou o pedido já foi respondido.';
  end if;

  select * into v_conf from public.cadastro_confirmacoes
  where usuario_id = v_uid for update;
  if not found then
    -- Pedidos feitos antes de existir a confirmação.
    insert into public.cadastro_confirmacoes (usuario_id) values (v_uid);
  elsif v_conf.envios >= 5 then
    raise exception 'Já mandamos o link várias vezes. Procure no spam.';
  elsif v_conf.enviado_em > now() - interval '1 minute' then
    raise exception 'O link saiu há pouco. Espere um minuto.';
  else
    update public.cadastro_confirmacoes
    set envios = envios + 1, enviado_em = now()
    where usuario_id = v_uid;
  end if;
  perform public.email_enfileirar(v_uid, 'confirmacao');
end;
$$;

revoke all on function
  public.email_enfileirar(uuid, text),
  public.email_retirar(int),
  public.email_ao_mudar_cadastro(),
  public.email_ao_banir(),
  public.confirmar_email_cadastro(uuid),
  public.reenviar_confirmacao_cadastro()
  from public, anon, authenticated;
grant execute on function public.email_retirar(int) to service_role;
grant execute on function public.confirmar_email_cadastro(uuid)
  to anon, authenticated;
grant execute on function public.reenviar_confirmacao_cadastro()
  to authenticated;
