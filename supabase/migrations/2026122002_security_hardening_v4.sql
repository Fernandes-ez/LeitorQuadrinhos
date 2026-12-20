-- Security Hardening v4: protege colunas sensíveis em perfis, exige is_active_member() nas policies,
-- limita tamanho de textos no banco e adiciona RPC segura para Buddy Read.

-- 1. Trigger para impedir escalação de privilégio em public.perfis (is_admin, ativo, limite_aparelhos)
create or replace function public.protect_perfis_sensitive_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Permite alterações de sistema/service_role (auth.uid() is null) ou de administradores ativos
  if auth.uid() is not null and not public.is_admin() then
    if new.is_admin is distinct from old.is_admin
       or new.ativo is distinct from old.ativo
       or new.limite_aparelhos is distinct from old.limite_aparelhos then
      raise exception 'Apenas administradores podem alterar permissões ou limites do perfil.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_protect_perfis_sensitive on public.perfis;
create trigger trg_protect_perfis_sensitive
  before update on public.perfis
  for each row execute function public.protect_perfis_sensitive_columns();

-- 2. Exigir public.is_active_member() nas policies pessoais de v2/v3
drop policy if exists "marcadores_own_all" on public.marcadores_leitura;
create policy "marcadores_own_all" on public.marcadores_leitura
  for all using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());

drop policy if exists "feed_curtidas_own" on public.feed_curtidas;
create policy "feed_curtidas_own" on public.feed_curtidas
  for all using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());

drop policy if exists "enquetes_votos_own" on public.enquetes_votos;
create policy "enquetes_votos_own" on public.enquetes_votos
  for all using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());

drop policy if exists "sagas_seguidas_own" on public.sagas_seguidas;
create policy "sagas_seguidas_own" on public.sagas_seguidas
  for all using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());

drop policy if exists "avaliacoes_curtidas_own" on public.avaliacoes_curtidas;
create policy "avaliacoes_curtidas_own" on public.avaliacoes_curtidas
  for all using (usuario_id = auth.uid() and public.is_active_member())
  with check (usuario_id = auth.uid() and public.is_active_member());

-- 3. Limites de tamanho no banco contra payloads abusivos
alter table public.feed_posts
  drop constraint if exists chk_feed_posts_texto_len,
  add constraint chk_feed_posts_texto_len check (char_length(texto) <= 1000);

alter table public.feed_comentarios
  drop constraint if exists chk_feed_comentarios_texto_len,
  add constraint chk_feed_comentarios_texto_len check (char_length(texto) <= 600);

alter table public.avaliacoes
  drop constraint if exists chk_avaliacoes_resenha_len,
  add constraint chk_avaliacoes_resenha_len check (char_length(coalesce(resenha, '')) <= 500);

alter table public.marcadores_leitura
  drop constraint if exists chk_marcadores_nota_len,
  add constraint chk_marcadores_nota_len check (char_length(coalesce(nota, '')) <= 280);

-- 4. RPC segura para qualquer membro do grupo/DM definir a saga do Buddy Read
create or replace function public.definir_buddy_saga(
  p_grupo_id uuid,
  p_saga_id uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_active_member() or not public.is_chat_member(p_grupo_id) then
    raise exception 'Sem permissão para alterar a leitura conjunta deste chat.';
  end if;

  update public.chat_grupos
  set buddy_saga_id = p_saga_id
  where id = p_grupo_id;
end;
$$;
