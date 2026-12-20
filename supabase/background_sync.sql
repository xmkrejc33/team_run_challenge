-- Ukládání běhů na pozadí: spustit JEDNOU na existující databázi.
-- Aplikace na pozadí nepoužívá přihlášení uživatele (obnovovací token je jednorázový
-- a souběh s otevřenou aplikací by ho mohl odhlásit), ale vlastní klíč zařízení.
-- Klíč umí jediné: přidat běhy svému majiteli. Databáze zná jen jeho otisk.

begin;

-- Stejný běh se nesmí uložit dvakrát, ani když ho pošle aplikace i úloha na pozadí.
-- Platí i pro smazané běhy (deleted = true), takže se neobnoví.
create unique index activities_user_run_key on public.activities (user_id, start_time, end_time);

create table public.sync_devices (
  key_hash bytea primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamp with time zone default now() not null,
  last_used_at timestamp with time zone
);
create index sync_devices_user_id_idx on public.sync_devices (user_id);

-- Bez pravidel RLS: k tabulce se dostanou jen funkce níže.
alter table public.sync_devices enable row level security;
revoke all on public.sync_devices from public, anon, authenticated;

-- Přihlášenému uživateli vydá klíč pro jeho telefon.
create function public.register_sync_device()
 returns text
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  -- 244 náhodných bitů z kryptografického generátoru
  device_key text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  if auth.uid() is null then
    raise exception 'Chybí přihlášení.' using errcode = '42501';
  end if;
  insert into public.sync_devices (key_hash, user_id)
  values (sha256(convert_to(device_key, 'UTF8')), auth.uid());
  return device_key;
end;
$function$;

-- Zruší klíč. Stačí znát klíč, aby to šlo i těsně po odhlášení.
create function public.remove_sync_device(device_key text)
 returns void
 language sql
 security definer
 set search_path to ''
as $function$
  delete from public.sync_devices where key_hash = sha256(convert_to(device_key, 'UTF8'));
$function$;

-- Uloží běhy majiteli klíče; už uložené přeskočí.
-- runs = [{"start_time": "…", "end_time": "…", "km": 5.1}, …]
create function public.upload_runs(device_key text, runs jsonb)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  owner_id uuid;
  owner_team text;
  inserted integer;
begin
  update public.sync_devices
  set last_used_at = now()
  where key_hash = sha256(convert_to(device_key, 'UTF8'))
  returning user_id into owner_id;
  if owner_id is null then
    return jsonb_build_object('ok', false, 'error', 'unknown_device');
  end if;

  select nullif(trim(team_name), '') into owner_team
  from public.profiles where user_id = owner_id;
  if owner_team is null then
    return jsonb_build_object('ok', false, 'error', 'no_team');
  end if;

  if jsonb_array_length(runs) > 200 then
    raise exception 'Příliš mnoho běhů najednou.' using errcode = '22023';
  end if;

  insert into public.activities (user_id, team_name, km, start_time, end_time)
  select owner_id, owner_team, round(run.km::numeric, 3), run.start_time, run.end_time
  from jsonb_to_recordset(runs) as run(start_time timestamptz, end_time timestamptz, km double precision)
  where run.km > 0 and run.km <= 1000
    and run.start_time < run.end_time
    and run.end_time <= now() + interval '5 minutes'
  order by run.start_time
  on conflict (user_id, start_time, end_time) do nothing;
  get diagnostics inserted = row_count;

  return jsonb_build_object('ok', true, 'inserted', inserted);
end;
$function$;

revoke execute on function public.register_sync_device() from public, anon, authenticated;
revoke execute on function public.remove_sync_device(text) from public, anon, authenticated;
revoke execute on function public.upload_runs(text, jsonb) from public, anon, authenticated;
grant execute on function public.register_sync_device() to authenticated;
grant execute on function public.remove_sync_device(text) to anon, authenticated;
grant execute on function public.upload_runs(text, jsonb) to anon, authenticated;

commit;
