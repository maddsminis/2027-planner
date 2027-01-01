-- 2027 Planner: one private row per saved thing. Run once in the Supabase SQL editor. Safe to run again.
create table if not exists public.entries (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  id text not null check (id ~ '^[A-Za-z0-9_.:-]{1,200}$'),
  data jsonb not null check (jsonb_typeof(data) = 'object' and octet_length(data::text) < 262144),
  updated_at timestamptz not null default now(),
  primary key (user_id, id)
);
alter table public.entries enable row level security;
alter table public.entries force row level security;
revoke all on public.entries from anon, public;
grant select, insert, update, delete on public.entries to authenticated;
drop policy if exists "Only the owner" on public.entries;
create policy "Only the owner" on public.entries for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- stop one account from filling the free database
create or replace function public.entries_limit() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.updated_at := clock_timestamp();
  if tg_op = 'INSERT' and (select count(*) from public.entries e where e.user_id = new.user_id) >= 20000 then
    raise exception 'planner is full' using errcode = '53100';
  end if;
  return new;
end $$;
revoke all on function public.entries_limit() from public, anon, authenticated;
drop trigger if exists entries_limit on public.entries;
create trigger entries_limit before insert or update on public.entries for each row execute function public.entries_limit();

create or replace function public.jmerge(a jsonb, b jsonb) returns jsonb language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(a) = 'object' and jsonb_typeof(b) = 'object' then
    a || coalesce((select jsonb_object_agg(k, case when a ? k then public.jmerge(a -> k, v) else v end) from jsonb_each(b) as t(k, v)), '{}'::jsonb)
  else b end
$$;

-- change part of a saved thing; answers false if it was deleted
create or replace function public.merge_entry(p_id text, p_patch jsonb) returns boolean language plpgsql security invoker set search_path = '' as $$
begin
  update public.entries set data = public.jmerge(data, p_patch) where user_id = auth.uid() and id = p_id;
  return found;
end $$;
-- a cheap way for a phone or computer to ask "did anything change?"
create or replace function public.entries_mark() returns text language sql stable security invoker set search_path = '' as $$
  select count(*)::text || '/' || coalesce(max(updated_at)::text, '') from public.entries where user_id = auth.uid()
$$;
-- lets people delete their own account
create or replace function public.delete_me() returns void language sql security definer set search_path = '' as $$
  delete from auth.users where id = auth.uid()
$$;
revoke all on function public.merge_entry(text, jsonb), public.entries_mark(), public.delete_me(), public.jmerge(jsonb, jsonb) from public, anon;
grant execute on function public.merge_entry(text, jsonb), public.entries_mark(), public.delete_me(), public.jmerge(jsonb, jsonb) to authenticated;
