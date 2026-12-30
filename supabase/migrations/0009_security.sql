-- =========================================================================
-- «الأمان وحماية البيانات» — شِفاءٌ لِلنّاس / جمعية عون وسند الخيرية
-- The server itself enforces what the app used to check alone:
--   * each team role reads and writes only its own part of the dashboard;
--   * the audit log is append-only and signed with the real member;
--   * two-factor sign-in (Supabase MFA) is required for the team once a
--     member links an authenticator app;
--   * the team sees the list of cases, not their medical content, until a
--     member allowed to opens a file with a reason (logged, 2 hours);
--   * calls: only the patient and the doctor of the consultation;
--   * an approved account that changes its identity goes back to review;
--   * a suspended account can no longer use the service;
--   * registration cards are signed and checked by the server;
--   * account lookups are rate limited and do not reveal who is registered;
--   * size and type limits on uploaded files.
--
-- Needs 0004 → 0008. Run in Supabase: SQL Editor > New query > paste > Run
-- (safe to run again). Run it BEFORE publishing the matching app version.
-- =========================================================================

create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

-- ---------- Two-factor sign-in for the team ------------------------------
-- A member who linked an authenticator app must have entered its code in
-- this session (assurance level aal2) to act as a member of the team.
create or replace function public.mfa_ok()
returns boolean language sql stable security definer set search_path = public, auth as $$
  select coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2'
      or not exists (
        select 1 from auth.mfa_factors f
        where f.user_id = auth.uid() and f.status = 'verified'
      );
$$;

create or replace function public.is_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.admin_staff where user_id = auth.uid() and active
  ) and public.mfa_ok();
$$;

create or replace function public.is_super_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.admin_staff
    where user_id = auth.uid() and active and role = 'superAdmin'
  ) and public.mfa_ok();
$$;

-- A member can always read their own row (to know a code is still asked).
drop policy if exists "staff read team" on public.admin_staff;
create policy "staff read team" on public.admin_staff
  for select to authenticated using (user_id = auth.uid() or public.is_staff());

-- The general manager removes the authenticator app of a member who lost
-- their phone (the member links a new one at the next sign-in).
create or replace function public.reset_staff_mfa(p_user uuid)
returns void language plpgsql security definer set search_path = public, auth as $$
begin
  if not public.is_super_admin() then raise exception 'not allowed'; end if;
  if not exists (select 1 from public.admin_staff where user_id = p_user) then
    raise exception 'not a team member';
  end if;
  delete from auth.mfa_factors where user_id = p_user;
end $$;

revoke all on function public.reset_staff_mfa(uuid) from public, anon;
grant execute on function public.reset_staff_mfa(uuid) to authenticated;

