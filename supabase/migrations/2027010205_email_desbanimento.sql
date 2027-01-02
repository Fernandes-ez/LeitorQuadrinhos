-- E-mail para quem teve o banimento cancelado pelo administrador. O que acaba
-- sozinho, no prazo, já foi avisado no e-mail do banimento.

alter table public.email_fila drop constraint if exists email_fila_tipo_check;
alter table public.email_fila add constraint email_fila_tipo_check check (
  tipo in ('confirmacao', 'aceito', 'recusado', 'banimento', 'desbanimento')
);

-- Igual à versão anterior, mais o tipo novo.
create or replace function public.email_retirar(p_limite int default 10)
returns table (
  id bigint, tipo text, email text, nome text,
  codigo uuid, motivo text, ate timestamptz
)
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
begin
  -- Sai da fila o que envelheceu, falhou demais ou deixou de valer.
  delete from public.email_fila f
  where f.livre_em <= now()
    and (
      f.criado_em < now() - interval '3 days'
      or f.tentativas >= 5
      or not case f.tipo
        when 'banimento' then exists (
          select 1 from public.banimentos b
          where b.usuario_id = f.usuario_id
            and (b.ate is null or b.ate > now())
        )
        when 'desbanimento' then exists (
          select 1 from public.perfis p
          where p.id = f.usuario_id and p.ativo
        ) and not exists (
          select 1 from public.banimentos b
          where b.usuario_id = f.usuario_id
            and (b.ate is null or b.ate > now())
        )
        else exists (
          select 1 from public.solicitacoes_cadastro s
          where s.id = f.usuario_id
            and case f.tipo
              when 'aceito' then s.status = 'aceita'
              when 'recusado' then s.status = 'recusada'
              else s.status = 'pendente' and s.email_confirmado_em is null
            end
        )
      end
    );

  return query
  with leva as (
    update public.email_fila f
    set tentativas = f.tentativas + 1,
        livre_em = now() + interval '2 minutes'
    where f.id in (
      select q.id from public.email_fila q
      where q.livre_em <= now()
      order by q.id
      limit p_limite
      for update skip locked
    )
    returning f.id, f.tipo, f.usuario_id
  )
  select l.id, l.tipo, u.email::text, coalesce(p.nome, s.nome, ''),
    c.codigo, b.motivo, b.ate
  from leva l
  join auth.users u on u.id = l.usuario_id
  left join public.perfis p on p.id = l.usuario_id
  left join public.solicitacoes_cadastro s on s.id = l.usuario_id
  left join public.cadastro_confirmacoes c on c.usuario_id = l.usuario_id
  left join public.banimentos b on b.usuario_id = l.usuario_id
  order by l.id;
end;
$$;

create or replace function public.email_ao_desbanir()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Sem perfil, a linha saiu porque a conta foi apagada.
  if (old.ate is null or old.ate > now())
    and exists (select 1 from public.perfis where id = old.usuario_id)
  then
    perform public.email_enfileirar(old.usuario_id, 'desbanimento');
  end if;
  return null;
end;
$$;
revoke all on function public.email_ao_desbanir()
  from public, anon, authenticated;

drop trigger if exists email_desbanimento on public.banimentos;
create trigger email_desbanimento
  after delete on public.banimentos
  for each row execute function public.email_ao_desbanir();
