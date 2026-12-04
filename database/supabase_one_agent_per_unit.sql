-- =====================================================================
--  FixNaija — ONE AGENT, ONE POLLING UNIT
--  Run in: Supabase Dashboard → SQL Editor → New query → paste → Run
--  Needs: supabase_group_agent_drive_setup.sql (run first).
--
--  WHAT THIS DOES
--   The goal is an agent at EVERY polling unit, so:
--   • A polling unit counts as "covered" only when it has a POLLING UNIT
--     AGENT (not a ward/LGA collation agent or a reserve). All the public
--     counts and the admin coverage now use this rule.
--   • New sign-ups (insert only — existing rows are never touched):
--       - a "Polling unit agent" must name a polling unit  → PU_REQUIRED
--       - anyone signed up on a group page must name one   → PU_REQUIRED
--       - a second "Polling unit agent" at a unit that already has one
--         is refused → PU_TAKEN. The website then offers the nearest
--         empty unit, or signs the person up as that unit's reserve.
--     Admins can still edit and move agents freely.
--   • ward_agent_coverage(): now also returns reserves per unit.
--   • group_drive_stats(): pus_covered = units with one of the group's
--     polling unit agents; plus pus_in_wards / empty_pus_in_wards (units
--     in the wards where the group has agents, and how many have nobody).
--   • pu_coverage_summary(): national counts for the public pages.
--   Counts only — no names or numbers ever leave the database.
--
--  ORDER: run this, then push the website. Safe to run more than once.
-- =====================================================================

begin;
set local client_min_messages = warning;

do $$
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'pu_agents' and column_name = 'signup_source') then
    raise exception 'STOP: run database/supabase_group_agent_drive_setup.sql first.';
  end if;
end $$;

create index if not exists pu_agents_role_unit_idx on public.pu_agents (delimitation, role) where status <> 'declined';

-- ---------- 1 · rules for NEW sign-ups ----------------------------------------
create or replace function public.pu_agents_unit_rules()
returns trigger
language plpgsql
security definer            -- must see existing agents, which the public cannot read
set search_path = public
as $$
begin
  if new.delimitation is null and (new.role = 'Polling unit agent' or new.signup_source = 'group_page') then
    raise exception 'PU_REQUIRED'
      using errcode = '23514', detail = 'Choose the polling unit this agent will cover.';
  end if;
  if new.role = 'Polling unit agent' and new.status <> 'declined' then
    -- two sign-ups for the same unit at the same moment: make one wait for the other
    perform pg_advisory_xact_lock(hashtext('pu_agent:' || new.delimitation));
    if exists (select 1 from public.pu_agents a
               where a.delimitation = new.delimitation
                 and a.role = 'Polling unit agent' and a.status <> 'declined') then
      raise exception 'PU_TAKEN'
        using errcode = '23505',
              detail  = 'This polling unit already has an agent. Sign up as its reserve, or choose an empty polling unit.';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.pu_agents_unit_rules() from public;

-- fires after pu_agents_one_per_phone (names run in alphabetical order),
-- so a repeated phone number still gets DUPLICATE_PHONE first
drop trigger if exists pu_agents_one_per_unit on public.pu_agents;
create trigger pu_agents_one_per_unit
  before insert on public.pu_agents
  for each row execute function public.pu_agents_unit_rules();

-- ---------- 2 · one ward's units: agents (= polling unit agents) + reserves ----
drop function if exists public.ward_agent_coverage(text, text, text, text);
create function public.ward_agent_coverage(
  p_state text, p_lga text, p_ward text, p_group text default null
)
returns table (polling_unit text, delimitation text, agents bigint, group_agents bigint, reserves bigint)
language sql
stable
security definer
set search_path = public
as $$
  select * from (
    select p.polling_unit::text, p.delimitation::text,
           count(a.id) filter (where a.role = 'Polling unit agent')::bigint,
           count(a.id) filter (where a.role = 'Polling unit agent' and p_group is not null and a.group_name = p_group)::bigint,
           count(a.id) filter (where a.role <> 'Polling unit agent')::bigint
    from public.polling_units p
    left join public.pu_agents a
           on a.delimitation = p.delimitation::text and a.status <> 'declined'
    where p.state = p_state and p.lga = p_lga and p.ward = p_ward
    group by p.polling_unit, p.delimitation
  ) pus
  union all
  select null, null,
         count(*)::bigint,
         count(*) filter (where p_group is not null and a.group_name = p_group)::bigint,
         0::bigint
  from public.pu_agents a
  where a.status <> 'declined' and a.delimitation is null
    and a.state = p_state and a.lga = p_lga and a.ward = p_ward
  having count(*) > 0
  order by 2 nulls last;
$$;
revoke all on function public.ward_agent_coverage(text, text, text, text) from public;
grant execute on function public.ward_agent_coverage(text, text, text, text) to anon, authenticated;