-- ---------- Permissions of each role (same as rolePermissions in the app)
create or replace function public.staff_can(p text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.mfa_ok() and exists (
    select 1 from public.admin_staff s
    where s.user_id = auth.uid() and s.active and (
      s.role = 'superAdmin'
      or (s.role = 'registrations' and p in (
            'manageRegistrations', 'suspendAccounts', 'manageCards',
            'manageDoctors', 'manageFacilities'))
      or (s.role = 'medical' and p in (
            'viewCases', 'viewMedicalRecords', 'manageCases', 'manageBlood',
            'manageDoctors', 'manageFacilities', 'sendNotifications'))
      or (s.role = 'finance' and p in (
            'viewCases', 'viewFinance', 'manageFinance', 'exportReports'))
      or (s.role = 'communications' and p in (
            'sendNotifications', 'manageContent', 'manageCommunity'))
      or (s.role = 'auditor' and p in (
            'viewCases', 'viewFinance', 'exportReports', 'viewAudit'))
      or (s.role = 'followUp' and p in (
            'manageRegistrations', 'manageBlood', 'manageFacilities',
            'viewCases', 'manageCards'))
    )
  );
$$;

revoke all on function public.staff_can(text) from public, anon;
grant execute on function public.staff_can(text) to authenticated;

-- ---------- Dashboard data in sections ------------------------------------
--   public     settings, announcements (everyone reads)
--   finance    donations, expenses
--   facilities services, agreements
--   cases      case decisions
--   doctors    doctor evaluations
--   messages   messages to users
--   cards      card renewals, suspended accounts (with reasons)
--   state      the old single copy (kept for the general managers only)
alter table public.admin_store drop constraint if exists admin_store_id_check;
alter table public.admin_store add constraint admin_store_id_check check (id in (
  'state', 'public', 'finance', 'facilities', 'cases', 'doctors', 'messages', 'cards'));

create or replace function public.store_can_read(p_id text)
returns boolean language sql stable security definer set search_path = public as $$
  select case p_id
    when 'public' then true
    when 'state' then public.is_super_admin()
    when 'finance' then public.staff_can('viewFinance') or public.staff_can('manageFinance')
                         or public.staff_can('exportReports')
    when 'facilities' then public.staff_can('manageFacilities') or public.staff_can('viewFinance')
                         or public.staff_can('exportReports')
    when 'cases' then public.staff_can('viewCases') or public.staff_can('manageCases')
    when 'doctors' then public.staff_can('manageDoctors') or public.staff_can('viewCases')
    when 'messages' then public.staff_can('sendNotifications')
    when 'cards' then public.staff_can('manageCards') or public.staff_can('suspendAccounts')
                         or public.staff_can('manageRegistrations')
    else false
  end;
$$;

create or replace function public.store_can_write(p_id text)
returns boolean language sql stable security definer set search_path = public as $$
  select case p_id
    when 'public' then public.staff_can('manageSettings') or public.staff_can('manageContent')
                         or public.staff_can('sendNotifications') or public.staff_can('suspendAccounts')
    when 'state' then public.is_super_admin()
    when 'finance' then public.staff_can('manageFinance')
    when 'facilities' then public.staff_can('manageFacilities')
    when 'cases' then public.staff_can('manageCases')
    when 'doctors' then public.staff_can('manageDoctors')
    when 'messages' then public.staff_can('sendNotifications')
    when 'cards' then public.staff_can('manageCards') or public.staff_can('suspendAccounts')
    else false
  end;
$$;

drop policy if exists "read store" on public.admin_store;
create policy "read store" on public.admin_store
  for select to anon, authenticated using (public.store_can_read(id));

drop policy if exists "staff write store" on public.admin_store;
create policy "staff write store" on public.admin_store
  for insert to authenticated with check (public.store_can_write(id));

drop policy if exists "staff update store" on public.admin_store;
create policy "staff update store" on public.admin_store
  for update to authenticated
  using (public.store_can_write(id)) with check (public.store_can_write(id));

-- The old single copy is split once into sections (nothing is lost).
insert into public.admin_store (id, data)
select v.id, v.data from public.admin_store s,
lateral (values
  ('finance', jsonb_build_object(
     'donations', coalesce(s.data -> 'donations', '[]'),
     'expenses', coalesce(s.data -> 'expenses', '[]'))),
  ('facilities', jsonb_build_object(
     'services', coalesce(s.data -> 'services', '[]'),
     'agreements', coalesce(s.data -> 'agreements', '{}'))),
  ('cases', jsonb_build_object('caseDecisions', coalesce(s.data -> 'caseDecisions', '{}'))),
  ('doctors', jsonb_build_object('evaluations', coalesce(s.data -> 'evaluations', '{}'))),
  ('messages', jsonb_build_object('messages', coalesce(s.data -> 'messages', '[]'))),
  ('cards', jsonb_build_object(
     'cardRenewals', coalesce(s.data -> 'cardRenewals', '{}'),
     'suspendedAccounts', coalesce(s.data -> 'suspendedAccounts', '{}')))
) as v(id, data)
where s.id = 'state'
on conflict (id) do nothing;

-- The public part no longer lists suspended accounts (the server blocks
-- them itself, see below).
update public.admin_store set data = data - 'suspendedAccounts'
where id = 'public' and data ? 'suspendedAccounts';

-- ---------- Audit log: append only ----------------------------------------
create table if not exists public.admin_audit (
  id         bigserial primary key,
  client_id  text unique,
  at         timestamptz not null default now(),
  actor      uuid,
  actor_name text not null default '',
  action     text not null,
  target     text not null default '',
  details    text not null default '',
  sensitive  boolean not null default false
);

create index if not exists admin_audit_at on public.admin_audit (at desc);

alter table public.admin_audit enable row level security;

-- Time and author are set by the server, never by the app.
create or replace function public.admin_audit_before_insert()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null then
    new.at := now();
    new.actor := auth.uid();
    new.actor_name := coalesce(
      (select coalesce(nullif(name, ''), email) from public.admin_staff where user_id = auth.uid()),
      '');
  end if;
  return new;
end $$;

drop trigger if exists admin_audit_before_insert on public.admin_audit;
create trigger admin_audit_before_insert before insert on public.admin_audit
  for each row execute function public.admin_audit_before_insert();

drop policy if exists "staff add audit" on public.admin_audit;
create policy "staff add audit" on public.admin_audit
  for insert to authenticated with check (public.is_staff());

drop policy if exists "auditors read audit" on public.admin_audit;
create policy "auditors read audit" on public.admin_audit
  for select to authenticated using (public.staff_can('viewAudit'));

revoke update, delete, truncate on public.admin_audit from public, anon, authenticated;

-- The entries of the old single copy are kept.
insert into public.admin_audit (client_id, at, actor_name, action, target, details, sensitive)
select e ->> 'id',
       coalesce((e ->> 'at')::timestamptz, now()),
       coalesce(e ->> 'adminName', ''),
       coalesce(e ->> 'action', ''),
       coalesce(e ->> 'target', ''),
       coalesce(e ->> 'details', ''),
       coalesce((e ->> 'sensitive')::boolean, false)
from public.admin_store s, jsonb_array_elements(coalesce(s.data -> 'audit', '[]')) e
where s.id = 'state' and e ->> 'id' is not null
on conflict (client_id) do nothing;

update public.admin_store set data = data - 'audit'
where id = 'state' and data ? 'audit';

-- ---------- Accounts: suspension, cards -----------------------------------
alter table public.profiles
  add column if not exists suspended       boolean not null default false,
  add column if not exists suspend_reason  text,
  add column if not exists card_suspended  boolean not null default false,
  add column if not exists card_renewed_at timestamptz;

create or replace function public.profiles_before_insert()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.phone := public.norm_phone(new.phone);
  new.name := trim(new.name);
  new.license_number := nullif(upper(trim(coalesce(new.license_number, ''))), '');
  new.status := 'pending';
  new.reviewed_at := null;
  new.reviewed_by := null;
  new.created_at := now();
  new.suspended := false;
  new.suspend_reason := null;
  new.card_suspended := false;
  new.card_renewed_at := null;
  new.code := case new.role
    when 'patient' then 'P-' || lpad(nextval('public.profile_seq_patient')::text, 3, '0')
    else 'M-' || lpad(nextval('public.profile_seq_doctor')::text, 3, '0')
  end;
  return new;
end $$;

-- Who may change what:
--   * the SQL Editor (no signed-in user): anything;
--   * the team: each change needs its permission;
--   * the person: name, phone, specialty, licence, certificate only; an
--     approved account that changes them goes back to the team's review.
create or replace function public.profiles_before_update()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  identity_changed boolean :=
       new.name is distinct from old.name
    or public.norm_phone(new.phone) is distinct from old.phone
    or new.specialty_id is distinct from old.specialty_id
    or nullif(upper(trim(coalesce(new.license_number, ''))), '') is distinct from old.license_number
    or new.certificate_path is distinct from old.certificate_path;
begin
  if auth.uid() is null then
    return new;
  end if;

  new.user_id := old.user_id;
  new.role := old.role;
  new.code := old.code;
  new.national_id := old.national_id;
  new.created_at := old.created_at;
  new.phone := public.norm_phone(new.phone);
  new.name := trim(new.name);
  new.license_number := nullif(upper(trim(coalesce(new.license_number, ''))), '');

  if old.user_id <> auth.uid() and public.is_staff() then
    if new.status is distinct from old.status then
      if not (public.staff_can('manageRegistrations')
              or (old.role = 'doctor' and public.staff_can('manageDoctors'))) then
        raise exception 'not allowed';
      end if;
      new.reviewed_at := now();
      new.reviewed_by := auth.uid();
    else
      new.reviewed_at := old.reviewed_at;
      new.reviewed_by := old.reviewed_by;
    end if;
    if (new.suspended is distinct from old.suspended
        or new.suspend_reason is distinct from old.suspend_reason)
       and not public.staff_can('suspendAccounts') then
      raise exception 'not allowed';
    end if;
    if (new.card_suspended is distinct from old.card_suspended
        or new.card_renewed_at is distinct from old.card_renewed_at)
       and not (public.staff_can('manageCards') or public.staff_can('suspendAccounts')) then
      raise exception 'not allowed';
    end if;
    if identity_changed and not public.staff_can('manageRegistrations') then
      raise exception 'not allowed';
    end if;
    return new;
  end if;

  -- The person themselves.
  new.status := old.status;
  new.reviewed_at := old.reviewed_at;
  new.reviewed_by := old.reviewed_by;
  new.suspended := old.suspended;
  new.suspend_reason := old.suspend_reason;
  new.card_suspended := old.card_suspended;
  new.card_renewed_at := old.card_renewed_at;
  if old.status = 'approved' and identity_changed then
    new.status := 'pending';
    new.reviewed_at := null;
    new.reviewed_by := null;
  end if;
  return new;
end $$;

drop policy if exists "own profile or team read" on public.profiles;
create policy "own profile or team read" on public.profiles
  for select to authenticated
  using (user_id = auth.uid() or public.is_staff());

-- An account that may use the service: registered, not refused, not
-- suspended.
create or replace function public.account_ok()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.profiles
    where user_id = auth.uid() and status <> 'rejected' and not suspended
  );
