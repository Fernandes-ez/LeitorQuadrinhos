-- Editar o perfil: cada membro muda o próprio nome e escreve uma bio.
alter table public.perfis
  add column if not exists bio text not null default '';

alter table public.perfis
  drop constraint if exists chk_perfis_bio_len,
  add constraint chk_perfis_bio_len check (char_length(bio) <= 160);

-- A regra do nome só vale quando ele muda: um nome antigo fora dela não pode
-- travar as outras gravações do perfil, como o registro do aparelho.
create or replace function public.validar_nome_perfil()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.nome := btrim(regexp_replace(new.nome, '\s+', ' ', 'g'));
  if new.nome is null or char_length(new.nome) not between 2 and 60 then
    raise exception 'O nome deve ter de 2 a 60 letras.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_validar_nome_perfil on public.perfis;
create trigger trg_validar_nome_perfil
  before update of nome on public.perfis
  for each row
  when (new.nome is distinct from old.nome)
  execute function public.validar_nome_perfil();
