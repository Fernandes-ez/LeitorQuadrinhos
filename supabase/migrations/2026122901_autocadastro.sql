-- Autocadastro com aprovação: a pessoa cria a conta pela função signup-request
-- e só vira membro (linha em perfis) quando um administrador aceita.

create table if not exists public.solicitacoes_cadastro (
  id uuid primary key references auth.users(id) on delete cascade,
  nome text not null check (char_length(nome) between 2 and 60),
  email text not null,
  mensagem text not null default '' check (char_length(mensagem) <= 280),
  status text not null default 'pendente'
    check (status in ('pendente', 'aceita', 'recusada')),
  criado_em timestamptz not null default now(),
  respondido_em timestamptz,
  respondido_por uuid references public.perfis(id) on delete set null
);

create index if not exists idx_solicitacoes_cadastro_status
  on public.solicitacoes_cadastro (status, criado_em);

alter table public.solicitacoes_cadastro enable row level security;

-- Só leitura pelo app: quem grava é a função signup-request e a RPC abaixo.
drop policy if exists "solicitacoes_select_own_or_admin" on public.solicitacoes_cadastro;
create policy "solicitacoes_select_own_or_admin" on public.solicitacoes_cadastro
  for select using (id = auth.uid() or public.is_admin());

revoke all on public.solicitacoes_cadastro from anon, authenticated;
grant select on public.solicitacoes_cadastro to authenticated;
grant all on public.solicitacoes_cadastro to service_role;

-- Uma solicitação recusada ainda pode ser aceita depois; uma aceita não volta
-- atrás por aqui (para isso, o administrador desativa o membro).
create or replace function public.responder_solicitacao_cadastro(
  p_id uuid,
  p_aceitar boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sol public.solicitacoes_cadastro;
begin
  if not public.is_admin() then
    raise exception 'Apenas administradores podem responder solicitações.';
  end if;

  select * into v_sol
  from public.solicitacoes_cadastro
  where id = p_id
  for update;

  if not found then
    raise exception 'Solicitação não encontrada.';
  end if;
  if v_sol.status = 'aceita' then
    raise exception 'Esta solicitação já foi aceita.';
  end if;

  if p_aceitar then
    insert into public.perfis (id, nome)
    values (v_sol.id, v_sol.nome)
    on conflict (id) do nothing;
  end if;

  update public.solicitacoes_cadastro
  set status = case when p_aceitar then 'aceita' else 'recusada' end,
      respondido_em = now(),
      respondido_por = auth.uid()
  where id = p_id;
end;
$$;

revoke all on function public.responder_solicitacao_cadastro(uuid, boolean) from public, anon;
grant execute on function public.responder_solicitacao_cadastro(uuid, boolean) to authenticated;

-- Agora existe conta sem perfil ativo: estas duas policies só olhavam o dono.
drop policy if exists "listas_tematicas_member_own" on public.listas_tematicas;
create policy "listas_tematicas_member_own" on public.listas_tematicas
  for all using ((criado_por = auth.uid() and public.is_active_member()) or public.is_admin())
  with check ((criado_por = auth.uid() and public.is_active_member()) or public.is_admin());

drop policy if exists "listas_sagas_member_own" on public.listas_sagas;
create policy "listas_sagas_member_own" on public.listas_sagas
  for all using (
    exists (
      select 1 from public.listas_tematicas l
      where l.id = lista_id
        and ((l.criado_por = auth.uid() and public.is_active_member()) or public.is_admin())
    )
  )
  with check (
    exists (
      select 1 from public.listas_tematicas l
      where l.id = lista_id
        and ((l.criado_por = auth.uid() and public.is_active_member()) or public.is_admin())
    )
  );

-- Reafirma a exigência da v4, que pela ordem dos nomes pode ter rodado antes
-- da v3 e sido desfeita por ela.
alter policy "feed_curtidas_own" on public.feed_curtidas
  using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());
alter policy "enquetes_votos_own" on public.enquetes_votos
  using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());
alter policy "sagas_seguidas_own" on public.sagas_seguidas
  using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());
alter policy "avaliacoes_curtidas_own" on public.avaliacoes_curtidas
  using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());
