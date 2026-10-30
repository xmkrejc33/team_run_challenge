-- Phase 2: enable owner-checked writes after all app and Edge Function deployments are live.
-- Run in Supabase SQL Editor as project owner.

begin;

alter table public.activities enable row level security;

do $$
declare
  policy_row record;
begin
  for policy_row in
    select policyname
    from pg_policies
    where schemaname = 'public'
      and tablename = 'activities'
  loop
    execute format('drop policy if exists %I on public.activities', policy_row.policyname);
  end loop;
end $$;

create policy "activities authenticated read"
on public.activities
for select
to authenticated
using (true);

create policy "activities insert own"
on public.activities
for insert
to authenticated
with check (auth.uid() is not null and user_id = auth.uid());

create policy "activities update own deleted flag"
on public.activities
for update
to authenticated
using (user_id = auth.uid())
with check (user_id = auth.uid());

revoke all privileges on table public.activities from anon, authenticated;
grant select, insert on table public.activities to authenticated;
grant update (deleted) on table public.activities to authenticated;

commit;

notify pgrst, 'reload schema';