-- ---------- 3 · per-group totals ------------------------------------------------
drop function if exists public.group_drive_stats();
create function public.group_drive_stats()
returns table (
  group_name         text,
  label              text,
  sort_order         integer,
  members            bigint,
  agents             bigint,
  agents_7_days      bigint,
  pus_covered        bigint,
  wards_covered      bigint,
  lgas_covered       bigint,
  states_covered     bigint,
  recruiters         bigint,
  pus_in_wards       bigint,
  empty_pus_in_wards bigint
)
language sql
stable
security definer
set search_path = public
as $$
  with g as (
    select o.value as grp, coalesce(nullif(trim(o.label), ''), o.value) as label, o.sort_order
    from public.form_options o
    where o.field = 'group_name' and o.active and o.value <> 'New Registration'
  ), m as (
    select r.group_name as grp, count(*)::bigint as n
    from public.registrations r
    where r.group_name in (select grp from g)
    group by 1
  ), act as (
    select * from public.pu_agents x where x.status <> 'declined'
  ), a as (
    select x.group_name as grp,
           count(*)::bigint as n,
           count(*) filter (where x.created_at > now() - interval '7 days')::bigint as n7,
           count(distinct x.delimitation) filter (where x.role = 'Polling unit agent')::bigint as pus,
           count(distinct concat_ws('|', upper(x.state), upper(x.lga), upper(x.ward))) filter (where x.ward is not null)::bigint as wards,
           count(distinct concat_ws('|', upper(x.state), upper(x.lga)))::bigint as lgas,
           count(distinct upper(x.state))::bigint as states,
           count(distinct public.phone_key(x.recruited_by_phone)) filter (where x.recruited_by_phone is not null)::bigint as recs
    from act x
    where x.group_name in (select grp from g)
    group by 1
  ), gw as (                                   -- the wards each group works in
    select distinct x.group_name as grp, x.state, x.lga, x.ward
    from act x
    where x.ward is not null and x.group_name in (select grp from g)
  ), cov as (                                  -- units with a polling unit agent (any group)
    select distinct x.delimitation from act x
    where x.role = 'Polling unit agent' and x.delimitation is not null
  ), w as (
    select gw.grp,
           count(*)::bigint as total,
           count(*) filter (where cov.delimitation is null)::bigint as empty
    from gw
    join public.polling_units p on p.state = gw.state and p.lga = gw.lga and p.ward = gw.ward
    left join cov on cov.delimitation = p.delimitation::text
    group by gw.grp
  )
  select g.grp, g.label, g.sort_order,
         coalesce(m.n, 0), coalesce(a.n, 0), coalesce(a.n7, 0), coalesce(a.pus, 0),
         coalesce(a.wards, 0), coalesce(a.lgas, 0), coalesce(a.states, 0), coalesce(a.recs, 0),
         coalesce(w.total, 0), coalesce(w.empty, 0)
  from g
  left join m on m.grp = g.grp
  left join a on a.grp = g.grp
  left join w on w.grp = g.grp
  order by coalesce(m.n, 0) desc, coalesce(a.n, 0) desc, g.label;
$$;
revoke all on function public.group_drive_stats() from public;
grant execute on function public.group_drive_stats() to anon, authenticated;

-- ---------- 4 · national counts for the public pages ---------------------------
create or replace function public.pu_coverage_summary()
returns table (total_pus bigint, covered_pus bigint, pu_agents bigint, other_agents bigint,
               agents_without_pu bigint, doubled_up bigint)
language sql
stable
security definer
set search_path = public
as $$
  select (select count(*) from public.polling_units)::bigint,
         count(distinct x.delimitation) filter (where x.role = 'Polling unit agent')::bigint,
         count(*) filter (where x.role = 'Polling unit agent')::bigint,
         count(*) filter (where x.role <> 'Polling unit agent')::bigint,
         count(*) filter (where x.delimitation is null)::bigint,
         (count(*) filter (where x.role = 'Polling unit agent' and x.delimitation is not null)
          - count(distinct x.delimitation) filter (where x.role = 'Polling unit agent'))::bigint
  from public.pu_agents x
  where x.status <> 'declined';
$$;
revoke all on function public.pu_coverage_summary() from public;
grant execute on function public.pu_coverage_summary() to anon, authenticated;

-- ---------- 5 · admin coverage by state: same rule ------------------------------
create or replace function public.pu_coverage()
returns table (state text, total_pus bigint, covered_pus bigint, agents bigint)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'admins only' using errcode = '42501';
  end if;
  return query
    with t as (
      select p.state::text as st, count(*)::bigint as total from public.polling_units p group by p.state
    ), c as (
      select p.state::text as st, count(distinct p.delimitation)::bigint as covered
      from public.polling_units p
      join public.pu_agents a on a.delimitation = p.delimitation
                             and a.status <> 'declined' and a.role = 'Polling unit agent'
      group by p.state
    ), g as (
      select upper(trim(a.state)) as st, count(*)::bigint as n
      from public.pu_agents a where a.status <> 'declined' group by 1
    )
    select t.st, t.total, coalesce(c.covered, 0), coalesce(g.n, 0)
    from t left join c on c.st = t.st left join g on g.st = upper(trim(t.st))
    order by t.st;
end;
$$;
revoke all on function public.pu_coverage() from public, anon;
grant execute on function public.pu_coverage() to authenticated;

commit;

notify pgrst, 'reload schema';

-- =====================================================================
--  CHECK
--   select * from public.pu_coverage_summary();
--   select group_name, members, agents, pus_covered, pus_in_wards, empty_pus_in_wards
--   from public.group_drive_stats() limit 10;
--
--  Units with more than one polling unit agent (to move the extras):
--   select delimitation, count(*) from public.pu_agents
--   where role = 'Polling unit agent' and status <> 'declined' and delimitation is not null
--   group by 1 having count(*) > 1 order by 2 desc;
--
--  UNDO the sign-up rules only (keeps everything else):
--   drop trigger if exists pu_agents_one_per_unit on public.pu_agents;
-- =====================================================================
