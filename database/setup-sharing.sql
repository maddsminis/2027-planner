-- Linking two accounts and sharing single trips or plans. Run once after setup.sql. Safe to run again.
-- Nobody can read another person's planner: only things that were shared, only between linked people.
create table if not exists public.links (
  user_id uuid not null references auth.users (id) on delete cascade,
  friend uuid not null references auth.users (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 60),
  made timestamptz not null default clock_timestamp(),
  primary key (user_id, friend), check (user_id <> friend)
);
create table if not exists public.link_codes (
  code text primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 60),
  expires timestamptz not null
);
create table if not exists public.shares (
  owner uuid not null,
  id text not null,
  member uuid not null references auth.users (id) on delete cascade,
  made timestamptz not null default clock_timestamp(),
  primary key (member, owner, id),
  foreign key (owner, id) references public.entries (user_id, id) on delete cascade
);
create index if not exists shares_owner on public.shares (owner, id);
create index if not exists links_friend on public.links (friend);
alter table public.links enable row level security;
alter table public.link_codes enable row level security;
alter table public.shares enable row level security;
revoke all on public.links, public.link_codes, public.shares from anon, public, authenticated;
grant select on public.links, public.shares to authenticated;
drop policy if exists "My links" on public.links;
create policy "My links" on public.links for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists "What I shared" on public.shares;
create policy "What I shared" on public.shares for select to authenticated using (owner = (select auth.uid()));

create or replace function public.clean_name(n text) returns text language sql immutable set search_path = '' as $$
  select coalesce(nullif(left(btrim(n), 60), ''), 'A friend')
$$;
-- a one-time code, good for 7 days, that the person sends to someone themselves
create or replace function public.make_link(p_name text) returns text language plpgsql security definer set search_path = '' as $$
declare c text;
begin
  if auth.uid() is null then raise exception 'sign in first' using errcode = '42501'; end if;
  delete from public.link_codes where expires < now();
  if (select count(*) from public.link_codes where user_id = auth.uid()) >= 50 then delete from public.link_codes where user_id = auth.uid(); end if;
  c := upper(translate(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12), '01', 'XY'));
  insert into public.link_codes values (c, auth.uid(), public.clean_name(p_name), now() + interval '7 days');
  return c;
end $$;
create or replace function public.peek_link(p_code text) returns text language sql stable security definer set search_path = '' as $$
  select name from public.link_codes where code = upper(btrim(p_code)) and expires > now() and user_id <> auth.uid()
$$;
create or replace function public.use_link(p_code text, p_name text) returns boolean language plpgsql security definer set search_path = '' as $$
declare r public.link_codes;
begin
  if auth.uid() is null then return false; end if;
  delete from public.link_codes where code = upper(btrim(p_code)) and expires > now() and user_id <> auth.uid() returning * into r;
  if r.code is null then return false; end if;
  if (select count(*) from public.links where user_id in (auth.uid(), r.user_id)) >= 200 then return false; end if;
  insert into public.links (user_id, friend, name) values (auth.uid(), r.user_id, r.name), (r.user_id, auth.uid(), public.clean_name(p_name))
    on conflict (user_id, friend) do update set name = excluded.name, made = clock_timestamp();
  return true;
end $$;
create or replace function public.unlink(p_friend uuid) returns void language sql security definer set search_path = '' as $$
  delete from public.shares where (owner = auth.uid() and member = p_friend) or (owner = p_friend and member = auth.uid());
  delete from public.links where (user_id = auth.uid() and friend = p_friend) or (user_id = p_friend and friend = auth.uid());
$$;
-- only my own trips and plans, and only with someone I'm linked to
create or replace function public.share_entry(p_id text, p_member uuid, p_on boolean) returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not p_on then delete from public.shares where owner = auth.uid() and id = p_id and member = p_member; return true; end if;
  if char_length(p_id) > 120
    or not exists (select 1 from public.links l where l.user_id = auth.uid() and l.friend = p_member)
    or not exists (select 1 from public.entries e where e.user_id = auth.uid() and e.id = p_id and e.data ->> 'k' in ('trip', 'ev')) then return false; end if;
  insert into public.shares (owner, id, member) values (auth.uid(), p_id, p_member) on conflict do nothing;
  return true;
