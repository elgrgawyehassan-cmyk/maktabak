-- ============================================================
-- مكتبك — المقر ثلاثي الأبعاد (Office 3D)
-- شغّل الملف ده مرة واحدة في Supabase SQL Editor
-- ============================================================

-- إعدادات المقر على مستوى المكتب
alter table public.offices add column if not exists voffice_sales boolean not null default true;

-- ---------- الأقسام ----------
create table if not exists public.voffice_departments (
  id uuid primary key default gen_random_uuid(),
  office_id uuid not null references public.offices(id) on delete cascade,
  name text not null,
  icon text not null default '🏢',
  color text not null default '#22d3ee',
  sort int not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists voffice_dep_idx on public.voffice_departments(office_id, sort);

-- ---------- أعضاء الفريق ----------
-- kind: demo = شخصية عرض تجريبية | member = عضو حقيقي ليه حساب | ai = مساعد AI متوصل فعلاً
create table if not exists public.voffice_team (
  id uuid primary key default gen_random_uuid(),
  office_id uuid not null references public.offices(id) on delete cascade,
  name text not null,
  title text,
  dept_id uuid references public.voffice_departments(id) on delete set null,
  responsibilities text,
  kind text not null default 'demo' check (kind in ('demo','member','ai')),
  availability text not null default 'available' check (availability in ('available','busy','away','offline')),
  color text not null default '#22d3ee',
  created_at timestamptz not null default now()
);
create index if not exists voffice_team_idx on public.voffice_team(office_id, created_at);

-- ---------- المهام ----------
create table if not exists public.voffice_tasks (
  id uuid primary key default gen_random_uuid(),
  office_id uuid not null references public.offices(id) on delete cascade,
  title text not null,
  project text,
  owner_id uuid references public.voffice_team(id) on delete set null,
  due_date date,
  status text not null default 'new' check (status in ('new','doing','review','done')),
  required_output text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists voffice_tasks_idx on public.voffice_tasks(office_id, status);

-- ---------- التسليمات بين الأقسام ----------
create table if not exists public.voffice_handoffs (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.voffice_tasks(id) on delete cascade,
  from_member uuid references public.voffice_team(id) on delete set null,
  to_member uuid references public.voffice_team(id) on delete set null,
  delivered text,
  next_owner uuid references public.voffice_team(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists voffice_handoffs_idx on public.voffice_handoffs(task_id, created_at);

-- ---------- العملاء المحتملون (اختياري) ----------
create table if not exists public.voffice_leads (
  id uuid primary key default gen_random_uuid(),
  office_id uuid not null references public.offices(id) on delete cascade,
  name text not null,
  stage text not null default 'new' check (stage in ('new','contacted','quote','nego','won','lost')),
  last_contact date,
  next_action text,
  next_action_at date,
  created_at timestamptz not null default now()
);
create index if not exists voffice_leads_idx on public.voffice_leads(office_id);

-- ---------- الصلاحيات (كل مكتب بيشوف بياناته هو بس) ----------
alter table public.voffice_departments enable row level security;
alter table public.voffice_team enable row level security;
alter table public.voffice_tasks enable row level security;
alter table public.voffice_handoffs enable row level security;
alter table public.voffice_leads enable row level security;

drop policy if exists voffice_dep_all on public.voffice_departments;
create policy voffice_dep_all on public.voffice_departments for all
  using (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()))
  with check (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()));

drop policy if exists voffice_team_all on public.voffice_team;
create policy voffice_team_all on public.voffice_team for all
  using (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()))
  with check (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()));

drop policy if exists voffice_tasks_all on public.voffice_tasks;
create policy voffice_tasks_all on public.voffice_tasks for all
  using (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()))
  with check (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()));

drop policy if exists voffice_leads_all on public.voffice_leads;
create policy voffice_leads_all on public.voffice_leads for all
  using (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()))
  with check (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()));

drop policy if exists voffice_handoffs_all on public.voffice_handoffs;
create policy voffice_handoffs_all on public.voffice_handoffs for all
  using (exists (select 1 from public.voffice_tasks t join public.offices o on o.id = t.office_id
                 where t.id = task_id and o.owner_id = auth.uid()))
  with check (exists (select 1 from public.voffice_tasks t join public.offices o on o.id = t.office_id
                 where t.id = task_id and o.owner_id = auth.uid()));

grant select, insert, update, delete on public.voffice_departments, public.voffice_team,
  public.voffice_tasks, public.voffice_handoffs, public.voffice_leads to authenticated;
