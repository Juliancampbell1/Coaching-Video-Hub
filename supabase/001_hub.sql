-- Clip hub storage. Tables sit in a private schema the web cannot reach;
-- the site only ever calls the hub_* functions at the bottom.
create schema cliphub;
revoke all on schema cliphub from public, anon, authenticated;

create table cliphub.members (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 40),
  admin boolean not null default false,
  joined_at timestamptz not null default now(),
  removed_at timestamptz
);
create table cliphub.invites (
  code text primary key check (char_length(code) >= 20),
  made_by uuid references cliphub.members(id) on delete cascade,
  admin boolean not null default false,
  uses_left int not null default 1 check (uses_left >= 0),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '14 days'
);
create index on cliphub.invites (made_by);
create sequence cliphub.seq;
create table cliphub.docs (
  owner uuid not null references cliphub.members(id) on delete cascade,
  kind text not null check (kind in ('clips','creators','concepts')),
  id text not null check (char_length(id) between 1 and 200),
  data jsonb,                       -- null = deleted
  version int not null default 1,
  seq bigint not null default nextval('cliphub.seq'),
  updated_at timestamptz not null default now(),
  primary key (owner, kind, id),
  check (data is null or (jsonb_typeof(data) = 'object' and octet_length(data::text) <= 40000))
);
create index on cliphub.docs (owner, seq);
create table cliphub.shares (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references cliphub.members(id) on delete cascade,
  clip text not null,
  shared_at timestamptz not null default now(),
  taken_down boolean not null default false,
  unique (owner, clip)
);
create table cliphub.reports (
  share uuid not null references cliphub.shares(id) on delete cascade,
  member uuid not null references cliphub.members(id) on delete cascade,
  why text not null default '' check (char_length(why) <= 300),
  at timestamptz not null default now(),
  primary key (share, member)
);
create index on cliphub.reports (member);
alter table cliphub.members enable row level security;
alter table cliphub.invites enable row level security;
alter table cliphub.docs enable row level security;
alter table cliphub.shares enable row level security;
alter table cliphub.reports enable row level security;

-- Who is calling. Anyone without a live membership is stopped here.
create function cliphub.me() returns cliphub.members language plpgsql stable set search_path = '' as $$
declare m cliphub.members;
begin
  select * into m from cliphub.members where id = auth.uid() and removed_at is null;
  if m.id is null then raise exception 'not_a_member' using errcode = '42501'; end if;
  return m;
end $$;
create function cliphub.boss() returns cliphub.members language plpgsql stable set search_path = '' as $$
declare m cliphub.members := cliphub.me();
begin
  if not m.admin then raise exception 'not_allowed' using errcode = '42501'; end if;
  return m;
end $$;

-- What others may see of a clip. Null when it may not be shared:
-- set aside, unlabeled, uncredited, or carrying any personal label.
-- Longer notes and "use it for" are never read here.
create function cliphub.card(p_owner uuid, p_clip text) returns jsonb language sql stable set search_path = '' as $$
  with c as (select data d from cliphub.docs where owner = p_owner and kind = 'clips' and id = p_clip and data is not null),
  l as (select k.data d, coalesce((k.data->>'personal')::boolean, false) or coalesce((p.data->>'personal')::boolean, false) personal
        from c cross join lateral jsonb_array_elements_text(case when jsonb_typeof(c.d->'concepts') = 'array' then c.d->'concepts' else '[]' end) x(id)
        join cliphub.docs k on k.owner = p_owner and k.kind = 'concepts' and k.id = x.id and k.data is not null
        left join cliphub.docs p on p.owner = p_owner and p.kind = 'concepts' and p.id = k.data->>'parent')
  select jsonb_build_object('url', c.d->>'url', 'app', c.d->>'app', 'full', c.d->>'full',
      'creator', w.data->>'name', 'link', coalesce(w.data->>'link', ''),
      'labels', (select jsonb_agg(l.d->>'name') from l), 'take', coalesce(c.d->>'take', ''))
  from c join cliphub.docs w on w.owner = p_owner and w.kind = 'creators' and w.id = c.d->>'creator' and w.data is not null
  where coalesce((c.d->>'aside')::boolean, false) = false
    and exists (select 1 from l) and not exists (select 1 from l where personal)
