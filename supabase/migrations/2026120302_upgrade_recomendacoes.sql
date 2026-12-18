-- Motor de Recomendação Híbrido + Colaborativo
-- Combina:
--   1. Afinidade pessoal: término (+0.5), Amei (+2.0), Curti (+1.0), Não curti (-1.0)
--      cruzando personagem, editora, tipo (HQ/Mangá), autor e tags.
--   2. Filtragem colaborativa: sagas curtidas por membros com gosto parecido
--      (peso dobrado para pessoas que você segue em `seguidores`).
--   3. Descoberta: popularidade no clube + recém-adicionadas.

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
      s.id as saga_id,
      s.personagem_id,
      p.editora_id,
      e.tipo,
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
    join public.personagens p on p.id = s.personagem_id
    join public.editoras e on e.id = p.editora_id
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
  peso_editora as (
    select editora_id, sum(peso) as total
    from afinidades
    group by editora_id
  ),
  peso_tipo as (
    select tipo, sum(peso) as total
    from afinidades
    group by tipo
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
  ),
  pares_similares as (
    select
      av2.usuario_id as outro_usuario_id,
      (
        count(*)
        * case
            when exists (
              select 1 from public.seguidores seg
              where seg.seguidor_id = p_usuario_id
                and seg.seguido_id = av2.usuario_id
            ) then 2.0
            else 1.0
          end
      )::numeric as afinidade_usuario
    from public.avaliacoes av1
    join public.avaliacoes av2
      on av1.saga_id = av2.saga_id
     and av1.usuario_id <> av2.usuario_id
    where av1.usuario_id = p_usuario_id
      and av1.nota in (1, 2)
      and av2.nota in (1, 2)
    group by av2.usuario_id
  ),
  peso_colaborativo as (
    select
      av.saga_id,
      sum(
        ps.afinidade_usuario * case av.nota when 2 then 1.5 when 1 then 0.8 else 0 end
      )::numeric as total
    from pares_similares ps
    join public.avaliacoes av on av.usuario_id = ps.outro_usuario_id
    where av.nota in (1, 2)
    group by av.saga_id
  ),
  popularidade as (
    select
      saga_id,
      sum(case nota when 2 then 0.6 when 1 then 0.3 when -1 then -0.4 else 0 end)::numeric as total
    from public.avaliacoes
    group by saga_id
  )
  select
    s.id as saga_id,
    s.titulo,
    s.personagem_id,
    s.autor,
    s.capa_drive_id,
    s.tags,
    (
      coalesce(pp.total, 0) * 1.4
      + coalesce(pe.total, 0) * 1.0
      + coalesce(ptp.total, 0) * 0.6
      + coalesce(pa.total, 0) * 1.2
      + coalesce((
          select sum(pt.total)
          from unnest(s.tags) t
          join peso_tag pt on pt.tag = t
        ), 0)
      + coalesce(pc.total, 0) * 1.3
      + coalesce(pop.total, 0)
    )::numeric as score
  from public.sagas s
  join public.personagens p on p.id = s.personagem_id
  join public.editoras e on e.id = p.editora_id
  left join peso_personagem pp on pp.personagem_id = s.personagem_id
  left join peso_editora pe on pe.editora_id = p.editora_id
  left join peso_tipo ptp on ptp.tipo = e.tipo
  left join peso_autor pa on pa.autor = nullif(trim(s.autor), '')
  left join peso_colaborativo pc on pc.saga_id = s.id
  left join popularidade pop on pop.saga_id = s.id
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
  order by score desc, s.criado_em desc, s.ordem_leitura asc
  limit greatest(p_limite, 1);
$$;
