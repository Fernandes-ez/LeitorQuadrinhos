-- Chat em grupo estilo WhatsApp (grupos públicos e privados + indicações de sagas/capítulos + citações)

create table if not exists public.chat_grupos (
  id uuid default gen_random_uuid() primary key,
  nome text not null,
  descricao text,
  privado boolean not null default false,
  criado_por uuid references public.perfis(id) on delete set null,
  criado_em timestamp with time zone default now()
);

create table if not exists public.chat_membros (
  grupo_id uuid references public.chat_grupos(id) on delete cascade not null,
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  papel text not null default 'membro' check (papel in ('admin', 'membro')),
  ultimo_acesso_em timestamp with time zone default now(),
  criado_em timestamp with time zone default now(),
  primary key (grupo_id, usuario_id)
);

create table if not exists public.chat_mensagens (
  id uuid default gen_random_uuid() primary key,
  grupo_id uuid references public.chat_grupos(id) on delete cascade not null,
  usuario_id uuid references public.perfis(id) on delete cascade not null,
  texto text,
  saga_id uuid references public.sagas(id) on delete set null,
  capitulo_id uuid references public.capitulos(id) on delete set null,
  reply_to_id uuid references public.chat_mensagens(id) on delete set null,
  criado_em timestamp with time zone default now()
);

create index if not exists idx_chat_mensagens_grupo_criado
  on public.chat_mensagens (grupo_id, criado_em desc);

-- Helpers security definer para evitar recursão em policies RLS
create or replace function public.is_chat_member(p_grupo_id uuid)
returns boolean
language sql
security definer
stable
as $$
  select exists (
    select 1
    from public.chat_membros
    where grupo_id = p_grupo_id
      and usuario_id = auth.uid()
  );
$$;

create or replace function public.is_chat_group_admin(p_grupo_id uuid)
returns boolean
language sql
security definer
stable
as $$
  select exists (
    select 1
    from public.chat_membros
    where grupo_id = p_grupo_id
      and usuario_id = auth.uid()
      and papel = 'admin'
  );
$$;

-- Adiciona o criador automaticamente como admin do grupo
create or replace function public.handle_new_chat_grupo()
returns trigger
language plpgsql
security definer
as $$
begin
  if new.criado_por is not null then
    insert into public.chat_membros (grupo_id, usuario_id, papel)
    values (new.id, new.criado_por, 'admin')
    on conflict (grupo_id, usuario_id) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists on_chat_grupo_created on public.chat_grupos;
create trigger on_chat_grupo_created
  after insert on public.chat_grupos
  for each row execute function public.handle_new_chat_grupo();

-- RLS
alter table public.chat_grupos enable row level security;
alter table public.chat_membros enable row level security;
alter table public.chat_mensagens enable row level security;

drop policy if exists "chat_grupos_select" on public.chat_grupos;
create policy "chat_grupos_select" on public.chat_grupos
  for select using (
    public.is_active_member()
    and (
      not privado
      or public.is_chat_member(id)
      or criado_por = auth.uid()
    )
  );

drop policy if exists "chat_grupos_insert" on public.chat_grupos;
create policy "chat_grupos_insert" on public.chat_grupos
  for insert with check (
    public.is_active_member()
    and criado_por = auth.uid()
  );

drop policy if exists "chat_grupos_update" on public.chat_grupos;
create policy "chat_grupos_update" on public.chat_grupos
  for update using (
    public.is_active_member()
    and (public.is_chat_group_admin(id) or public.is_admin())
  );

drop policy if exists "chat_grupos_delete" on public.chat_grupos;
create policy "chat_grupos_delete" on public.chat_grupos
  for delete using (
    public.is_active_member()
    and (public.is_chat_group_admin(id) or public.is_admin())
  );

drop policy if exists "chat_membros_select" on public.chat_membros;
create policy "chat_membros_select" on public.chat_membros
  for select using (
    public.is_active_member()
    and (
      public.is_chat_member(grupo_id)
      or exists (
        select 1 from public.chat_grupos g
        where g.id = grupo_id and not g.privado
      )
    )
  );

drop policy if exists "chat_membros_insert" on public.chat_membros;
create policy "chat_membros_insert" on public.chat_membros
  for insert with check (
    public.is_active_member()
    and (
      (
        usuario_id = auth.uid()
        and exists (
          select 1 from public.chat_grupos g
          where g.id = grupo_id and not g.privado
        )
      )
      or public.is_chat_group_admin(grupo_id)
      or public.is_admin()
    )
  );

drop policy if exists "chat_membros_update" on public.chat_membros;
create policy "chat_membros_update" on public.chat_membros
  for update using (
    public.is_active_member()
    and (usuario_id = auth.uid() or public.is_chat_group_admin(grupo_id))
  );

drop policy if exists "chat_membros_delete" on public.chat_membros;
create policy "chat_membros_delete" on public.chat_membros
  for delete using (
    public.is_active_member()
    and (
      usuario_id = auth.uid()
      or public.is_chat_group_admin(grupo_id)
      or public.is_admin()
    )
  );

drop policy if exists "chat_mensagens_select" on public.chat_mensagens;
create policy "chat_mensagens_select" on public.chat_mensagens
  for select using (
    public.is_active_member()
    and public.is_chat_member(grupo_id)
  );

drop policy if exists "chat_mensagens_insert" on public.chat_mensagens;
create policy "chat_mensagens_insert" on public.chat_mensagens
  for insert with check (
    public.is_active_member()
    and usuario_id = auth.uid()
    and public.is_chat_member(grupo_id)
  );

drop policy if exists "chat_mensagens_delete" on public.chat_mensagens;
create policy "chat_mensagens_delete" on public.chat_mensagens
  for delete using (
    public.is_active_member()
    and (
      usuario_id = auth.uid()
      or public.is_chat_group_admin(grupo_id)
      or public.is_admin()
    )
  );

-- Habilita Realtime para chat_mensagens
do $$
begin
  alter publication supabase_realtime add table public.chat_mensagens;
exception
  when duplicate_object then null;
end $$;
