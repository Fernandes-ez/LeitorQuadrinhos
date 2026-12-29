-- O que os membros pedem ("sentiu falta de alguma edição?") e o que enviam para
-- o acervo, em arquivo ou link. Nada entra sem a aprovação do administrador.

create table if not exists public.pedidos_acervo (
  id uuid primary key default gen_random_uuid(),
  usuario_id uuid not null default auth.uid()
    references public.perfis(id) on delete cascade,
  tipo text not null default 'pedido' check (tipo in ('pedido', 'envio')),
  titulo text not null check (char_length(trim(titulo)) between 2 and 120),
  detalhe text not null default '' check (char_length(detalhe) <= 500),
  link text not null default ''
    check (link = '' or (link ~* '^https?://' and char_length(link) <= 500)),
  -- [{"nome": "Capítulo 1.cbz", "path": "<usuario>/<envio>/capitulo-1.cbz"}]
  arquivos jsonb not null default '[]'::jsonb
    check (jsonb_typeof(arquivos) = 'array' and jsonb_array_length(arquivos) <= 10),
  status text not null default 'aberto'
    check (status in ('aberto', 'aprovado', 'adicionado', 'recusado')),
  criado_em timestamptz not null default now(),
  respondido_em timestamptz,
  respondido_por uuid references public.perfis(id) on delete set null,
  constraint envio_tem_conteudo check (
    tipo = 'pedido' or link <> '' or arquivos <> '[]'::jsonb
  )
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
    -- Só arquivos da própria pasta: ao responder, o administrador os apaga.
    and not exists (
      select 1 from jsonb_array_elements(arquivos) a
      where coalesce(a ->> 'path', '') not like auth.uid()::text || '/%'
    )
  );

create policy "pedidos_acervo_admin_update" on public.pedidos_acervo
  for update using (public.is_admin()) with check (public.is_admin());

revoke all on public.pedidos_acervo from anon, authenticated;
grant select, insert, update on public.pedidos_acervo to authenticated;
grant all on public.pedidos_acervo to service_role;

-- Arquivos à espera de aprovação. Bucket privado; 50 MB é o teto por arquivo do
-- plano gratuito, e os maiores vão por link.
insert into storage.buckets (id, name, public, file_size_limit)
values ('envios', 'envios', false, 52428800)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit;

-- Quantos arquivos a pessoa já tem à espera, para ninguém encher o espaço.
create or replace function public.envios_em_espera()
returns bigint
language sql
security definer
stable
set search_path = public
as $$
  select count(*) from storage.objects
  where bucket_id = 'envios'
    and (storage.foldername(name))[1] = auth.uid()::text;
$$;

revoke all on function public.envios_em_espera() from public, anon;
grant execute on function public.envios_em_espera() to authenticated;

create policy "envios_own_insert" on storage.objects
  for insert with check (
    bucket_id = 'envios'
    and (storage.foldername(name))[1] = auth.uid()::text
    and name ~* '\.(cbz|cbr|pdf|zip)$'
    and public.is_active_member()
    and public.envios_em_espera() < 10
  );

create policy "envios_own_or_admin_select" on storage.objects
  for select using (
    bucket_id = 'envios'
    and (
      ((storage.foldername(name))[1] = auth.uid()::text and public.is_active_member())
      or public.is_admin()
    )
  );

create policy "envios_own_or_admin_delete" on storage.objects
  for delete using (
    bucket_id = 'envios'
    and (
      ((storage.foldername(name))[1] = auth.uid()::text and public.is_active_member())
      or public.is_admin()
    )
  );
