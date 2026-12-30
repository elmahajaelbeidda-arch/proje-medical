-- =========================================================================
-- Security rules test (0009). Runs on a throwaway local PostgreSQL, never
-- on the real project:
--   psql -f supabase/tests/supabase_stubs.sql   (minimal stand-ins for
--        Supabase's auth / storage schemas)
--   psql -f supabase/setup_all.sql
--   psql -f supabase/tests/security_test.sql | grep -E 'PASS|FAIL'
-- Every line must say PASS.
-- =========================================================================
\set QUIET on
\pset tuples_only on
\pset format unaligned

-- ---------- People ---------------------------------------------------------
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000000a', 'admin1@chifa.linnas.app'),
  ('00000000-0000-0000-0000-00000000000b', 'fin@x.app'),
  ('00000000-0000-0000-0000-00000000000c', 'aud@x.app'),
  ('00000000-0000-0000-0000-00000000000d', 'med@x.app'),
  ('00000000-0000-0000-0000-00000000000e', 'fu@x.app'),
  ('00000000-0000-0000-0000-000000000001', 'p22334455.a@users.chifa-linnas.app'),
  ('00000000-0000-0000-0000-000000000002', 'm33445566.b@users.chifa-linnas.app'),
  ('00000000-0000-0000-0000-000000000003', 'p44556677.c@users.chifa-linnas.app');

insert into public.admin_staff (user_id, email, name, role) values
  ('00000000-0000-0000-0000-00000000000a', 'admin1@chifa.linnas.app', 'المدير', 'superAdmin'),
  ('00000000-0000-0000-0000-00000000000b', 'fin@x.app', 'المحاسب', 'finance'),
  ('00000000-0000-0000-0000-00000000000c', 'aud@x.app', 'المدقق', 'auditor'),
  ('00000000-0000-0000-0000-00000000000d', 'med@x.app', 'الطبي', 'medical'),
  ('00000000-0000-0000-0000-00000000000e', 'fu@x.app', 'المتابع', 'followUp')
on conflict (user_id) do update set role = excluded.role, name = excluded.name;

-- The general manager linked an authenticator app.
insert into auth.mfa_factors (user_id) values ('00000000-0000-0000-0000-00000000000a');

insert into public.profiles (user_id, role, name, phone, national_id, specialty_id) values
  ('00000000-0000-0000-0000-000000000001', 'patient', 'أحمد سالم', '22334455', '1234567890', null),
  ('00000000-0000-0000-0000-000000000002', 'doctor', 'مريم محمد', '33445566', '2234567890', 'cardiology'),
  ('00000000-0000-0000-0000-000000000003', 'patient', 'سيدي عالي', '44556677', '3234567890', null);
update public.profiles set status = 'approved';   -- SQL Editor: trusted

insert into private.livekit (url, api_key, api_secret)
values ('wss://test.livekit.cloud', 'k', 's') on conflict (id) do nothing;

-- Runs a statement as the current role; true when it is refused.
create or replace function public.t_fails(q text) returns boolean language plpgsql as $$
begin
  execute q;
  return false;
exception when others then
  return true;
end $$;
grant execute on function public.t_fails(text) to anon, authenticated;

create or replace function public.t_as(p_user text, p_aal text default 'aal1') returns void
language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'aal', p_aal, 'role', 'authenticated')::text, false);
$$;
grant execute on function public.t_as(text, text) to anon, authenticated;

\set SA '''00000000-0000-0000-0000-00000000000a'''
\set FIN '''00000000-0000-0000-0000-00000000000b'''
\set AUD '''00000000-0000-0000-0000-00000000000c'''
\set MED '''00000000-0000-0000-0000-00000000000d'''
\set FU '''00000000-0000-0000-0000-00000000000e'''
\set PAT '''00000000-0000-0000-0000-000000000001'''
\set DOC '''00000000-0000-0000-0000-000000000002'''
\set PAT2 '''00000000-0000-0000-0000-000000000003'''

-- ---------- A consultation and a message from the patient ----------------
select public.t_as(:PAT);
set role authenticated;
insert into public.consultations (id, patient_name, specialty_id, symptoms)
values ('11111111-1111-1111-1111-111111111111', 'أحمد سالم', 'cardiology', 'ألم في الصدر منذ يومين');
insert into public.consultation_messages (consultation_id, text)
values ('11111111-1111-1111-1111-111111111111', 'مرحبا');
select case when (select count(*) from public.consultations) = 1
  then 'PASS' else 'FAIL' end || ' patient sends a consultation and a message';
reset role;

-- ---------- Doctors --------------------------------------------------------
select public.t_as(:DOC);
set role authenticated;
select case when (select count(*) from public.consultations where status = 'pending') = 1
  then 'PASS' else 'FAIL' end || ' approved doctor of the specialty sees the new request';
select case when not public.t_fails($q$ select public.accept_consultation('11111111-1111-1111-1111-111111111111') $q$)
  then 'PASS' else 'FAIL' end || ' doctor accepts the case';
