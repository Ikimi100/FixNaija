-- FixNaija: add SOLIDARITY GRASSROOT MOVEMENT FOR PAA to the live group list
-- (used by Register, Protect the Vote and the group recruiting pages).
-- Run in: Supabase Dashboard -> SQL Editor -> New query -> paste -> Run.
-- Safe to run more than once. Same as adding it on /form-options.
insert into public.form_options (field, value, label, sort_order, active)
values ('group_name', 'SOLIDARITY GRASSROOT MOVEMENT FOR PAA', 'SOLIDARITY GRASSROOT MOVEMENT FOR PAA',
        (select coalesce(max(sort_order), 0) + 10 from public.form_options where field = 'group_name'), true)
on conflict (field, value) do update set active = true;
