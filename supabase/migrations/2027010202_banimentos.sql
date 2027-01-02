-- Banimento de membros, por um prazo ou para sempre. O temporário acaba
-- sozinho; o permanente também desativa o perfil (perfis.ativo).

create table if not exists public.banimentos (
  usuario_id uuid primary key references public.perfis(id) on delete cascade,
  -- Nulo vale para sempre.
  ate timestamptz,
  motivo text not null default '' check (char_length(motivo) <= 200),
  -- Sem chave estrangeira: uma segunda ligação com perfis deixaria ambígua a
  -- consulta do app, que junta as duas tabelas.
  criado_por uuid,
  criado_em timestamptz not null default now()
);

alter table public.banimentos enable row level security;

-- A pessoa banida lê o próprio aviso; quem grava são as funções abaixo.
drop policy if exists "banimentos_select_own_or_admin" on public.banimentos;
create policy "banimentos_select_own_or_admin" on public.banimentos
  for select using (usuario_id = auth.uid() or public.is_admin());

revoke all on public.banimentos from anon, authenticated;
grant select on public.banimentos to authenticated;
grant all on public.banimentos to service_role;

-- Todas as regras de acesso passam por aqui.
create or replace function public.is_active_member()
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select exists (
    select 1
    from public.perfis p
    where p.id = auth.uid()
      and p.ativo = true
      and not exists (
        select 1 from public.banimentos b
        where b.usuario_id = p.id and b.ate > now()
      )
  );
$$;

-- Esta regra olhava só perfis.ativo.
drop policy if exists "perfis_update_own_or_admin" on public.perfis;
create policy "perfis_update_own_or_admin" on public.perfis
  for update using (
    (auth.uid() = id and public.is_active_member()) or public.is_admin()
  );

-- Sem p_dias, o banimento é permanente. Banir de novo troca o prazo.
create or replace function public.banir_membro(
  p_id uuid,
  p_dias int default null,
  p_motivo text default ''
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin boolean;
begin
  if not public.is_admin() then
    raise exception 'Apenas administradores podem banir membros.';
  end if;
  if p_dias is not null and p_dias not between 1 and 3650 then
    raise exception 'Prazo inválido.';
  end if;

  select is_admin into v_admin from public.perfis where id = p_id for update;
  if not found then
    raise exception 'Membro não encontrado.';
  end if;
  if v_admin then
    raise exception 'Um administrador não pode ser banido.';
  end if;

  insert into public.banimentos (usuario_id, ate, motivo, criado_por)
  values (
    p_id,
    now() + make_interval(days => p_dias),
    btrim(coalesce(p_motivo, '')),
    auth.uid()
  )
  on conflict (usuario_id) do update
  set ate = excluded.ate,
      motivo = excluded.motivo,
      criado_por = excluded.criado_por,
      criado_em = now();

  update public.perfis set ativo = (p_dias is not null) where id = p_id;
end;
$$;

-- Devolve o acesso, tenha sido tirado por banimento ou não.
create or replace function public.devolver_acesso(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Apenas administradores podem devolver o acesso.';
  end if;
  delete from public.banimentos where usuario_id = p_id;
  update public.perfis set ativo = true where id = p_id;
end;
$$;

revoke all on function
  public.banir_membro(uuid, int, text),
  public.devolver_acesso(uuid)
  from public, anon;
grant execute on function
  public.banir_membro(uuid, int, text),
  public.devolver_acesso(uuid)
  to authenticated;

-- Quem está banido não recebe notificação. Igual à versão anterior, mais a
-- condição do banimento.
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
      or exists (
        select 1 from public.perfis p
        where p.id = u.id
          and p.ativo
          and not exists (
            select 1 from public.banimentos b
            where b.usuario_id = p.id and b.ate > now()
          )
      )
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