select case when public.t_fails($q$ select public.call_token('11111111-1111-1111-1111-111111111111') $q$) = false
  then 'PASS' else 'FAIL' end || ' the case doctor gets a call ticket';
update public.profiles set status = 'approved' where user_id = auth.uid();
update public.profiles set specialty_id = 'neurology' where user_id = auth.uid();
select case when (select status from public.profiles where user_id = auth.uid()) = 'pending'
  then 'PASS' else 'FAIL' end || ' approved doctor who changes specialty goes back to review';
update public.profiles set status = 'approved' where user_id = auth.uid();
select case when (select status from public.profiles where user_id = auth.uid()) = 'pending'
  then 'PASS' else 'FAIL' end || ' a doctor cannot approve themselves';
reset role;
update public.profiles set status = 'approved', specialty_id = 'cardiology'
where user_id = '00000000-0000-0000-0000-000000000002';

-- ---------- Two-factor sign-in ---------------------------------------------
select public.t_as(:SA, 'aal1');
set role authenticated;
select case when not public.is_staff() then 'PASS' else 'FAIL' end
  || ' member with an authenticator app is not team until the code (aal1)';
select case when (select count(*) from public.admin_staff) = 1 then 'PASS' else 'FAIL' end
  || ' at aal1 the member reads only their own team row';
select case when (select count(*) from public.admin_store where id = 'finance') = 0
  then 'PASS' else 'FAIL' end || ' at aal1 no dashboard data';
reset role;
select public.t_as(:SA, 'aal2');
set role authenticated;
select case when public.is_staff() and public.is_super_admin() then 'PASS' else 'FAIL' end
  || ' after the code (aal2) the general manager is team';
reset role;
select public.t_as(:FIN);
set role authenticated;
select case when public.is_staff() then 'PASS' else 'FAIL' end
  || ' member without an authenticator app is team with the password';
select case when public.t_fails($q$ select public.reset_staff_mfa('00000000-0000-0000-0000-00000000000a') $q$)
  then 'PASS' else 'FAIL' end || ' only the general manager resets a member''s two-factor';
reset role;

-- ---------- Dashboard sections by role ------------------------------------
select public.t_as(:FIN);
set role authenticated;
insert into public.admin_store (id, data) values ('finance', '{"donations": [], "expenses": []}')
on conflict (id) do update set data = excluded.data;
select case when (select count(*) from public.admin_store where id = 'finance') = 1
  then 'PASS' else 'FAIL' end || ' finance writes and reads the finance section';
select case when public.t_fails($q$ insert into public.admin_store (id, data) values ('messages', '{}') $q$)
  then 'PASS' else 'FAIL' end || ' finance cannot write the messages section';
select case when (select count(*) from public.admin_store where id in ('messages', 'state')) = 0
  then 'PASS' else 'FAIL' end || ' finance cannot read messages or the old full copy';
reset role;
select public.t_as(:FU);
set role authenticated;
with u as (update public.admin_store set data = '{}' where id = 'finance' returning 1)
select case when (select count(*) from u) = 0 then 'PASS' else 'FAIL' end
  || ' follow-up cannot overwrite the finance section';
reset role;
set role anon;
select public.t_as('');
select case when (select count(*) from public.admin_store where id <> 'public') = 0
  then 'PASS' else 'FAIL' end || ' a visitor reads only the public section';
reset role;

-- ---------- Audit log ------------------------------------------------------
select public.t_as(:FIN);
set role authenticated;
insert into public.admin_audit (client_id, action, actor_name, at)
values ('c1', 'au_test', 'شخص آخر', '2000-01-01');
reset role;
select case when (select actor_name from public.admin_audit where client_id = 'c1') = 'المحاسب'
  and (select at from public.admin_audit where client_id = 'c1') > now() - interval '1 minute'
  then 'PASS' else 'FAIL' end || ' audit entry carries the real member and time';
select public.t_as(:FIN);
set role authenticated;
select case when (select count(*) from public.admin_audit) = 0
  then 'PASS' else 'FAIL' end || ' finance cannot read the audit log';
reset role;
select public.t_as(:AUD);
set role authenticated;
select case when (select count(*) from public.admin_audit) >= 1
  then 'PASS' else 'FAIL' end || ' auditor reads the audit log';
select case when public.t_fails($q$ update public.admin_audit set details = 'x' $q$)
  and public.t_fails($q$ delete from public.admin_audit $q$)
  then 'PASS' else 'FAIL' end || ' nobody can change or delete audit entries';
reset role;

-- ---------- Medical files --------------------------------------------------
select public.t_as(:MED);
set role authenticated;
select case when (select count(*) from public.consultations_overview) = 1
  and (select symptoms from public.consultations_overview) = ''
  then 'PASS' else 'FAIL' end || ' team sees the case list without the symptoms';
select case when (select count(*) from public.consultations) = 0
  and (select count(*) from public.consultation_messages) = 0
  then 'PASS' else 'FAIL' end || ' team cannot read the medical file before opening it';