$$;

create or replace function public.is_approved_doctor()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.profiles
    where user_id = auth.uid() and role = 'doctor' and status = 'approved'
      and not suspended
  );
$$;

-- ---------- Medical files: opened by a reason, for 2 hours ----------------
create table if not exists public.medical_access (
  id              bigserial primary key,
  staff_id        uuid not null default auth.uid(),
  consultation_id uuid not null references public.consultations (id) on delete cascade,
  reason          text not null,
  opened_at       timestamptz not null default now()
);

create index if not exists medical_access_lookup
  on public.medical_access (staff_id, consultation_id, opened_at desc);

alter table public.medical_access enable row level security;
-- No policy: read and written only by the functions below.

create or replace function public.has_medical_access(p_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.staff_can('viewMedicalRecords') and exists (
    select 1 from public.medical_access
    where staff_id = auth.uid() and consultation_id = p_id
      and opened_at > now() - interval '2 hours'
  );
$$;

create or replace function public.open_medical_record(p_id uuid, p_reason text, p_label text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.staff_can('viewMedicalRecords') then raise exception 'not allowed'; end if;
  if length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'reason required'; end if;
  if not exists (select 1 from public.consultations where id = p_id) then
    raise exception 'not found';
  end if;
  insert into public.medical_access (staff_id, consultation_id, reason)
  values (auth.uid(), p_id, trim(p_reason));
  insert into public.admin_audit (action, target, details, sensitive)
  values ('au_medical_opened', coalesce(nullif(trim(p_label), ''), p_id::text), trim(p_reason), true);
end $$;

revoke all on function public.open_medical_record(uuid, text, text) from public, anon;
grant execute on function public.open_medical_record(uuid, text, text) to authenticated;
revoke all on function public.has_medical_access(uuid) from public, anon;
grant execute on function public.has_medical_access(uuid) to authenticated;

-- The list of cases for the team: who, which specialty, status and doctor,
-- without symptoms, reply or voice.
create or replace view public.consultations_overview as
select c.id, c.patient_id, c.patient_name, c.patient_age, c.patient_male, c.hide_name,
       '{}'::text[] as chronic, c.specialty_id, c.type, c.urgency,
       ''::text as symptoms, c.duration_key, c.status, c.doctor_id, c.doctor_name,
       null::jsonb as reply, c.rating, c.created_at, c.updated_at,
       null::text as voice_path, null::int as voice_ms
from public.consultations c
where public.staff_can('viewCases') or public.staff_can('manageCases');

revoke all on public.consultations_overview from public, anon;
grant select on public.consultations_overview to authenticated;

drop policy if exists "consultations read" on public.consultations;
create policy "consultations read" on public.consultations
  for select to authenticated using (
    patient_id = auth.uid()
    or doctor_id = auth.uid()
    or (status = 'pending' and public.is_approved_doctor()
        and (specialty_id = public.my_specialty() or specialty_id = 'general'))
    or public.has_medical_access(id)
  );

drop policy if exists "patients create consultations" on public.consultations;
create policy "patients create consultations" on public.consultations
  for insert to authenticated with check (
    patient_id = auth.uid()
    and status = 'pending' and doctor_id is null and reply is null and rating is null
    and public.account_ok()
    and exists (select 1 from public.profiles where user_id = auth.uid() and role = 'patient')
  );

drop policy if exists "team updates consultations" on public.consultations;
create policy "team updates consultations" on public.consultations
  for update to authenticated
  using (public.staff_can('manageCases')) with check (public.staff_can('manageCases'));

drop policy if exists "messages read" on public.consultation_messages;
create policy "messages read" on public.consultation_messages
  for select to authenticated
  using (public.in_consultation(consultation_id) or public.has_medical_access(consultation_id));

drop policy if exists "messages write" on public.consultation_messages;
create policy "messages write" on public.consultation_messages
  for insert to authenticated
  with check (public.in_consultation(consultation_id) and public.account_ok());

drop policy if exists "files read" on public.consultation_files;
create policy "files read" on public.consultation_files
  for select to authenticated using (
    public.in_consultation(consultation_id)
    or public.has_medical_access(consultation_id)
    or exists (select 1 from public.consultations c
               where c.id = consultation_id and c.status = 'pending'
               and public.is_approved_doctor()
               and (c.specialty_id = public.my_specialty() or c.specialty_id = 'general'))
  );

drop policy if exists "files add" on public.consultation_files;
create policy "files add" on public.consultation_files
  for insert to authenticated with check (
    public.account_ok()
    and exists (select 1 from public.consultations c
                where c.id = consultation_id and c.patient_id = auth.uid())
  );

drop policy if exists "consultation files upload" on storage.objects;
create policy "consultation files upload" on storage.objects
  for insert to authenticated with check (
    bucket_id = 'consultations'
    and public.account_ok()
    and public.in_consultation(public.consultation_of_path(name))
  );

drop policy if exists "consultation files read" on storage.objects;
create policy "consultation files read" on storage.objects
  for select to authenticated using (
    bucket_id = 'consultations'
    and (
      public.in_consultation(public.consultation_of_path(name))
      or public.has_medical_access(public.consultation_of_path(name))
      -- a new request's files, for the doctors who may accept it
      or exists (select 1 from public.consultation_files f where f.path = name)
    )
  );

drop policy if exists "own documents or team read" on storage.objects;
create policy "own documents or team read" on storage.objects
  for select to authenticated
  using (bucket_id = 'documents'
         and ((storage.foldername(name))[1] = auth.uid()::text
              or public.staff_can('manageRegistrations')
              or public.staff_can('manageDoctors')));

create or replace function public.reply_consultation(p_id uuid, p_reply jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_approved_doctor() then raise exception 'not allowed'; end if;
  update public.consultations
     set reply = p_reply, status = 'answered', updated_at = now()
   where id = p_id and doctor_id = auth.uid() and status in ('accepted', 'answered');
  if not found then raise exception 'not allowed'; end if;
end $$;

create or replace function public.rate_consultation(p_id uuid, p_stars int)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.account_ok() then raise exception 'not allowed'; end if;
  update public.consultations
     set rating = greatest(1, least(5, p_stars)), updated_at = now()
   where id = p_id and patient_id = auth.uid() and status in ('answered', 'closed');
  if not found then raise exception 'not allowed'; end if;
end $$;

create or replace function public.set_consultation_voice(p_id uuid, p_path text, p_ms int)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.account_ok() then raise exception 'not allowed'; end if;
  update public.consultations
     set voice_path = p_path, voice_ms = p_ms
   where id = p_id and patient_id = auth.uid();
  if not found then raise exception 'not allowed'; end if;
end $$;

-- ---------- Calls: the patient and the doctor only -------------------------
create or replace function public.call_token(p_consultation uuid)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  cfg record;
  me uuid := auth.uid();
  v_name text;
  v_room text := 'shifa-' || p_consultation::text;
  now_s bigint := extract(epoch from now())::bigint;
  hdr text;
  body text;
  sig text;
begin
  if me is null then raise exception 'not signed in'; end if;
  if not (public.in_consultation(p_consultation) and public.account_ok()) then
    raise exception 'not allowed';
  end if;
  select * into cfg from private.livekit where id = 1;
  if not found then raise exception 'calls not configured'; end if;
  select name into v_name from public.profiles where user_id = me;

  hdr := public.b64url(convert_to('{"alg":"HS256","typ":"JWT"}', 'utf8'));
  body := public.b64url(convert_to(jsonb_build_object(
    'iss', cfg.api_key,
    'sub', me::text,
    'name', coalesce(v_name, ''),
    'nbf', now_s - 10,
    'exp', now_s + 3600,
    'video', jsonb_build_object(
      'room', v_room,
      'roomJoin', true,
      'canPublish', true,
      'canSubscribe', true
    )
  )::text, 'utf8'));
  sig := public.b64url(extensions.hmac(
    convert_to(hdr || '.' || body, 'utf8'),
    convert_to(cfg.api_secret, 'utf8'),
    'sha256'
  ));
  return jsonb_build_object(
    'url', cfg.url,
    'room', v_room,
    'token', hdr || '.' || body || '.' || sig
  );
end $$;

revoke all on function public.call_token(uuid) from public, anon;
grant execute on function public.call_token(uuid) to authenticated;

-- ---------- Rate limits on account lookups --------------------------------
create table if not exists private.rate_hits (
  key text not null,
  at  timestamptz not null default now()
);
create index if not exists rate_hits_key_at on private.rate_hits (key, at);

-- Caller's address, as passed by Supabase's API gateway.
create or replace function private.client_ip()
returns text language sql stable as $$
  select coalesce(
    nullif(trim(split_part(
      coalesce(current_setting('request.headers', true), '{}')::json ->> 'x-forwarded-for',
      ',', 1)), ''),
    'unknown');
$$;

-- Raises error P0429 when [p_key] was used [p_max] times in [p_window].
create or replace function private.rate_check(p_key text, p_max int, p_window interval)
returns void language plpgsql security definer set search_path = private as $$
begin
  delete from private.rate_hits where at < now() - interval '1 day';
  if (select count(*) from private.rate_hits
      where key = p_key and at > now() - p_window) >= p_max then
    raise exception 'too many attempts' using errcode = 'P0429';
  end if;
  insert into private.rate_hits (key) values (p_key);
end $$;

create or replace function public.registration_conflict(
  p_role text, p_phone text, p_national_id text, p_license text
) returns text language plpgsql volatile security definer set search_path = public as $$
begin
  perform private.rate_check('reg:' || private.client_ip(), 20, interval '10 minutes');
  return case
    when exists (select 1 from public.profiles where role = p_role
                 and national_id = regexp_replace(p_national_id, '\D', '', 'g')
                 and status <> 'rejected') then 'id'
    when exists (select 1 from public.profiles where role = p_role
                 and phone = public.norm_phone(p_phone)
                 and status <> 'rejected') then 'phone'
    when nullif(trim(coalesce(p_license, '')), '') is not null
         and exists (select 1 from public.profiles
                     where upper(license_number) = upper(trim(p_license))
                     and status <> 'rejected') then 'license'
    else null
  end;
end $$;

-- Always answers an address: for an unknown account, one that exists
-- nowhere, so the sign-in fails exactly like a wrong password and nobody
-- can find out who is registered.
create or replace function public.login_email(p_identifier text)
returns text language plpgsql volatile security definer set search_path = public, auth, extensions as $$
declare
  v_key text := upper(regexp_replace(coalesce(p_identifier, ''), '\s', '', 'g'));
  v_email text;
begin
  perform private.rate_check('login:' || private.client_ip(), 60, interval '10 minutes');
  perform private.rate_check('login-id:' || v_key, 10, interval '10 minutes');
  select u.email into v_email
  from public.profiles p
  join auth.users u on u.id = p.user_id
  where p.status <> 'rejected'
    and (
      v_key = p.code
      or (length(regexp_replace(p_identifier, '\D', '', 'g')) = 10
          and p.national_id = regexp_replace(p_identifier, '\D', '', 'g'))
      or (length(public.norm_phone(p_identifier)) = 8
          and p.phone = public.norm_phone(p_identifier))
    )
  order by p.created_at desc
  limit 1;
  return coalesce(v_email,
    'none-' || left(encode(extensions.digest(v_key, 'sha256'), 'hex'), 16)
    || '@users.chifa-linnas.app');
end $$;

revoke all on function public.registration_conflict(text, text, text, text) from public;
revoke all on function public.login_email(text) from public;
grant execute on function public.registration_conflict(text, text, text, text) to anon, authenticated;
grant execute on function public.login_email(text) to anon, authenticated;

-- ---------- Registration cards signed by the server -----------------------
create table if not exists private.card_secret (
  id     int primary key default 1 check (id = 1),
  secret bytea not null
);
insert into private.card_secret (id, secret)
values (1, extensions.gen_random_bytes(32))
on conflict (id) do nothing;

-- «SL-P-2026-0013»: kind, year of approval, number of the account code.
create or replace function private.card_number(p public.profiles)
returns text language sql stable as $$
  select 'SL-' || case p.role when 'doctor' then 'D' else 'P' end || '-'
      || extract(year from coalesce(p.reviewed_at, p.created_at))::int || '-'
      || lpad(right(regexp_replace(p.code, '\D', '', 'g'), 4), 4, '0');
$$;

-- Six letters signed with the secret key (cannot be made without it).
create or replace function private.card_code(p_number text, p_user uuid)
returns text language sql stable security definer set search_path = private, extensions as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789',
                           get_byte(h, i) % 32 + 1, 1), '' order by i)
  from (select extensions.hmac(convert_to(p_number || '|' || p_user::text, 'utf8'),
                               (select secret from private.card_secret where id = 1),
                               'sha256') as h) x,
       generate_series(0, 5) as i;
$$;

-- My card, or every card for the team.
create or replace function public.member_cards()
returns table (user_id uuid, number text, code text, suspended boolean, renewed_at timestamptz)
language sql stable security definer set search_path = public as $$
  select p.user_id, private.card_number(p),
         private.card_code(private.card_number(p), p.user_id),
         p.suspended or p.card_suspended, p.card_renewed_at
  from public.profiles p
  where p.status = 'approved'
    and (p.user_id = auth.uid()
         or public.staff_can('manageCards') or public.staff_can('suspendAccounts')
         or public.staff_can('manageRegistrations'));
$$;

revoke all on function public.member_cards() from public, anon;
grant execute on function public.member_cards() to authenticated;

-- Checks a card (anyone, e.g. after scanning its QR code). A visitor sees
-- the initials only; the team sees the full name.
create or replace function public.verify_member_card(p_number text, p_code text)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
  p public.profiles;
  v_issued timestamptz;
  v_expires timestamptz;
  v_team boolean := public.staff_can('manageCards') or public.staff_can('suspendAccounts')
                    or public.staff_can('manageRegistrations');
begin
  perform private.rate_check('card:' || private.client_ip(), 30, interval '10 minutes');
  select * into p from public.profiles x
  where x.status = 'approved'
    and private.card_number(x) = upper(trim(p_number))
  limit 1;
  if not found then return jsonb_build_object('result', 'unknown'); end if;
  if private.card_code(private.card_number(p), p.user_id) <> upper(trim(p_code)) then
    return jsonb_build_object('result', 'wrongCode');
  end if;
  v_issued := coalesce(p.reviewed_at, p.created_at);
  v_expires := coalesce(p.card_renewed_at, v_issued) + interval '1 year';
  return jsonb_build_object(
    'result', case
      when p.suspended or p.card_suspended then 'suspended'
      when v_expires < now() then 'expired'
      else 'valid' end,
    'kind', p.role,
    'name', case when v_team then p.name
                 else (select string_agg(left(w, 1) || '.', ' ')
                       from regexp_split_to_table(trim(p.name), '\s+') w) end,
    'user_id', case when v_team then p.user_id end,
    'specialty', p.specialty_id,
    'issued_at', v_issued,
    'expires_at', v_expires
  );
end $$;

revoke all on function public.verify_member_card(text, text) from public;
grant execute on function public.verify_member_card(text, text) to anon, authenticated;

-- ---------- Upload limits --------------------------------------------------
update storage.buckets
   set file_size_limit = 10 * 1024 * 1024,
       allowed_mime_types = array['image/*', 'application/pdf']
 where id = 'documents';

update storage.buckets
   set file_size_limit = 15 * 1024 * 1024,
       allowed_mime_types = array['image/*', 'application/pdf', 'audio/*']
 where id = 'consultations';
