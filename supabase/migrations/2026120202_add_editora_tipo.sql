-- Migration: separa editoras entre HQ e Mangá
alter table public.editoras
  add column if not exists tipo text not null default 'hq'
  check (tipo in ('hq', 'manga'));