$$;

/* ---- what the site can call ---- */
create function public.hub_invite_ok(p_code text) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from cliphub.invites where code = p_code and uses_left > 0 and expires_at > now())
$$;
create function public.hub_join(p_code text, p_name text, p_adult boolean) returns jsonb language plpgsql security definer set search_path = '' as $$
declare i cliphub.invites; m cliphub.members;
begin
  if auth.uid() is null then raise exception 'sign_in_first' using errcode = '42501'; end if;
  select * into m from cliphub.members where id = auth.uid();
  if m.removed_at is not null then raise exception 'removed' using errcode = '42501'; end if;
  if m.id is null then
    if p_adult is not true then raise exception 'adults_only' using errcode = '22023'; end if;
    update cliphub.invites set uses_left = uses_left - 1
      where code = p_code and uses_left > 0 and expires_at > now() returning * into i;
    if i.code is null then raise exception 'bad_invite' using errcode = '22023'; end if;
    insert into cliphub.members (id, name, admin) values (auth.uid(), trim(p_name), i.admin) returning * into m;
  end if;
  return jsonb_build_object('name', m.name, 'admin', m.admin);
end $$;

-- Everything of mine that changed after p_since (0 = all), deletions included.
create function public.hub_load(p_since bigint default 0) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m cliphub.members := cliphub.me();
begin
  return jsonb_build_object('me', jsonb_build_object('name', m.name, 'admin', m.admin),
    'seq', coalesce((select max(seq) from cliphub.docs where owner = m.id), 0),
    'docs', coalesce((select jsonb_agg(jsonb_build_object('k', kind, 'id', id, 'd', data, 'v', version) order by seq)
      from cliphub.docs where owner = m.id and seq > p_since and (p_since > 0 or data is not null)), '[]'),
    'shared', coalesce((select jsonb_agg(jsonb_build_object('clip', clip, 'down', taken_down)) from cliphub.shares where owner = m.id), '[]'));
end $$;

-- Save one item. p_if is the version I last saw (0 = new). A mismatch saves nothing and hands back the newer copy.
create function public.hub_save(p_kind text, p_id text, p_data jsonb, p_if int) returns jsonb language plpgsql security definer set search_path = '' as $$
declare m cliphub.members := cliphub.me(); d cliphub.docs;
begin
  perform pg_advisory_xact_lock(hashtextextended('cliphub:' || m.id, 0));
  select * into d from cliphub.docs where owner = m.id and kind = p_kind and id = p_id;
  if coalesce(d.version, 0) <> coalesce(p_if, 0) and not (d.data is null and coalesce(p_if, 0) = 0) then
    return jsonb_build_object('ok', false, 'd', d.data, 'v', coalesce(d.version, 0));
  end if;
  if d.id is null and (select count(*) from cliphub.docs where owner = m.id) >= 10000 then
    raise exception 'hub_full' using errcode = '54000'; end if;
  insert into cliphub.docs as t (owner, kind, id, data) values (m.id, p_kind, p_id, p_data)
    on conflict (owner, kind, id) do update set data = excluded.data, version = t.version + 1, seq = nextval('cliphub.seq'), updated_at = now()
    returning * into d;
  if p_kind = 'clips' and p_data is null then delete from cliphub.shares where owner = m.id and clip = p_id and not taken_down; end if;
  return jsonb_build_object('ok', true, 'v', d.version, 'seq', d.seq);
end $$;

