-- The name people choose to be called, separate from their username. Run once after setup-usernames.sql. Safe to run again.
alter table public.profiles add column if not exists display text check (char_length(display) between 1 and 60);
alter table public.profiles add column if not exists changed timestamptz not null default clock_timestamp();
create or replace function public.set_display(p_name text) returns void language sql security definer set search_path = '' as $$
  update public.profiles set display = nullif(left(btrim(coalesce(p_name, '')), 60), ''), changed = clock_timestamp() where user_id = auth.uid()
$$;
-- names of me, my friends, people who asked me, and people on a plan with me. Nobody else.
create or replace function public.my_names() returns table (username text, display text) language sql stable security definer set search_path = '' as $$
  select p.username, p.display from public.profiles p where p.user_id in (
    select auth.uid()
    union select friend from public.links where user_id = auth.uid()
    union select sender from public.friend_requests where receiver = auth.uid() and not declined
    union select g.member from public.shares s join public.shares g on g.owner = s.owner and g.id = s.id where s.member = auth.uid())
$$;
create or replace function public.names_mark() returns text language sql stable security definer set search_path = '' as $$
  select coalesce(max(p.changed)::text, '') from public.profiles p where p.user_id = auth.uid() or p.user_id in (select friend from public.links where user_id = auth.uid())
$$;
revoke all on function public.set_display(text), public.my_names(), public.names_mark() from public, anon;
grant execute on function public.set_display(text), public.my_names(), public.names_mark() to authenticated;
