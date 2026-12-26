-- Miniaturas prontas das capas, geradas por scripts/gerar_capas.py.
-- Bucket privado: só membros ativos leem; só a chave de serviço grava.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('capas', 'capas', false, 524288, array['image/webp'])
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "capas_member_read" on storage.objects;
create policy "capas_member_read" on storage.objects
  for select using (
    bucket_id = 'capas' and (select public.is_active_member())
  );
