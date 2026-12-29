-- Pedidos dos membros para o acervo: "sentiu falta de alguma edição?".

create table if not exists public.pedidos_acervo (
  id uuid primary key default gen_random_uuid(),
  usuario_id uuid not null default auth.uid()
    references public.perfis(id) on delete cascade,
  titulo text not null check (char_length(trim(titulo)) between 2 and 120),
  detalhe text not null default '' check (char_length(detalhe) <= 500),
  status text not null default 'aberto'
    check (status in ('aberto', 'adicionado', 'recusado')),
  criado_em timestamptz not null default now(),
  respondido_em timestamptz,
  respondido_por uuid references public.perfis(id) on delete set null
);

create index if not exists idx_pedidos_acervo_status
  on public.pedidos_acervo (status, criado_em);
create index if not exists idx_pedidos_acervo_usuario
  on public.pedidos_acervo (usuario_id, respondido_em);

alter table public.pedidos_acervo enable row level security;

create policy "pedidos_acervo_select" on public.pedidos_acervo
  for select using (
    (usuario_id = auth.uid() and public.is_active_member()) or public.is_admin()
  );

-- Quem pede não escolhe a resposta: ela é do administrador.
create policy "pedidos_acervo_insert" on public.pedidos_acervo
  for insert with check (
    usuario_id = auth.uid()
    and public.is_active_member()
    and status = 'aberto'
    and respondido_em is null
    and respondido_por is null
  );

create policy "pedidos_acervo_admin_update" on public.pedidos_acervo
  for update using (public.is_admin()) with check (public.is_admin());

revoke all on public.pedidos_acervo from anon, authenticated;
grant select, insert, update on public.pedidos_acervo to authenticated;
grant all on public.pedidos_acervo to service_role;
