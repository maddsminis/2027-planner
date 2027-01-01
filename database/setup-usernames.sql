-- Usernames and friend requests. Run once after setup-sharing.sql. Safe to run again.
-- There is no list of users to browse: you need someone's exact username, and they have to accept.
create table if not exists public.profiles (
  user_id uuid primary key references auth.users (id) on delete cascade,
  username text not null unique check (username ~ '^[a-z0-9][a-z0-9_]{2,19}$'),
  made timestamptz not null default clock_timestamp()
);
create table if not exists public.friend_requests (
  sender uuid not null references auth.users (id) on delete cascade,
  receiver uuid not null references auth.users (id) on delete cascade,
  declined boolean not null default false,
  made timestamptz not null default clock_timestamp(),
  primary key (sender, receiver), check (sender <> receiver)
);
create index if not exists friend_requests_receiver on public.friend_requests (receiver);
alter table public.profiles enable row level security;
alter table public.friend_requests enable row level security;
revoke all on public.profiles, public.friend_requests from anon, public, authenticated;
grant select on public.profiles to authenticated;
drop policy if exists "My username" on public.profiles;
create policy "My username" on public.profiles for select to authenticated using (user_id = (select auth.uid()));

-- friends always see the real username, never a name somebody typed
create or replace function public.link_name() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'links' then select username into new.name from public.profiles where user_id = new.friend;
  else select username into new.name from public.profiles where user_id = new.user_id; end if;
  if new.name is null then raise exception 'pick a username first' using errcode = '42501'; end if;
  return new;
end $$;
drop trigger if exists link_name on public.links;
create trigger link_name before insert or update on public.links for each row execute function public.link_name();
drop trigger if exists link_name on public.link_codes;
create trigger link_name before insert on public.link_codes for each row execute function public.link_name();

-- a username is picked once
create or replace function public.set_username(p_name text) returns text language plpgsql security definer set search_path = '' as $$
declare n text := lower(ltrim(btrim(coalesce(p_name, '')), '@')); mine text;
begin
  if auth.uid() is null then return 'signed_out'; end if;
  select username into mine from public.profiles where user_id = auth.uid();
  if mine is not null then return case when mine = n then 'ok' else 'already' end; end if;
  if n !~ '^[a-z0-9][a-z0-9_]{2,19}$' then return 'bad'; end if;
  if n in ('admin', 'administrator', 'support', 'help', 'planner', 'official', 'moderator', 'system', 'owner', 'staff', 'security', 'everyone', 'nobody', 'you') then return 'taken'; end if;
  insert into public.profiles (user_id, username) values (auth.uid(), n) on conflict do nothing;
  return case when found then 'ok' else 'taken' end;
end $$;

create or replace function public.add_friend(p_name text) returns text language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); o uuid;
begin
  if me is null or not exists (select 1 from public.profiles where user_id = me) then return 'no_username'; end if;
  select user_id into o from public.profiles where username = lower(ltrim(btrim(coalesce(p_name, '')), '@'));
  if o is null then return 'not_found'; end if;
  if o = me then return 'self'; end if;
  if exists (select 1 from public.links where user_id = me and friend = o) then return 'friends'; end if;
  if (select count(*) from public.links where user_id = me) >= 200 then return 'full'; end if;
  -- they already asked me, so we both said yes
  if exists (select 1 from public.friend_requests where sender = o and receiver = me) then
    delete from public.friend_requests where (sender = o and receiver = me) or (sender = me and receiver = o);
    insert into public.links (user_id, friend, name) values (me, o, '-'), (o, me, '-') on conflict do nothing;
    return 'linked';
  end if;
  if (select count(*) from public.friend_requests where sender = me and made > now() - interval '1 day') >= 30
    or (select count(*) from public.friend_requests where sender = me) >= 200 then return 'slow_down'; end if;
  insert into public.friend_requests (sender, receiver) values (me, o) on conflict do nothing;
  return 'sent';
end $$;
-- saying no is quiet: the sender only ever sees "waiting", and can't ask again
create or replace function public.answer_friend(p_from uuid, p_yes boolean) returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.friend_requests where sender = p_from and receiver = auth.uid() and not declined) then return false; end if;
  if not p_yes then update public.friend_requests set declined = true where sender = p_from and receiver = auth.uid(); return true; end if;
  delete from public.friend_requests where (sender = p_from and receiver = auth.uid()) or (sender = auth.uid() and receiver = p_from);
  insert into public.links (user_id, friend, name) values (auth.uid(), p_from, '-'), (p_from, auth.uid(), '-') on conflict do nothing;
  return true;
end $$;
create or replace function public.my_requests() returns table (id uuid, username text, incoming boolean) language sql stable security definer set search_path = '' as $$
  select r.sender, p.username, true from public.friend_requests r join public.profiles p on p.user_id = r.sender where r.receiver = auth.uid() and not r.declined
  union all
  select r.receiver, p.username, false from public.friend_requests r join public.profiles p on p.user_id = r.receiver where r.sender = auth.uid()
  limit 500
$$;
create or replace function public.share_mark() returns text language sql stable security definer set search_path = '' as $$
  select (select count(*)::text || coalesce(max(made)::text, '') from public.links where user_id = auth.uid()) || '/' ||
    (select count(*)::text || coalesce(max(made)::text, '') from public.shares where owner = auth.uid()) || '/' ||
    (select count(*)::text || coalesce(max(made)::text, '') from public.friend_requests where (receiver = auth.uid() and not declined) or sender = auth.uid()) || '/' ||
    (select count(*)::text || coalesce(max(s.made)::text, '') || coalesce(max(e.updated_at)::text, '') from public.shares s join public.entries e on e.user_id = s.owner and e.id = s.id where s.member = auth.uid())
$$;
revoke all on function public.link_name(), public.set_username(text), public.add_friend(text), public.answer_friend(uuid, boolean), public.my_requests(), public.share_mark() from public, anon;
revoke all on function public.link_name() from authenticated;
grant execute on function public.set_username(text), public.add_friend(text), public.answer_friend(uuid, boolean), public.my_requests(), public.share_mark() to authenticated;
