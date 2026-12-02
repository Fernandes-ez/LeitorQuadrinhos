-- Motor de Recomendação Híbrido
-- Pesos:
--   Término de leitura (implícito): +0.5
--   Amei (nota = 2): +2.0
--   Curti (nota = 1): +1.0
--   Não curti (nota = -1): -1.0
-- Cruza tags, autor e personagem_id para ranquear sagas não avaliadas negativamente.

create or replace function public.recomendar_sagas(
  p_usuario_id uuid default auth.uid(),
  p_limite int default 10
)
returns table (
  saga_id uuid,
  titulo text,
  personagem_id uuid,
  autor text,
  capa_drive_id text,
  tags text[],
  score numeric
)
language sql
stable
as $$
  with afinidades as (
    select
      s.personagem_id,
      nullif(trim(s.autor), '') as autor,
      s.tags,
      coalesce(
        case a.nota
          when 2 then 2.0
          when 1 then 1.0
          when -1 then -1.0
          else 0.0
        end,
        0.0
      ) + case
        when exists (
          select 1
          from public.historico_leitura h
          join public.capitulos c on c.id = h.capitulo_id
          where h.usuario_id = p_usuario_id
            and c.saga_id = s.id
            and h.concluido = true
        ) then 0.5
        else 0.0
      end as peso
    from public.sagas s
    left join public.avaliacoes a
      on a.saga_id = s.id and a.usuario_id = p_usuario_id
    where a.usuario_id is not null
       or exists (
         select 1
         from public.historico_leitura h
         join public.capitulos c on c.id = h.capitulo_id
         where h.usuario_id = p_usuario_id
           and c.saga_id = s.id
           and h.concluido = true
       )
  ),
  peso_personagem as (
    select personagem_id, sum(peso) as total
    from afinidades
    group by personagem_id
  ),
  peso_autor as (
    select autor, sum(peso) as total
    from afinidades
    where autor is not null
    group by autor
  ),
  peso_tag as (
    select unnest(tags) as tag, sum(peso) as total
    from afinidades
    group by unnest(tags)
  )
  select
    s.id as saga_id,
    s.titulo,
    s.personagem_id,
    s.autor,
    s.capa_drive_id,
    s.tags,
    (
      coalesce(pp.total, 0) * 1.5
      + coalesce(pa.total, 0) * 1.2
      + coalesce((
          select sum(pt.total)
          from unnest(s.tags) t
          join peso_tag pt on pt.tag = t
        ), 0)
    )::numeric as score
  from public.sagas s
  left join peso_personagem pp on pp.personagem_id = s.personagem_id
  left join peso_autor pa on pa.autor = nullif(trim(s.autor), '')
  left join public.avaliacoes av
    on av.saga_id = s.id and av.usuario_id = p_usuario_id
  where coalesce(av.nota, 0) <> -1
    and not exists (
      select 1
      from public.capitulos c
      left join public.historico_leitura h
        on h.capitulo_id = c.id and h.usuario_id = p_usuario_id
      where c.saga_id = s.id
      group by c.saga_id
      having count(*) > 0 and count(*) = count(*) filter (where h.concluido = true)
    )
  order by score desc, s.ordem_leitura asc, s.criado_em desc
  limit greatest(p_limite, 1);
$$;
