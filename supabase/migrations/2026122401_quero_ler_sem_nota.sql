-- "Quero Ler" deixa de exigir uma nota. Antes, marcar uma saga para ler
-- gravava "Curti" sem a pessoa ter avaliado nada.
alter table public.avaliacoes alter column nota drop not null;

-- A afinidade de gosto considera só as sagas que os dois avaliaram.
create or replace function public.afinidade_usuario(p_target_id uuid)
returns table (
  afinidade_pct int,
  em_comum bigint,
  sagas_em_comum text[]
)
language sql
security definer
set search_path = public
as $$
  with pares as (
    select
      a.saga_id,
      s.titulo,
      a.nota as minha_nota,
      b.nota as nota_alvo
    from public.avaliacoes a
    join public.avaliacoes b
      on b.saga_id = a.saga_id and b.usuario_id = p_target_id
    join public.sagas s on s.id = a.saga_id
    where a.usuario_id = auth.uid()
      and a.nota is not null
      and b.nota is not null
      and public.is_active_member()
  )
  select
    case
      when count(*) = 0 then 0
      else round(
        (count(*) filter (where (minha_nota > 0 and nota_alvo > 0) or (minha_nota < 0 and nota_alvo < 0))::numeric / count(*)::numeric) * 100
      )::int
    end as afinidade_pct,
    count(*)::bigint as em_comum,
    coalesce(
      array_agg(titulo) filter (where minha_nota >= 1 and nota_alvo >= 1),
      '{}'::text[]
    ) as sagas_em_comum
  from pares;
$$;
