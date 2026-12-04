-- =====================================================================
--  FixNaija — GROUP AGENT DRIVE: group pages that recruit polling unit agents
--  Run in: Supabase Dashboard → SQL Editor → New query → paste → Run
--  Needs: supabase_pu_agents_setup.sql (pu_agents),
--         supabase_agent_groups_setup.sql (pu_agents.group_name) and
--         supabase_form_options_setup.sql (the list of groups).
--
--  WHAT THIS DOES
--   • Every group on the registration form gets its own page,
--       https://www.fixnaijamovement.com.ng/groups/<group-name>
--     where a person working for that group in their own area (a
--     "recruiter") can sign up OTHER people as polling unit agents for
--     their ward and polling units.
--   • Adds three columns to pu_agents, so admins can see who recruited
--     each agent and follow up:
--        recruited_by_name, recruited_by_phone, signup_source
--     signup_source is 'self' (the agent signed up on protect-the-vote)
--     or 'group_page' (a recruiter signed them up). Old agents stay empty.
--   • group_drive_stats(): COUNTS ONLY, for the public /groups page —
--     per group: members registered, agents, polling units / wards /
--     LGAs / states covered, and how many recruiters are active.
--     No names, phone numbers or any row of data ever leave the database.
--   • ward_agent_coverage(state, lga, ward, group): COUNTS ONLY, for the
--     group page — for each polling unit in ONE ward, how many agents it
--     has (all groups) and how many from this group. This is how a
--     recruiter sees which polling units still need an agent.
--   • Nothing else changes: the public can still only ADD agents (with
--     consent), and only admins can read them.
--
--  ORDER: run this first, then push the website. (If the site goes live
--  first, the group pages still save agents, without the recruiter details,
--  and show no counts until this has run.)
--  RUN ON THE LIVE PROJECT: 4 December 2026.
--  Safe to run more than once. Nothing in your existing data is changed.
-- =====================================================================

begin;
set local client_min_messages = warning;

do $$
begin
  if to_regclass('public.pu_agents') is null then
    raise exception 'STOP: run database/supabase_pu_agents_setup.sql first (it creates pu_agents).';
  end if;
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'pu_agents' and column_name = 'group_name') then
    raise exception 'STOP: run database/supabase_agent_groups_setup.sql first (it adds pu_agents.group_name).';
  end if;
  if to_regclass('public.form_options') is null then
    raise exception 'STOP: run database/supabase_form_options_setup.sql first (it holds the list of groups).';
  end if;
end $$;

-- ---------- 1 · who recruited the agent --------------------------------------
alter table public.pu_agents add column if not exists recruited_by_name  text;
alter table public.pu_agents add column if not exists recruited_by_phone text;
alter table public.pu_agents add column if not exists signup_source      text;

alter table public.pu_agents drop constraint if exists pu_agents_recruited_by_name_len;
alter table public.pu_agents add constraint pu_agents_recruited_by_name_len
  check (recruited_by_name is null or char_length(recruited_by_name) between 2 and 120);
alter table public.pu_agents drop constraint if exists pu_agents_recruited_by_phone_len;
alter table public.pu_agents add constraint pu_agents_recruited_by_phone_len
  check (recruited_by_phone is null or char_length(recruited_by_phone) between 7 and 30);
alter table public.pu_agents drop constraint if exists pu_agents_signup_source_check;
alter table public.pu_agents add constraint pu_agents_signup_source_check
  check (signup_source is null or signup_source in ('self', 'group_page'));
-- an agent signed up on a group page must say which group and who recruited them
alter table public.pu_agents drop constraint if exists pu_agents_group_page_needs_recruiter;
alter table public.pu_agents add constraint pu_agents_group_page_needs_recruiter
  check (signup_source is distinct from 'group_page'
         or (recruited_by_name is not null and recruited_by_phone is not null
             and group_name is not null and group_name <> 'New Registration'));

create index if not exists pu_agents_group_status_idx on public.pu_agents (group_name, status);
create index if not exists pu_agents_ward_idx         on public.pu_agents (state, lga, ward);

