-- Feed: cada pessoa edita os próprios posts. Administradores apagam, mas não
-- editam, o que os outros escreveram.

alter table public.feed_posts
  add column if not exists editado_em timestamptz;

drop policy if exists "feed_posts_update_own" on public.feed_posts;
create policy "feed_posts_update_own" on public.feed_posts
  for update using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());

-- Autor, tipo e datas não mudam.
revoke update on public.feed_posts from public, anon, authenticated;
grant update (
  texto, saga_id, capitulo_id, pagina, contem_spoiler, marcas
) on public.feed_posts to authenticated;

create or replace function public.feed_marcar_edicao()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.editado_em := now();
  return new;
end;
$$;

-- Apagar uma saga ou edição do acervo também muda o post, por dentro de outro
-- trigger (a chave estrangeira); isso não é edição.
drop trigger if exists feed_marcar_edicao on public.feed_posts;
create trigger feed_marcar_edicao
  before update on public.feed_posts
  for each row when (
    pg_trigger_depth() = 0
    and (old.texto, old.saga_id, old.capitulo_id, old.pagina,
         old.contem_spoiler, old.marcas)
      is distinct from
        (new.texto, new.saga_id, new.capitulo_id, new.pagina,
         new.contem_spoiler, new.marcas)
  )
  execute function public.feed_marcar_edicao();

-- Na edição, só recebe aviso quem ainda não estava marcado.
create or replace function public.push_ao_mencionar_em_post()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_marcados uuid[] := array_remove(
    public.pessoas_marcadas(new.marcas, new.texto), new.usuario_id
  );
begin
  if tg_op = 'UPDATE' then
    v_marcados := array(
      select unnest(v_marcados)
      except select unnest(public.pessoas_marcadas(old.marcas, old.texto))
    );
  end if;
  if cardinality(v_marcados) > 0 then
    perform public.push_enfileirar(
      v_marcados,
      'social',
      (select nome from public.perfis where id = new.usuario_id)
        || ' mencionou você em um post',
      case when new.contem_spoiler
        then 'O post tem spoiler. Toque para ver.' else new.texto end,
      'post:' || new.id, 'mencao:' || new.id
    );
  end if;
  return null;
end;
$$;

drop trigger if exists push_mencao_post_editado on public.feed_posts;
create trigger push_mencao_post_editado
  after update of texto, marcas on public.feed_posts
  for each row when (new.marcas <> '[]'::jsonb)
  execute function public.push_ao_mencionar_em_post();

revoke all on function public.feed_marcar_edicao()
  from public, anon, authenticated;