create function public.hub_share(p_clip text, p_on boolean) returns boolean language plpgsql security definer set search_path = '' as $$
declare m cliphub.members := cliphub.me();
begin
  if p_on is not true then delete from cliphub.shares where owner = m.id and clip = p_clip and not taken_down; return false; end if;
  if cliphub.card(m.id, p_clip) is null then raise exception 'cannot_share' using errcode = '22023'; end if;
  if exists (select 1 from cliphub.shares where owner = m.id and clip = p_clip and taken_down) then raise exception 'taken_down' using errcode = '22023'; end if;
  insert into cliphub.shares (owner, clip) values (m.id, p_clip) on conflict do nothing;
  return true;
end $$;
create function public.hub_shelf(p_before timestamptz default null) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m cliphub.members := cliphub.me();
begin
  return coalesce((select jsonb_agg(x.j order by x.shared_at desc) from (
    select s.shared_at, c.card || jsonb_build_object('id', s.id, 'by', o.name, 'mine', s.owner = m.id, 'at', s.shared_at,
      'reported', exists (select 1 from cliphub.reports r where r.share = s.id and r.member = m.id),
      'reports', case when m.admin then (select count(*) from cliphub.reports r where r.share = s.id) end) j
    from cliphub.shares s join cliphub.members o on o.id = s.owner and o.removed_at is null
    cross join lateral (select cliphub.card(s.owner, s.clip) card) c
    where not s.taken_down and c.card is not null and (p_before is null or s.shared_at < p_before)
    order by s.shared_at desc limit 60) x), '[]');
end $$;
create function public.hub_report(p_share uuid, p_why text) returns void language plpgsql security definer set search_path = '' as $$
declare m cliphub.members := cliphub.me();
begin
  insert into cliphub.reports (share, member, why) values (p_share, m.id, left(coalesce(p_why, ''), 300)) on conflict (share, member) do update set why = excluded.why, at = now();
end $$;
create function public.hub_leave() returns void language plpgsql security definer set search_path = '' as $$
declare m cliphub.members := cliphub.me();
begin
  if m.admin then raise exception 'admin_stays' using errcode = '22023'; end if;
  delete from cliphub.members where id = m.id;
end $$;

/* ---- only the person who runs the hub ---- */
create function public.hub_invite() returns text language plpgsql security definer set search_path = '' as $$
declare m cliphub.members := cliphub.boss(); c text := encode(extensions.gen_random_bytes(12), 'hex');
begin insert into cliphub.invites (code, made_by) values (c, m.id); return c; end $$;
create function public.hub_people() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m cliphub.members := cliphub.boss();
begin
  return jsonb_build_object(
    'members', (select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'admin', admin, 'joined', joined_at, 'removed', removed_at is not null) order by joined_at) from cliphub.members),
    'invites', (select count(*) from cliphub.invites where uses_left > 0 and expires_at > now() and not admin),
    'reports', coalesce((select jsonb_agg(jsonb_build_object('share', r.share, 'from', w.name, 'why', r.why, 'at', r.at) order by r.at desc)
      from cliphub.reports r join cliphub.members w on w.id = r.member join cliphub.shares s on s.id = r.share where not s.taken_down), '[]'));
end $$;
create function public.hub_cancel_invites() returns void language plpgsql security definer set search_path = '' as $$
begin perform cliphub.boss(); delete from cliphub.invites where not admin; end $$;
create function public.hub_take_down(p_share uuid) returns void language plpgsql security definer set search_path = '' as $$
begin perform cliphub.boss(); update cliphub.shares set taken_down = true where id = p_share; end $$;
create function public.hub_remove(p_member uuid, p_on boolean) returns void language plpgsql security definer set search_path = '' as $$
begin perform cliphub.boss(); update cliphub.members set removed_at = case when p_on then now() end where id = p_member and not admin; end $$;

-- Lock every function, then open only what each visitor needs.
do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, n.nspname, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'cliphub' or (n.nspname = 'public' and p.proname like 'hub\_%') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.nspname = 'public' then execute format('grant execute on function %s to authenticated', f.sig); end if;
  end loop;
end $$;
grant execute on function public.hub_invite_ok(text) to anon;
