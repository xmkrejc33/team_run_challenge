-- Add stable owners to activity rows and backfill only unambiguous legacy records.
-- Phase 1: run in Supabase SQL Editor before deploying the owner-aware app/Edge Function.
-- Run secure_activities_user_id.sql only after both deployments are live.

begin;

alter table public.activities
  add column if not exists user_id uuid references auth.users(id) on delete set null;

alter table public.activities
  add column if not exists deleted boolean not null default false;

create index if not exists activities_user_id_idx on public.activities (user_id);

-- Backfill only when runner name + team identify exactly one profile.
with unambiguous_owners as (
  select
    a.id,
    min(p.user_id::text)::uuid as user_id
  from public.activities as a
  join public.profiles as p
    on lower(trim(coalesce(p.runner_name, ''))) = lower(trim(a.runner_name))
   and lower(trim(coalesce(p.team_name, ''))) = lower(trim(a.team_name))
  where a.user_id is null
  group by a.id
  having count(distinct p.user_id) = 1
)
update public.activities as a
set user_id = owners.user_id
from unambiguous_owners as owners
where a.id = owners.id;

-- Show how many legacy records remain for manual ownership review.
do $$
declare
  ambiguous_count bigint;
  unmatched_count bigint;
begin
  with candidate_counts as (
    select a.id, count(distinct p.user_id) as profile_count
    from public.activities as a
    left join public.profiles as p
      on lower(trim(coalesce(p.runner_name, ''))) = lower(trim(a.runner_name))
     and lower(trim(coalesce(p.team_name, ''))) = lower(trim(a.team_name))
    where a.user_id is null
    group by a.id
  )
  select
    count(*) filter (where profile_count > 1),
    count(*) filter (where profile_count = 0)
  into ambiguous_count, unmatched_count
  from candidate_counts;

  raise notice 'Activities still without owner: ambiguous matches=%, no matching profile=%',
    ambiguous_count, unmatched_count;
end $$;

commit;

notify pgrst, 'reload schema';