select case when public.t_fails($q$ select public.open_medical_record('11111111-1111-1111-1111-111111111111', '', 'C-1') $q$)
  then 'PASS' else 'FAIL' end || ' opening a medical file needs a reason';
select public.open_medical_record('11111111-1111-1111-1111-111111111111', 'متابعة الحالة', 'C-1');
select case when (select count(*) from public.consultations) = 1
  and (select count(*) from public.consultation_messages) = 1
  then 'PASS' else 'FAIL' end || ' after opening with a reason the file is readable';
select case when public.t_fails($q$ select public.call_token('11111111-1111-1111-1111-111111111111') $q$)
  then 'PASS' else 'FAIL' end || ' the team cannot join a consultation call';
reset role;
select case when exists (select 1 from public.admin_audit where action = 'au_medical_opened'
                         and details = 'متابعة الحالة' and actor_name = 'الطبي')
  then 'PASS' else 'FAIL' end || ' the opening is in the audit log with its reason';
update public.medical_access set opened_at = now() - interval '3 hours';
select public.t_as(:MED);
set role authenticated;
select case when (select count(*) from public.consultations) = 0
  then 'PASS' else 'FAIL' end || ' the file closes again after two hours';
reset role;
select public.t_as(:FIN);
set role authenticated;
select case when public.t_fails($q$ select public.open_medical_record('11111111-1111-1111-1111-111111111111', 'سبب', 'C-1') $q$)
  then 'PASS' else 'FAIL' end || ' finance cannot open medical files';
reset role;

-- ---------- Suspension -----------------------------------------------------
select public.t_as(:FU);
set role authenticated;
select case when public.t_fails($q$ update public.profiles set suspended = true where user_id = '00000000-0000-0000-0000-000000000003' $q$)
  then 'PASS' else 'FAIL' end || ' follow-up (no permission) cannot suspend an account';
reset role;
select public.t_as(:SA, 'aal2');
set role authenticated;
update public.profiles set suspended = true, suspend_reason = 'حساب مكرر'
where user_id = '00000000-0000-0000-0000-000000000003';
reset role;
select case when (select suspended from public.profiles where user_id = '00000000-0000-0000-0000-000000000003')
  then 'PASS' else 'FAIL' end || ' general manager suspends an account';
select public.t_as(:PAT2);
set role authenticated;
update public.profiles set suspended = false where user_id = auth.uid();
select case when (select suspended from public.profiles where user_id = auth.uid())
  then 'PASS' else 'FAIL' end || ' a suspended person cannot reactivate themselves';
select case when public.t_fails($q$ insert into public.consultations (patient_name, specialty_id, symptoms) values ('x', 'general', 'سعال مستمر') $q$)
  then 'PASS' else 'FAIL' end || ' a suspended account cannot send a request';
reset role;

-- ---------- Account lookups ------------------------------------------------
set role anon;
select public.t_as('');
select case when public.login_email('P-001') = 'p22334455.a@users.chifa-linnas.app'
  then 'PASS' else 'FAIL' end || ' sign-in finds a real account';
select case when public.login_email('P-999') like 'none-%@users.chifa-linnas.app'
  then 'PASS' else 'FAIL' end || ' an unknown account looks like a wrong password';
select count(*) from (select public.t_fails($q$ select public.login_email('M-777') $q$) from generate_series(1, 10)) x \g /dev/null
select case when public.t_fails($q$ select public.login_email('M-777') $q$)
  then 'PASS' else 'FAIL' end || ' too many tries on one account are refused';
reset role;

-- ---------- Registration cards ---------------------------------------------
select public.t_as(:PAT);
set role authenticated;
select case when (select count(*) from public.member_cards()) = 1
  and (select length(code) from public.member_cards()) = 6
  then 'PASS' else 'FAIL' end || ' a person gets only their own signed card';
create temporary table t_card as select number, code from public.member_cards();
grant select on t_card to anon;
reset role;
set role anon;
select public.t_as('');
select case when (select public.verify_member_card(number, code) ->> 'result' from t_card) = 'valid'
  and (select public.verify_member_card(number, code) ->> 'name' from t_card) = 'أ. س.'
  then 'PASS' else 'FAIL' end || ' a visitor checks a card and sees the initials only';
select case when (select public.verify_member_card(number, 'AAAAAA') ->> 'result' from t_card) = 'wrongCode'
  then 'PASS' else 'FAIL' end || ' a forged code is rejected';
reset role;
select public.t_as(:FU);
set role authenticated;
select case when (select public.verify_member_card(number, code) ->> 'name' from t_card) = 'أحمد سالم'
  then 'PASS' else 'FAIL' end || ' the team sees the full name';
reset role;

-- ---------- Upload limits --------------------------------------------------
select case when (select file_size_limit from storage.buckets where id = 'documents') = 10485760
  and (select file_size_limit from storage.buckets where id = 'consultations') = 15728640
  and array_position((select allowed_mime_types from storage.buckets where id = 'consultations'), 'audio/*') is not null
  then 'PASS' else 'FAIL' end || ' upload size and type limits are set';

drop function public.t_fails(text);
drop function public.t_as(text, text);
