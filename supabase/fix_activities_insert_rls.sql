-- Secure activity access after adding public.activities.user_id.
-- Run in Supabase SQL editor as project owner. Never disable RLS for activities.

begin;

alter table public.activities
	add column if not exists user_id uuid references auth.users(id) on delete set null;

alter table public.activities
	add column if not exists deleted boolean not null default false;

alter table public.activities enable row level security;

-- Remove all existing policies on public.activities (regardless of their names).
do $$
declare
	p record;
begin
	for p in
		select policyname
		from pg_policies
		where schemaname = 'public'
			and tablename = 'activities'
	loop
		execute format('drop policy if exists %I on public.activities', p.policyname);
	end loop;
end $$;

revoke all privileges on table public.activities from anon, authenticated;
grant select, insert on table public.activities to authenticated;
grant update (deleted) on table public.activities to authenticated;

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

commit;

-- Optional verification:
-- select policyname, cmd, roles from pg_policies where schemaname='public' and tablename='activities' order by policyname;