end $$;
-- what a shared trip or plan may contain, checked in both directions
create or replace function public.share_ok(k text, v jsonb) returns boolean language sql immutable set search_path = '' as $$
  select case
    when k in ('t', 'book', 'note') then jsonb_typeof(v) = 'string' and char_length(v #>> '{}') <= 10000
    when k in ('d', 'end', 'until') then jsonb_typeof(v) = 'string' and v #>> '{}' ~ '^(20\d\d-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01]))?$'
    when k in ('time', 'to') then jsonb_typeof(v) = 'string' and v #>> '{}' ~ '^([01]\d:[0-5]\d|2[0-3]:[0-5]\d)?$'
    when k = 'rep' then v #>> '{}' in ('', 'day', 'week', 'month', 'year')
    when k = 'it' then jsonb_typeof(v) = 'object' and not exists (select 1 from jsonb_each(case when jsonb_typeof(v) = 'object' then v else '{}' end) as x(a, b) where a !~ '^20\d\d-\d\d-\d\d$' or jsonb_typeof(b) <> 'string' or char_length(b #>> '{}') > 5000)
    when k = 'bring' then jsonb_typeof(v) = 'object' and not exists (select 1 from jsonb_each(case when jsonb_typeof(v) = 'object' then v else '{}' end) as x(a, b) where a !~ '^b[a-z0-9]{4,24}$' or jsonb_typeof(b) <> 'object'
      or exists (select 1 from jsonb_each(case when jsonb_typeof(b) = 'object' then b else '{}' end) as y(c, d) where c not in ('t', 'who') or jsonb_typeof(d) <> 'string' or char_length(d #>> '{}') > 200))
    when k = 'c' then jsonb_typeof(v) = 'number'
    when k = 'k' then v #>> '{}' in ('trip', 'ev')
    else false end
$$;
-- budget, savings and packing list stay private to each person
drop function if exists public.shared_with_me();
create function public.shared_with_me() returns table (owner uuid, id text, name text, data jsonb, people text[]) language sql stable security definer set search_path = '' as $$
  select s.owner, s.id, l.name, (select jsonb_object_agg(x.k, x.v) from jsonb_each(e.data) as x(k, v) where public.share_ok(x.k, x.v)),
    array(select o.name from public.shares g join public.links o on o.user_id = g.owner and o.friend = g.member where g.owner = s.owner and g.id = s.id and g.member <> s.member order by g.made)
  from public.shares s join public.links l on l.user_id = s.member and l.friend = s.owner
  join public.entries e on e.user_id = s.owner and e.id = s.id
  where s.member = auth.uid() and e.data ->> 'k' in ('trip', 'ev') order by s.owner, s.id limit 2000
$$;
create or replace function public.merge_shared(p_owner uuid, p_id text, p_patch jsonb) returns boolean language plpgsql security definer set search_path = '' as $$
declare p jsonb;
begin
  if jsonb_typeof(p_patch) <> 'object' or not exists (select 1 from public.shares s join public.links l on l.user_id = s.member and l.friend = s.owner
    where s.owner = p_owner and s.id = p_id and s.member = auth.uid()) then return false; end if;
  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb) into p from jsonb_each(p_patch) as x(k, v)
    where k not in ('k', 'c') and public.share_ok(k, v);
  update public.entries set data = public.jmerge(data, p) where user_id = p_owner and id = p_id;
  return found;
end $$;
create or replace function public.leave_shared(p_owner uuid, p_id text) returns void language sql security definer set search_path = '' as $$
  delete from public.shares where owner = p_owner and id = p_id and member = auth.uid()
$$;
create or replace function public.share_mark() returns text language sql stable security definer set search_path = '' as $$
  select (select count(*)::text || coalesce(max(made)::text, '') from public.links where user_id = auth.uid()) || '/' ||
    (select count(*)::text || coalesce(max(made)::text, '') from public.shares where owner = auth.uid()) || '/' ||
    (select count(*)::text || coalesce(max(s.made)::text, '') || coalesce(max(e.updated_at)::text, '') from public.shares s join public.entries e on e.user_id = s.owner and e.id = s.id where s.member = auth.uid())
$$;
revoke all on function public.clean_name(text), public.share_ok(text, jsonb), public.make_link(text), public.peek_link(text), public.use_link(text, text), public.unlink(uuid), public.share_entry(text, uuid, boolean), public.shared_with_me(), public.merge_shared(uuid, text, jsonb), public.leave_shared(uuid, text), public.share_mark() from public, anon;
grant execute on function public.make_link(text), public.peek_link(text), public.use_link(text, text), public.unlink(uuid), public.share_entry(text, uuid, boolean), public.shared_with_me(), public.merge_shared(uuid, text, jsonb), public.leave_shared(uuid, text), public.share_mark() to authenticated;
