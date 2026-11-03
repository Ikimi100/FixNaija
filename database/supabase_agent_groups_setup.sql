-- =====================================================================
--  FixNaija — PROTECT THE VOTE: which group brought each agent
--  Run in: Supabase Dashboard → SQL Editor → New query → paste → Run
--  Needs: supabase_pu_agents_setup.sql (the pu_agents table).
--
--  WHAT THIS DOES
--   • Adds pu_agents.group_name. protect-the-vote.html now asks agents
--     for their group, using the same list as register.html (managed at
--     form-options.html), and saves it here. "New Registration" means
--     the agent signed up on their own, as on the register page.
--   • Agents who signed up before this keep their rows with no group;
--     the admin page lists them as "(No group recorded)".
--   • Same 200-character limit as registrations.group_name.
--
--  ORDER: run this first, then push the website. (If the site goes
--  live first, the sign-up page still saves agents — just without the
--  group — until this has run.)
--  Safe to run more than once.
-- =====================================================================

begin;
set local client_min_messages = warning;

do $$
begin
  if to_regclass('public.pu_agents') is null then
    raise exception 'STOP: run database/supabase_pu_agents_setup.sql first (it creates pu_agents).';
  end if;
end $$;

alter table public.pu_agents add column if not exists group_name text;
alter table public.pu_agents drop constraint if exists pu_agents_group_name_len;
alter table public.pu_agents add constraint pu_agents_group_name_len
  check (group_name is null or char_length(group_name) <= 200);
create index if not exists pu_agents_group_name_idx on public.pu_agents (group_name);

commit;

-- let the website see the new column straight away
notify pgrst, 'reload schema';

-- CHECK:  select coalesce(group_name, '(No group recorded)') as grp, count(*)
--         from public.pu_agents group by 1 order by 2 desc;
-- UNDO:   alter table public.pu_agents drop column if exists group_name;