-- ---------- 2 · public: per-group totals (counts only) -----------------------
create or replace function public.group_drive_stats()
returns table (
  group_name     text,
  label          text,
  sort_order     integer,
  members        bigint,
  agents         bigint,
  agents_7_days  bigint,
  pus_covered    bigint,
  wards_covered  bigint,
  lgas_covered   bigint,
  states_covered bigint,
  recruiters     bigint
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
  ), a as (
    select x.group_name as grp,
           count(*)::bigint as n,
           count(*) filter (where x.created_at > now() - interval '7 days')::bigint as n7,
           count(distinct x.delimitation)::bigint as pus,
           count(distinct concat_ws('|', upper(x.state), upper(x.lga), upper(x.ward))) filter (where x.ward is not null)::bigint as wards,
           count(distinct concat_ws('|', upper(x.state), upper(x.lga)))::bigint as lgas,
           count(distinct upper(x.state))::bigint as states,
           count(distinct public.phone_key(x.recruited_by_phone)) filter (where x.recruited_by_phone is not null)::bigint as recs
    from public.pu_agents x
    where x.status <> 'declined' and x.group_name in (select grp from g)
    group by 1
  )
  select g.grp, g.label, g.sort_order,
         coalesce(m.n, 0), coalesce(a.n, 0), coalesce(a.n7, 0), coalesce(a.pus, 0),
         coalesce(a.wards, 0), coalesce(a.lgas, 0), coalesce(a.states, 0), coalesce(a.recs, 0)
  from g
  left join m on m.grp = g.grp
  left join a on a.grp = g.grp
  order by coalesce(m.n, 0) desc, coalesce(a.n, 0) desc, g.label;
$$;
revoke all on function public.group_drive_stats() from public;
grant execute on function public.group_drive_stats() to anon, authenticated;

-- ---------- 3 · public: one ward's polling units and their agent counts ------
-- One row per polling unit in the ward, plus (if there are any) one row with
-- an empty polling unit for agents in the ward who have no polling unit yet
-- (ward collation agents, runners). Counts only.
create or replace function public.ward_agent_coverage(
  p_state text, p_lga text, p_ward text, p_group text default null
)
returns table (polling_unit text, delimitation text, agents bigint, group_agents bigint)
language sql
stable
security definer
set search_path = public
as $$
  select * from (
    select p.polling_unit::text, p.delimitation::text,
           count(a.id)::bigint,
           count(a.id) filter (where p_group is not null and a.group_name = p_group)::bigint
    from public.polling_units p
    left join public.pu_agents a
           on a.delimitation = p.delimitation::text and a.status <> 'declined'
    where p.state = p_state and p.lga = p_lga and p.ward = p_ward
    group by p.polling_unit, p.delimitation
  ) pus
  union all
  select null, null,
         count(*)::bigint,
         count(*) filter (where p_group is not null and a.group_name = p_group)::bigint
  from public.pu_agents a
  where a.status <> 'declined' and a.delimitation is null
    and a.state = p_state and a.lga = p_lga and a.ward = p_ward
  having count(*) > 0
  order by 2 nulls last;
$$;
revoke all on function public.ward_agent_coverage(text, text, text, text) from public;
grant execute on function public.ward_agent_coverage(text, text, text, text) to anon, authenticated;

commit;

-- let the website see the new columns and functions straight away
notify pgrst, 'reload schema';

-- =====================================================================
--  CHECK (run after the script)
--   select * from public.group_drive_stats();
--   select * from public.ward_agent_coverage('LAGOS', 'IKEJA', 'ANIFOWOSHE/IKEJA', 'PAA FIX NAIJA');
--
--  Agents per recruiter:
--   select group_name, recruited_by_name, recruited_by_phone, count(*)
--   from public.pu_agents where signup_source = 'group_page'
--   group by 1, 2, 3 order by 4 desc;
--
--  UNDO (keeps every agent; removes the recruiter details and the two functions):
--   drop function if exists public.ward_agent_coverage(text, text, text, text);
--   drop function if exists public.group_drive_stats();
--   alter table public.pu_agents drop constraint if exists pu_agents_group_page_needs_recruiter;
--   alter table public.pu_agents drop column if exists recruited_by_name,
--                                drop column if exists recruited_by_phone,
--                                drop column if exists signup_source;
-- =====================================================================
