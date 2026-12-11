-- 심판 관리 시스템 표 구조 (대한장애인사격연맹)
-- 수파베이스 SQL 편집기에서 한 번 실행한다. 다시 실행해도 기존 자료는 지워지지 않는다.

create extension if not exists pgcrypto;

-- 사람
create table if not exists people (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  name_en text,
  birth date,
  gender text,
  region text,
  phone text,
  email text,
  address text,
  photo_path text,
  status text not null default '활동',
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 강습회 (자격의 근거로 이름·기간·장소만 기록)
create table if not exists courses (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  kind text not null default '신규',
  start_date date,
  end_date date,
  place text,
  organizer text,
  note text,
  created_at timestamptz not null default now()
);

-- 국내 자격
create table if not exists domestic_licenses (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references people(id) on delete cascade,
  type text not null,
  license_no text not null unique,
  acquired_on date,
  course_id uuid references courses(id) on delete set null,
  issued_on date,
  expires_on date,
  status text not null default '유효',
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 국제 자격
create table if not exists intl_licenses (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references people(id) on delete cascade,
  body text,
  kind text,
  grade text,
  license_no text,
  acquired_on date,
  course_id uuid references courses(id) on delete set null,
  expires_on date,
  active boolean,
  file_path text,
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 자격 갱신 이력
create table if not exists license_renewals (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references domestic_licenses(id) on delete cascade,
  renewed_on date not null,
  prev_expires_on date,
  new_expires_on date not null,
  course_id uuid references courses(id) on delete set null,
  note text,
  created_at timestamptz not null default now()
);

-- 활동 실적
create table if not exists activities (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references people(id) on delete cascade,
  event_name text not null,
  start_date date,
  end_date date,
  place text,
  scope text not null default '국내',
  role text,
  days integer,
  note text,
  created_at timestamptz not null default now()
);

-- 피복 치수 (연도별)
create table if not exists uniform_sizes (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references people(id) on delete cascade,
  year integer not null,
  size text not null,
  note text,
  created_at timestamptz not null default now(),
  unique (person_id, year)
);

-- 발급 대장
create table if not exists issuances (
  id uuid primary key default gen_random_uuid(),
  doc_no text not null unique,
  issued_on date not null default current_date,
  kind text not null,
  mode text,
  person_id uuid references people(id) on delete set null,
  license_id uuid references domestic_licenses(id) on delete set null,
  purpose text,
  issued_by text,
  file_path text,
  created_at timestamptz not null default now()
);

-- 첨부 파일
create table if not exists attachments (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references people(id) on delete cascade,
  kind text,
  file_path text not null,
  uploaded_at timestamptz not null default now()
);

-- 변경 기록
create table if not exists audit_log (
  id bigserial primary key,
  at timestamptz not null default now(),
  actor text,
  table_name text not null,
  row_id text,
  action text not null,
  old_row jsonb,
  new_row jsonb
);

create index if not exists idx_dl_person on domestic_licenses(person_id);
create index if not exists idx_dl_expires on domestic_licenses(expires_on);
create index if not exists idx_il_person on intl_licenses(person_id);
create index if not exists idx_act_person on activities(person_id);
create index if not exists idx_people_name on people(name);

-- 수정 시각 자동 갱신
create or replace function set_updated_at() returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;

-- 변경 기록 남기기
create or replace function write_audit() returns trigger language plpgsql security definer set search_path = public as $$
declare who text := coalesce(auth.jwt() ->> 'email', current_user);
begin
  if tg_op = 'DELETE' then
    insert into audit_log(actor, table_name, row_id, action, old_row) values (who, tg_table_name, old.id::text, tg_op, to_jsonb(old));
    return old;
  elsif tg_op = 'UPDATE' then
    insert into audit_log(actor, table_name, row_id, action, old_row, new_row) values (who, tg_table_name, new.id::text, tg_op, to_jsonb(old), to_jsonb(new));
    return new;
  else
    insert into audit_log(actor, table_name, row_id, action, new_row) values (who, tg_table_name, new.id::text, tg_op, to_jsonb(new));
    return new;
  end if;
end $$;

-- 자격증 발급번호: 종류별 연도-일련번호 (예: 2026-001)
create or replace function next_license_no(p_year integer) returns text language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  perform pg_advisory_xact_lock(hashtext('license_no_' || p_year));
  select coalesce(max(split_part(license_no, '-', 2)::integer), 0) + 1 into n
    from domestic_licenses where license_no ~ ('^' || p_year || '-[0-9]+$');
  return p_year || '-' || lpad(n::text, 3, '0');
end $$;

-- 증명서 발급번호: 연도-일련번호
create or replace function next_doc_no(p_year integer) returns text language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  perform pg_advisory_xact_lock(hashtext('doc_no_' || p_year));
  select coalesce(max(split_part(doc_no, '-', 2)::integer), 0) + 1 into n
    from issuances where doc_no ~ ('^' || p_year || '-[0-9]+$');
  return p_year || '-' || lpad(n::text, 3, '0');
end $$;

do $$
declare t text;
begin
  foreach t in array array['people','courses','domestic_licenses','intl_licenses','license_renewals','activities','uniform_sizes','issuances','attachments'] loop
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists staff_all on %I', t);
    execute format('create policy staff_all on %I for all to authenticated using (true) with check (true)', t);
    execute format('drop trigger if exists trg_audit on %I', t);
    execute format('create trigger trg_audit after insert or update or delete on %I for each row execute function write_audit()', t);
  end loop;
  foreach t in array array['people','domestic_licenses','intl_licenses'] loop
    execute format('drop trigger if exists trg_updated on %I', t);
    execute format('create trigger trg_updated before update on %I for each row execute function set_updated_at()', t);
  end loop;
end $$;

alter table audit_log enable row level security;
drop policy if exists staff_read on audit_log;
create policy staff_read on audit_log for select to authenticated using (true);

revoke execute on function next_license_no(integer) from anon, public;
revoke execute on function next_doc_no(integer) from anon, public;
grant execute on function next_license_no(integer) to authenticated;
grant execute on function next_doc_no(integer) to authenticated;

-- 추가 항목 (2026-12-11)
alter table intl_licenses add column if not exists disciplines text;
alter table issuances add column if not exists payload jsonb;

-- 사진 저장소 (비공개, 로그인한 계정만)
insert into storage.buckets (id, name, public) values ('photos','photos', false) on conflict (id) do nothing;
drop policy if exists staff_photos on storage.objects;
create policy staff_photos on storage.objects for all to authenticated using (bucket_id = 'photos') with check (bucket_id = 'photos');

-- 자격증 그림 연결
alter table domestic_licenses add column if not exists card_path text;
