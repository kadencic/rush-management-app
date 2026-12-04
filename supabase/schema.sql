-- SigEp Rush: Supabase setup
-- Run this once in your Supabase project: Dashboard → SQL Editor → New query → paste → Run.
-- Before running, change the rush chair's code at the bottom of this file.

create extension if not exists pgcrypto with schema extensions;

-- 1. Tables ---------------------------------------------------------------

-- Everything the app tracks (rooms, brothers, roles, PNMs, moves, floor scores,
-- interviews) is one row per item. "kind" says what the row is; "data" holds it.
create table if not exists public.rush_records (
  kind        text not null check (kind in ('room','brother','post','pnm','event','floor','interview')),
  id          text not null,
  data        jsonb not null,
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid(),
  primary key (kind, id)
);

-- Role codes, stored only as bcrypt hashes. Nobody can read this table directly.
create table if not exists public.rush_codes (
  role        text primary key check (role in ('front','kitchen','living','door','master','interview','war','rush')),
  code_hash   text not null,
  updated_at  timestamptz not null default now()
);

-- Which signed-in device has which role. Access lasts 24 hours per sign-in.
create table if not exists public.rush_members (
  uid           uuid primary key references auth.users(id) on delete cascade,
  role          text not null references public.rush_codes(role) on delete cascade,
  signed_in_at  timestamptz not null default now()
);

alter table public.rush_records enable row level security;
alter table public.rush_codes   enable row level security;
alter table public.rush_members enable row level security;

revoke all on public.rush_codes, public.rush_members from anon, authenticated;
revoke all on public.rush_records from anon;
grant select, insert, update, delete on public.rush_records to authenticated;

-- 2. Functions ------------------------------------------------------------

-- Same rule as the app: ignore case and spacing, so "Front Door" = "front_door".
create or replace function public.rush_norm(p text)
returns text language sql immutable as $$
  select lower(regexp_replace(btrim(coalesce(p, '')), '[\s-]+', '_', 'g'))
$$;

-- The role of the device making the request, or null if it hasn't signed in.
create or replace function public.rush_role()
returns text language sql stable security definer set search_path = public as $$
  select role from public.rush_members
  where uid = auth.uid() and signed_in_at > now() - interval '24 hours'
$$;

-- Check a role code. Returns the role, or null if the code is wrong.
create or replace function public.rush_sign_in(p_code text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare r text;
begin
  if auth.uid() is null then return null; end if;
  select role into r from public.rush_codes
  where code_hash = crypt(public.rush_norm(p_code), code_hash)
  limit 1;
  if r is null then
    perform pg_sleep(0.5);  -- slows down guessing
    return null;
  end if;
  insert into public.rush_members (uid, role, signed_in_at) values (auth.uid(), r, now())
  on conflict (uid) do update set role = excluded.role, signed_in_at = now();
  return r;
end $$;

create or replace function public.rush_sign_out()
returns void language sql security definer set search_path = public as $$
  delete from public.rush_members where uid = auth.uid()
$$;

-- Rush chair only: set new codes, e.g. {"front": "DOOR-4821"}.
-- Anyone signed in with an old code for that role is signed out.
create or replace function public.rush_set_codes(p_codes jsonb)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare k text; v text;
begin
  if public.rush_role() is distinct from 'rush' then
    raise exception 'Only the rush chair can change codes' using errcode = '42501';
  end if;
  for k, v in select key, value from jsonb_each_text(p_codes) loop
    if k not in ('front','kitchen','living','door','master','interview','war','rush') then
      raise exception 'Unknown role: %', k;
    end if;
    if length(public.rush_norm(v)) < 4 then
      raise exception 'Codes need at least 4 characters';
    end if;
    if exists (select 1 from public.rush_codes
               where role <> k and code_hash = crypt(public.rush_norm(v), code_hash)) then
      raise exception 'Each role needs its own code';
    end if;
    insert into public.rush_codes (role, code_hash, updated_at)
    values (k, crypt(public.rush_norm(v), gen_salt('bf')), now())
    on conflict (role) do update set code_hash = excluded.code_hash, updated_at = now();
    delete from public.rush_members where role = k and uid <> auth.uid();
  end loop;
end $$;

revoke all on function public.rush_role(), public.rush_sign_in(text), public.rush_sign_out(),
  public.rush_set_codes(jsonb) from public, anon;
grant execute on function public.rush_role(), public.rush_sign_in(text), public.rush_sign_out(),
  public.rush_set_codes(jsonb) to authenticated;

-- Stamp each change, and only let the rush chair (or the front door) record bid decisions.
create or replace function public.rush_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  r text := public.rush_role();
  old_s text;
  new_s text;
begin
  new.updated_at := now();
  new.updated_by := auth.uid();
  if new.kind = 'pnm' then
    old_s := case when tg_op = 'UPDATE' then coalesce(old.data->>'status', 'active') else 'active' end;
    new_s := coalesce(new.data->>'status', 'active');
    if old_s is distinct from new_s
       and (old_s in ('accepted','held','declined') or new_s in ('accepted','held','declined'))
       and coalesce(r, '') not in ('rush', 'front') then
      raise exception 'Only the rush chair can record bid decisions' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists rush_guard on public.rush_records;
create trigger rush_guard before insert or update on public.rush_records
  for each row execute function public.rush_guard();

-- 3. Row-level security -----------------------------------------------------
-- Only devices signed in with a role code can see or change anything.

drop policy if exists "signed-in brothers read"   on public.rush_records;
drop policy if exists "signed-in brothers add"    on public.rush_records;
drop policy if exists "signed-in brothers change" on public.rush_records;
drop policy if exists "leads remove"              on public.rush_records;

create policy "signed-in brothers read" on public.rush_records
  for select to authenticated using (public.rush_role() is not null);
create policy "signed-in brothers add" on public.rush_records
  for insert to authenticated with check (public.rush_role() is not null);
create policy "signed-in brothers change" on public.rush_records
  for update to authenticated using (public.rush_role() is not null)
  with check (public.rush_role() is not null);
create policy "leads remove" on public.rush_records
  for delete to authenticated using (public.rush_role() in ('rush', 'war'));

-- 4. Live updates ---------------------------------------------------------

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'rush_records') then
    alter publication supabase_realtime add table public.rush_records;
  end if;
end $$;

-- 5. The rush chair's code ---------------------------------------------------
-- CHANGE 'CHANGE-ME' to your own code before running. Set every other role's
-- code inside the app, in Setup → Role codes.

insert into public.rush_codes (role, code_hash)
values ('rush', extensions.crypt(public.rush_norm('CHANGE-ME'), extensions.gen_salt('bf')))
on conflict (role) do update set code_hash = excluded.code_hash, updated_at = now();
