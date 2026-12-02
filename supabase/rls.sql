-- Row Level Security (RLS) e proteção de campos administrativos
-- Execute após supabase/schema.sql

create or replace function public.is_admin()
returns boolean
language sql
security definer
stable
as $$
  select exists (
    select 1
    from public.perfis
    where id = auth.uid()
      and is_admin = true
      and ativo = true
  );
$$;

create or replace function public.is_active_member()
returns boolean
language sql
security definer
stable
as $$
  select exists (
    select 1
    from public.perfis
    where id = auth.uid()
      and ativo = true
  );
$$;

-- Impede que usuários comuns alterem is_admin, ativo ou limite_aparelhos no próprio perfil
create or replace function public.protect_perfis_admin_fields()
returns trigger
language plpgsql
security definer
as $$
begin
  if not public.is_admin() then
    new.is_admin := old.is_admin;
    new.ativo := old.ativo;
    new.limite_aparelhos := old.limite_aparelhos;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_protect_perfis_admin_fields on public.perfis;
create trigger trg_protect_perfis_admin_fields
  before update on public.perfis
  for each row
  execute function public.protect_perfis_admin_fields();

-- Habilita RLS em todas as tabelas
alter table public.perfis enable row level security;
alter table public.editoras enable row level security;
alter table public.personagens enable row level security;
alter table public.sagas enable row level security;
alter table public.capitulos enable row level security;
alter table public.historico_leitura enable row level security;
alter table public.avaliacoes enable row level security;
alter table public.comentarios enable row level security;
alter table public.listas_tematicas enable row level security;
alter table public.listas_sagas enable row level security;
alter table public.paineis_leitura enable row level security;

-- PERFIS
create policy "perfis_select_own_or_admin" on public.perfis
  for select using (auth.uid() = id or public.is_admin());

create policy "perfis_update_own_or_admin" on public.perfis
  for update using ((auth.uid() = id and ativo = true) or public.is_admin());

create policy "perfis_admin_insert" on public.perfis
  for insert with check (public.is_admin());

create policy "perfis_admin_delete" on public.perfis
  for delete using (public.is_admin());

-- CATALOGO (leitura para membros ativos; escrita apenas admin)
create policy "editoras_select_member" on public.editoras
  for select using (public.is_active_member());
create policy "editoras_admin_all" on public.editoras
  for all using (public.is_admin()) with check (public.is_admin());

create policy "personagens_select_member" on public.personagens
  for select using (public.is_active_member());
create policy "personagens_admin_all" on public.personagens
  for all using (public.is_admin()) with check (public.is_admin());

create policy "sagas_select_member" on public.sagas
  for select using (public.is_active_member());
create policy "sagas_admin_all" on public.sagas
  for all using (public.is_admin()) with check (public.is_admin());

create policy "capitulos_select_member" on public.capitulos
  for select using (public.is_active_member());
create policy "capitulos_admin_all" on public.capitulos
  for all using (public.is_admin()) with check (public.is_admin());

create policy "listas_tematicas_select_member" on public.listas_tematicas
  for select using (public.is_active_member());
create policy "listas_tematicas_admin_all" on public.listas_tematicas
  for all using (public.is_admin()) with check (public.is_admin());

create policy "listas_sagas_select_member" on public.listas_sagas
  for select using (public.is_active_member());
create policy "listas_sagas_admin_all" on public.listas_sagas
  for all using (public.is_admin()) with check (public.is_admin());

create policy "paineis_leitura_select_member" on public.paineis_leitura
  for select using (public.is_active_member());
create policy "paineis_leitura_admin_all" on public.paineis_leitura
  for all using (public.is_admin()) with check (public.is_admin());

-- HISTORICO DE LEITURA (dono gerencia; admin pode consultar)
create policy "historico_own_all" on public.historico_leitura
  for all using (auth.uid() = usuario_id and public.is_active_member())
  with check (auth.uid() = usuario_id and public.is_active_member());

create policy "historico_admin_select" on public.historico_leitura
  for select using (public.is_admin());

-- AVALIACOES
create policy "avaliacoes_own_all" on public.avaliacoes
  for all using (auth.uid() = usuario_id and public.is_active_member())
  with check (auth.uid() = usuario_id and public.is_active_member());

create policy "avaliacoes_select_member" on public.avaliacoes
  for select using (public.is_active_member());

-- COMENTARIOS
create policy "comentarios_select_member" on public.comentarios
  for select using (public.is_active_member());

create policy "comentarios_insert_own" on public.comentarios
  for insert with check (auth.uid() = usuario_id and public.is_active_member());

create policy "comentarios_update_delete_own_or_admin" on public.comentarios
  for update using ((auth.uid() = usuario_id and public.is_active_member()) or public.is_admin());

create policy "comentarios_delete_own_or_admin" on public.comentarios
  for delete using ((auth.uid() = usuario_id and public.is_active_member()) or public.is_admin());
