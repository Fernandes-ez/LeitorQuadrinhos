-- O dono do clube dá e tira a administração; os outros administradores não.

alter table public.perfis
  add column if not exists dono boolean not null default false;

create unique index if not exists perfis_um_dono
  on public.perfis (dono) where dono;

-- Com mais de um administrador não há como saber qual é o dono: ninguém é
-- marcado, e o aviso aparece no registro da publicação.
do $$
declare
  v_admins int;
begin
  if exists (select 1 from public.perfis where dono) then
    return;
  end if;
  select count(*) into v_admins from public.perfis where is_admin;
  if v_admins = 1 then
    update public.perfis set dono = true where is_admin;
    raise notice 'Dono do clube: definido.';
  else
    raise warning 'Dono do clube: não definido, há % administradores.', v_admins;
  end if;
end;
$$;

create or replace function public.is_dono()
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select exists (
    select 1 from public.perfis
    where id = auth.uid() and dono and is_admin and ativo
  );
$$;

-- As regras de perfis deixam um administrador gravar qualquer linha. Aqui
-- ficam as exceções. Sem auth.uid() é o servidor, que passa.
create or replace function public.proteger_administracao()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if tg_op = 'INSERT' then
    if new.dono or (new.is_admin and not public.is_dono()) then
      raise exception 'Só o dono do clube escolhe os administradores.';
    end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    if old.dono or (old.is_admin and not public.is_dono()) then
      raise exception 'Só o dono do clube tira um administrador.';
    end if;
    return old;
  end if;

  if new.id is distinct from old.id or new.dono is distinct from old.dono then
    raise exception 'O dono do clube não pode ser trocado por aqui.';
  end if;
  if new.is_admin is distinct from old.is_admin
     and (old.dono or not public.is_dono()) then
    raise exception 'Só o dono do clube escolhe os administradores.';
  end if;
  if old.dono and new.ativo is distinct from old.ativo then
    raise exception 'O dono do clube não pode perder o acesso.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_proteger_administracao on public.perfis;
create trigger trg_proteger_administracao
  before insert or update or delete on public.perfis
  for each row execute function public.proteger_administracao();

create or replace function public.definir_administrador(
  p_id uuid,
  p_admin boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_perfil public.perfis;
begin
  if not public.is_dono() then
    raise exception 'Só o dono do clube escolhe os administradores.';
  end if;
  if p_admin is null then
    raise exception 'Escolha inválida.';
  end if;

  select * into v_perfil from public.perfis where id = p_id for update;
  if not found then
    raise exception 'Membro não encontrado.';
  end if;
  if v_perfil.dono then
    raise exception 'O dono do clube é sempre administrador.';
  end if;
  if p_admin and (
    v_perfil.ativo is not true
    or exists (
      select 1 from public.banimentos b
      where b.usuario_id = p_id and (b.ate is null or b.ate > now())
    )
  ) then
    raise exception 'Devolva o acesso antes de tornar administrador.';
  end if;

  update public.perfis set is_admin = p_admin where id = p_id;
end;
$$;

revoke all on function
  public.definir_administrador(uuid, boolean),
  public.is_dono()
  from public, anon;
grant execute on function public.is_dono() to authenticated;
grant execute on function public.definir_administrador(uuid, boolean)
  to authenticated;
