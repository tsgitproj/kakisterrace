-- Clubhouse: run this once in Supabase → SQL Editor → New query → Run.
-- Safe to re-run: it only creates what is missing and replaces functions.

-- 1. Who may play. Filled in automatically when someone joins with the club password (section 7).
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

-- 7. The club password. New Kakis enter it once when they create their account.
--    Only a fingerprint (hash) of it is stored. Set or change it at the bottom of this file.
create table if not exists public.club_secret (
  id int primary key default 1 check (id = 1),
  code_hash text not null
);
alter table public.club_secret enable row level security;
revoke all on public.club_secret from anon, authenticated;

create or replace function public.check_club(code text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.club_secret
                 where code_hash = encode(sha256(convert_to(coalesce(code, ''), 'UTF8')), 'hex'));
$$;

create or replace function public.join_club(code text) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or coalesce(auth.jwt() ->> 'email', '') = '' or not public.check_club(code) then
    return false;
  end if;
  insert into public.members (email) values (lower(auth.jwt() ->> 'email')) on conflict do nothing;
  return true;
end $$;
grant execute on function public.check_club(text) to anon, authenticated;
grant execute on function public.join_club(text) to authenticated;

-- 8. Apple Health sync. Each Kaki makes a personal sync code in the app; their iPhone
--    Shortcut sends steps and workouts with it. Only a hash of the code is stored.
create table if not exists public.sync_tokens (
  player_id uuid primary key references public.players (id) on delete cascade,
  token_hash text not null unique,
  created_at timestamptz not null default now(),
  last_sync timestamptz
);
alter table public.sync_tokens enable row level security;
revoke all on public.sync_tokens from anon, authenticated;

create or replace function public.new_sync_token() returns text
language plpgsql security definer set search_path = public as $$
declare t text := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
begin
  if not exists (select 1 from public.players where id = auth.uid()) then raise exception 'move in first'; end if;
  insert into public.sync_tokens (player_id, token_hash)
  values (auth.uid(), encode(sha256(convert_to(t, 'UTF8')), 'hex'))
  on conflict (player_id) do update set token_hash = excluded.token_hash, created_at = now();
  return t;
end $$;

-- Called by the iPhone Shortcut. Lenient about formats, because Shortcuts sends text.
create or replace function public.health_sync(token text, steps text default null, workouts text default null) returns text
language plpgsql security definer set search_path = public as $$
declare pid uuid; n numeric;
begin
  select player_id into pid from public.sync_tokens
   where token_hash = encode(sha256(convert_to(coalesce(token, ''), 'UTF8')), 'hex');
  if pid is null then return 'Unknown sync code. Set up the iPhone sync again in the Clubhouse.'; end if;
  begin n := round(nullif(regexp_replace(split_part(coalesce(steps, ''), '.', 1), '[^0-9]', '', 'g'), '')::numeric);
  exception when others then n := null; end;
  if n is not null and (n < 0 or n > 200000) then n := null; end if;
  update public.players
     set inbox = inbox || jsonb_build_array(jsonb_build_object('kind', 'health', 'steps', n,
                   'workouts', left(coalesce(workouts, ''), 4000), 'at', now())),
         updated_at = now()
   where id = pid;
  update public.sync_tokens set last_sync = now() where player_id = pid;
  return 'Synced to the Clubhouse' || coalesce(': ' || n || ' steps', '');
end $$;
grant execute on function public.new_sync_token() to authenticated;
grant execute on function public.health_sync(text, text, text) to anon, authenticated;

-- 9. Live updates.
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin alter publication supabase_realtime add table public.players; exception when duplicate_object then null; end;
    begin alter publication supabase_realtime add table public.house; exception when duplicate_object then null; end;
    begin alter publication supabase_realtime add table public.feed; exception when duplicate_object then null; end;
  end if;
end $$;

-- 10. Set the club password: replace CHANGE-ME below with the password you'll share
--     with the Kakis, then run. Left as CHANGE-ME, this does nothing, so re-running the
--     file later never resets your password. Don't commit your real password to GitHub.
insert into public.club_secret (id, code_hash)
select 1, encode(sha256(convert_to(p, 'UTF8')), 'hex') from (values ('CHANGE-ME')) as v(p)
where p <> 'CHANGE-ME'
on conflict (id) do update set code_hash = excluded.code_hash;
