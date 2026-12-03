-- Tabela de controle de versões do app (redirecionamento para novo APK no Drive)
create table if not exists public.app_versoes (
  id uuid default gen_random_uuid() primary key,
  plataforma text not null default 'android' check (plataforma in ('android', 'ios', 'web')),
  versao text not null,
  build_number int not null,
  download_url text not null,
  notas text default '',
  obrigatoria boolean default false,
  criado_em timestamp with time zone default now()
);

alter table public.app_versoes enable row level security;

drop policy if exists "app_versoes_select_member" on public.app_versoes;
create policy "app_versoes_select_member" on public.app_versoes
  for select using (public.is_active_member());

drop policy if exists "app_versoes_admin_all" on public.app_versoes;
create policy "app_versoes_admin_all" on public.app_versoes
  for all using (public.is_admin()) with check (public.is_admin());
