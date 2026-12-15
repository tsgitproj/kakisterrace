-- Clubhouse: run this once in Supabase → SQL Editor → New query → Run.
-- Safe to re-run: it only creates what is missing and replaces functions.

-- 1. Who may join. Add your Kakis' emails at the bottom of this file.
create table if not exists public.members (
  email text primary key
);
alter table public.members enable row level security;
-- No policies: members can only be read through is_member() below.

create or replace function public.is_member() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members m
                 where lower(m.email) = lower(coalesce(auth.jwt() ->> 'email', '')));
$$;

-- 2. One row per player. Each player writes only their own row.
create table if not exists public.players (
  id uuid primary key default auth.uid() references auth.users (id) on delete cascade,
  username text not null unique check (char_length(username) between 2 and 16),
  room text unique check (room in ('r1','r2','r3','r4','r5')),
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.players enable row level security;
drop policy if exists players_read on public.players;
create policy players_read on public.players for select to authenticated using (public.is_member());
drop policy if exists players_insert on public.players;
create policy players_insert on public.players for insert to authenticated
  with check (id = auth.uid() and public.is_member());
drop policy if exists players_update on public.players;
create policy players_update on public.players for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid() and public.is_member());

-- 3. The shared house: furniture, group builds and the weekly challenge.
create table if not exists public.house (
  id int primary key default 1 check (id = 1),
  data jsonb not null default '{}'::jsonb,
  version int not null default 0
);
insert into public.house (id) values (1) on conflict do nothing;
alter table public.house enable row level security;
drop policy if exists house_read on public.house;
create policy house_read on public.house for select to authenticated using (public.is_member());
drop policy if exists house_update on public.house;
create policy house_update on public.house for update to authenticated
  using (public.is_member()) with check (public.is_member());

-- 4. The Kakis feed.
create table if not exists public.feed (
  id bigint generated always as identity primary key,
  who uuid not null default auth.uid() references public.players (id) on delete cascade,
  t text not null check (char_length(t) <= 200),
  pts int not null default 0,
  kudos uuid[] not null default '{}',
  at timestamptz not null default now()
);
create index if not exists feed_at on public.feed (at desc);
alter table public.feed enable row level security;
drop policy if exists feed_read on public.feed;
create policy feed_read on public.feed for select to authenticated using (public.is_member());
drop policy if exists feed_insert on public.feed;
create policy feed_insert on public.feed for insert to authenticated
  with check (who = auth.uid() and public.is_member());

-- 5. Anything sent to another player (kudos Bricks, gifted hats, door knocks) lands
--    in their inbox. Their own app picks it up, so nobody writes to anyone else's data.
alter table public.players add column if not exists inbox jsonb not null default '[]'::jsonb;

create or replace function public.send(to_player uuid, item jsonb) returns boolean
language plpgsql security definer set search_path = public as $$
declare k text := item ->> 'kind'; n int;
begin
  if not public.is_member() then raise exception 'not a member'; end if;
  if to_player = auth.uid() then return false; end if;
  if k = 'bricks' then
    if coalesce((item ->> 'n')::int, 0) not between 1 and 15 then return false; end if;
  elsif k = 'hat' then
    if coalesce(item ->> 'hat', '') !~ '^[a-z]{2,16}$' then return false; end if;
  elsif k <> 'knock' then
    return false;
  end if;
  update public.players
     set inbox = inbox || jsonb_build_array(item || jsonb_build_object('from', auth.uid(), 'at', now())),
         updated_at = now()
   where id = to_player;
  get diagnostics n = row_count;
  return n > 0;
end $$;

create or replace function public.give_kudos(feed_id bigint, amt int) returns boolean
language plpgsql security definer set search_path = public as $$
declare author uuid;
begin
  if not public.is_member() then raise exception 'not a member'; end if;
  update public.feed set kudos = array_append(kudos, auth.uid())
   where id = feed_id and who <> auth.uid() and not (auth.uid() = any (kudos))
   returning who into author;
  if author is null then return false; end if;
  update public.players
     set inbox = inbox || jsonb_build_array(jsonb_build_object('kind', 'bricks', 'n', least(greatest(amt, 2), 4),
                                                               'why', 'kudos', 'from', auth.uid(), 'at', now())),
         updated_at = now()
   where id = author;
  return true;
end $$;

create or replace function public.take_inbox() returns jsonb
language plpgsql security definer set search_path = public as $$
declare got jsonb;
begin
  select inbox into got from public.players where id = auth.uid() for update;
  if got is null or got = '[]'::jsonb then return '[]'::jsonb; end if;
  update public.players set inbox = '[]'::jsonb where id = auth.uid();
  return got;
end $$;

drop function if exists public.gift_hat(uuid, text);
drop function if exists public.knock(uuid, int);
drop function if exists public.answer_knocks(int);
drop function if exists public.give_kudos(bigint);
grant execute on function public.is_member, public.send, public.give_kudos, public.take_inbox to authenticated;

-- 6. Let signed-in players use these tables through the app. Row-level security above
--    still decides which rows each player can see or change. Nothing is granted to
--    signed-out visitors.
grant usage on schema public to authenticated;
grant select, insert, update on public.players to authenticated;
grant select, update on public.house to authenticated;
grant select, insert on public.feed to authenticated;
grant usage, select on all sequences in schema public to authenticated;
revoke all on public.members from anon, authenticated;
revoke all on public.players, public.house, public.feed from anon;

-- A harmless ping so the daily GitHub Action keeps the free project from pausing.
create or replace function public.ping() returns int language sql stable as $$ select 1 $$;
grant execute on function public.ping() to anon, authenticated;

-- 7. Live updates.
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin alter publication supabase_realtime add table public.players; exception when duplicate_object then null; end;
    begin alter publication supabase_realtime add table public.house; exception when duplicate_object then null; end;
    begin alter publication supabase_realtime add table public.feed; exception when duplicate_object then null; end;
  end if;
end $$;

-- 8. Your Kakis. Replace these with the 5 real email addresses, then run the file.
insert into public.members (email) values
  ('you@example.com'),
  ('friend1@example.com'),
  ('friend2@example.com'),
  ('friend3@example.com'),
  ('friend4@example.com')
on conflict do nothing;
