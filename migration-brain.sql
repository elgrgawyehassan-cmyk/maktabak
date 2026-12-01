-- ============================================================
-- مكتبك — ترقية «العقل المرحلة الأولى»: محادثات + ذاكرة + معرفة + طلبات
-- آمن لإعادة التشغيل
-- ============================================================

-- دور الموظف + حالة الغياب (المدير يغطي الغايب)
alter table public.employees add column if not exists role text not null default 'generic';
alter table public.employees add column if not exists is_absent boolean not null default false;

-- ---------- المحادثات ----------
create table if not exists public.chat_messages (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id) on delete cascade,
  sender text not null check (sender in ('user','employee','manager')),
  text text not null,
  source text, -- skill / kb / memory / llm / fallback
  created_at timestamptz not null default now()
);
create index if not exists chat_messages_employee_idx on public.chat_messages(employee_id, created_at);

-- ---------- ذاكرة الموظف (التعلّم) ----------
create table if not exists public.employee_memory (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id) on delete cascade,
  kind text not null check (kind in ('correction','fact','unanswered')),
  question text,
  content text not null,
  created_at timestamptz not null default now()
);
create index if not exists employee_memory_employee_idx on public.employee_memory(employee_id);

-- ---------- قاعدة معرفة المكتب لكل موظف ----------
create table if not exists public.employee_kb (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id) on delete cascade,
  topic text not null,
  answer text not null,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);
create index if not exists employee_kb_employee_idx on public.employee_kb(employee_id);

-- ---------- طلبات المكتب (كريم) ----------
create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  office_id uuid not null references public.offices(id) on delete cascade,
  employee_id uuid references public.employees(id) on delete set null,
  customer_name text,
  phone text,
  address text,
  item text,
  status text not null default 'pending' check (status in ('pending','confirmed','cancelled','delivered')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists orders_office_idx on public.orders(office_id, created_at);

-- ---------- مدير المكتب: صف حقيقي لكل مكتب (من عندنا) ----------
create or replace function public.ensure_manager(p_office uuid)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  v_id uuid;
begin
  if auth.uid() is null then raise exception 'سجّل دخولك أولاً'; end if;
  if not exists (select 1 from public.offices o where o.id = p_office and o.owner_id = auth.uid()) then
    raise exception 'هذا المكتب ليس لك';
  end if;
  select e.id into v_id from public.employees e
    where e.office_id = p_office and e.role = 'manager' limit 1;
  if v_id is not null then return v_id; end if;
  insert into public.employees (office_id, name, job_title, source, role, score)
  values (p_office, 'محمد', 'مدير المكتب', 'built', 'manager', 100)
  returning id into v_id;
  return v_id;
end;
$$;

-- ---------- الحماية ----------
alter table public.chat_messages   enable row level security;
alter table public.employee_memory enable row level security;
alter table public.employee_kb     enable row level security;
alter table public.orders          enable row level security;

-- كل الجداول دي تابعة لمكتب: صاحب المكتب (أو مالك المنصة) بس
drop policy if exists chat_messages_all on public.chat_messages;
create policy chat_messages_all on public.chat_messages
  for all using (exists (
    select 1 from public.employees e join public.offices o on o.id = e.office_id
    where e.id = employee_id and (o.owner_id = auth.uid() or public.is_owner())))
  with check (exists (
    select 1 from public.employees e join public.offices o on o.id = e.office_id
    where e.id = employee_id and (o.owner_id = auth.uid() or public.is_owner())));

drop policy if exists employee_memory_all on public.employee_memory;
create policy employee_memory_all on public.employee_memory
  for all using (exists (
    select 1 from public.employees e join public.offices o on o.id = e.office_id
    where e.id = employee_id and (o.owner_id = auth.uid() or public.is_owner())))
  with check (exists (
    select 1 from public.employees e join public.offices o on o.id = e.office_id
    where e.id = employee_id and (o.owner_id = auth.uid() or public.is_owner())));

drop policy if exists employee_kb_all on public.employee_kb;
create policy employee_kb_all on public.employee_kb
  for all using (exists (
    select 1 from public.employees e join public.offices o on o.id = e.office_id
    where e.id = employee_id and (o.owner_id = auth.uid() or public.is_owner())))
  with check (exists (
    select 1 from public.employees e join public.offices o on o.id = e.office_id
    where e.id = employee_id and (o.owner_id = auth.uid() or public.is_owner())));

-- صلاحيات الـ API للجداول الجديدة
grant select, insert, update, delete on public.chat_messages, public.employee_memory, public.employee_kb, public.orders to anon, authenticated;

drop policy if exists orders_all on public.orders;
create policy orders_all on public.orders
  for all using (exists (
    select 1 from public.offices o
    where o.id = office_id and (o.owner_id = auth.uid() or public.is_owner())))
  with check (exists (
    select 1 from public.offices o
    where o.id = office_id and (o.owner_id = auth.uid() or public.is_owner())));
