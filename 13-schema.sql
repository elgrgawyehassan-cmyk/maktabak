-- ============================================================
-- مكتبك — إعداد قاعدة البيانات كاملة (Supabase)
-- التشغيل: SQL Editor ← New query ← الصق الملف كاملاً ← Run
-- آمن لإعادة التشغيل (create if not exists / or replace)
-- ============================================================

-- ---------- 1) الملفات الشخصية ----------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  is_owner boolean not null default false,
  plan text not null default 'free',
  created_at timestamptz not null default now()
);

-- هل المستخدم الحالي هو مالك المنصة؟ (security definer عشان نتجنب recursion في السياسات)
create or replace function public.is_owner()
returns boolean
language sql stable security definer set search_path = public
as $$
  select coalesce((select is_owner from public.profiles where id = auth.uid()), false);
$$;

-- إنشاء ملف شخصي تلقائياً مع كل حساب جديد
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'display_name', split_part(new.email, '@', 1)))
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------- 2) المكاتب ----------
create table if not exists public.offices (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null default 'مكتبي',
  created_at timestamptz not null default now()
);

-- ---------- 3) الموظفون ----------
create table if not exists public.employees (
  id uuid primary key default gen_random_uuid(),
  office_id uuid not null references public.offices(id) on delete cascade,
  name text not null,
  job_title text,
  source text not null default 'built' check (source in ('built','market')),
  prompt text, -- إعدادات/برومبت الموظف (العقل الذكي لسه مش متبني)
  score integer not null default 0,
  created_at timestamptz not null default now()
);

-- ---------- 4) سجل المكافآت والجزاءات ----------
create table if not exists public.reward_events (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id) on delete cascade,
  kind text not null check (kind in ('reward','penalty')),
  points integer not null check (points > 0),
  note text,
  created_at timestamptz not null default now()
);

-- ---------- 5) عروض السوق ----------
create table if not exists public.listings (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.profiles(id) on delete cascade,
  title text not null,
  description text,
  category text,
  listing_type text not null default 'sell' check (listing_type in ('sell','rent','both')),
  price_sell numeric(12,2),
  price_hour numeric(12,2),
  price_day numeric(12,2),
  price_month numeric(12,2),
  price_year numeric(12,2),
  status text not null default 'active' check (status in ('active','paused','hidden','removed')),
  created_at timestamptz not null default now()
);

-- أسرار العرض (الكود/البرومبت) — لا يراها إلا البائع، والمشتري يستلم كود + باسورد فقط
create table if not exists public.listing_secrets (
  listing_id uuid primary key references public.listings(id) on delete cascade,
  prompt_text text
);

-- ---------- 6) المشتريات + عمولة المنصة 10% ----------
create table if not exists public.purchases (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id),
  buyer_id uuid not null references public.profiles(id),
  kind text not null check (kind in ('buy','rent')),
  rent_period text check (rent_period in ('hour','day','month','year')),
  amount numeric(12,2) not null,
  commission numeric(12,2) not null, -- 10% لصالح المنصة
  net numeric(12,2) not null,         -- صافي البائع (90%)
  status text not null default 'pending_payment' check (status in ('pending_payment','active','cancelled')),
  code text not null,
  password text not null,
  redeemed_office_id uuid references public.offices(id),
  created_at timestamptz not null default now(),
  confirmed_at timestamptz
);

-- ---------- فهارس ----------
create index if not exists offices_owner_idx on public.offices(owner_id);
create index if not exists employees_office_idx on public.employees(office_id);
create index if not exists reward_events_employee_idx on public.reward_events(employee_id);
create index if not exists listings_seller_idx on public.listings(seller_id);
create index if not exists listings_status_idx on public.listings(status);
create index if not exists purchases_buyer_idx on public.purchases(buyer_id);
create index if not exists purchases_listing_idx on public.purchases(listing_id);
create unique index if not exists purchases_code_key on public.purchases(code);

-- ---------- 7) الدوال ----------

-- توليد كود عشوائي (حروف صغيرة + أرقام بدون المتشابهة i/l/o/0/1)
create or replace function public.gen_code(len int)
returns text
language sql volatile
as $$
  select string_agg(substr('abcdefghjkmnpqrstuvwxyz23456789', floor(random()*31)::int + 1, 1), '')
  from generate_series(1, len);
$$;

-- طلب شراء/استئجار: يحسب المبلغ والعمولة 10% ويولّد كود ٧ أحرف + باسورد
create or replace function public.request_purchase(p_listing uuid, p_kind text, p_rent_period text default null)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  l record;
  v_amount numeric(12,2);
  v_id uuid;
begin
  if auth.uid() is null then raise exception 'سجّل دخولك أولاً'; end if;

  select * into l from public.listings where id = p_listing and status = 'active';
  if not found then raise exception 'العرض غير موجود'; end if;
  if l.seller_id = auth.uid() then raise exception 'لا يمكنك شراء عرضك الخاص'; end if;

  if p_kind = 'buy' then
    if l.listing_type not in ('sell','both') or l.price_sell is null then
      raise exception 'هذا العرض غير متاح للبيع';
    end if;
    v_amount := l.price_sell;
  elsif p_kind = 'rent' then
    if l.listing_type not in ('rent','both') then
      raise exception 'هذا العرض غير متاح للإيجار';
    end if;
    v_amount := case p_rent_period
      when 'hour'  then l.price_hour
      when 'day'   then l.price_day
      when 'month' then l.price_month
      when 'year'  then l.price_year
      else null end;
    if v_amount is null then raise exception 'فترة الإيجار غير متاحة لهذا العرض'; end if;
  else
    raise exception 'نوع الطلب غير صحيح';
  end if;

  insert into public.purchases (listing_id, buyer_id, kind, rent_period, amount, commission, net, code, password)
  values (
    p_listing, auth.uid(), p_kind,
    case when p_kind = 'rent' then p_rent_period else null end,
    v_amount, round(v_amount * 0.10, 2), round(v_amount * 0.90, 2),
    public.gen_code(7), public.gen_code(10)
  )
  returning id into v_id;

  return v_id;
end;
$$;

-- تأكيد الدفع — مالك المنصة فقط (لا توجد مدفوعات إلكترونية بعد، التأكيد يدوي)
create or replace function public.confirm_purchase(p_purchase uuid)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_owner() then raise exception 'غير مصرح'; end if;
  update public.purchases
  set status = 'active', confirmed_at = now()
  where id = p_purchase and status = 'pending_payment';
end;
$$;

-- إلغاء طلب لم يُفعّل بعد — المشتري نفسه أو مالك المنصة
create or replace function public.cancel_purchase(p_purchase uuid)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  update public.purchases p
  set status = 'cancelled'
  where p.id = p_purchase
    and p.status = 'pending_payment'
    and (p.buyer_id = auth.uid() or public.is_owner());
end;
$$;

-- عرض الكود والباسورد: للمشتري فقط وبعد تفعيل الطلب
create or replace function public.get_purchase_credentials(p_purchase uuid)
returns table(code text, password text)
language plpgsql security definer set search_path = public
as $$
begin
  return query
    select p.code, p.password
    from public.purchases p
    where p.id = p_purchase
      and p.buyer_id = auth.uid()
      and p.status = 'active';
end;
$$;

-- استبدال الكود داخل مكتبك: ينشئ الموظف وينسخ إعداداته من العرض
create or replace function public.redeem_employee(p_code text, p_password text, p_office uuid)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  p record;
  v_emp uuid;
begin
  select pu.id as purchase_id, pu.listing_id, pu.redeemed_office_id, l.title
  into p
  from public.purchases pu
  join public.listings l on l.id = pu.listing_id
  where pu.code = lower(trim(p_code))
    and pu.password = trim(p_password)
    and pu.buyer_id = auth.uid()
    and pu.status = 'active';

  if not found then raise exception 'الكود أو الباسورد غير صحيح'; end if;
  if p.redeemed_office_id is not null then raise exception 'تم استخدام هذا الكود من قبل'; end if;
  if not exists (select 1 from public.offices o where o.id = p_office and o.owner_id = auth.uid()) then
    raise exception 'هذا المكتب ليس لك';
  end if;

  insert into public.employees (office_id, name, job_title, source, prompt)
  values (
    p_office, p.title, p.title, 'market',
    (select s.prompt_text from public.listing_secrets s where s.listing_id = p.listing_id)
  )
  returning id into v_emp;

  update public.purchases set redeemed_office_id = p_office where id = p.purchase_id;
  return v_emp;
end;
$$;

-- مكافأة/جزاء: يسجّل الحدث ويحدّث نقاط الموظف في خطوة واحدة
create or replace function public.apply_reward(p_employee uuid, p_kind text, p_points int, p_note text default null)
returns integer
language plpgsql security definer set search_path = public
as $$
declare
  v_score int;
begin
  if p_kind not in ('reward','penalty') then raise exception 'النوع غير صحيح'; end if;
  if p_points is null or p_points <= 0 then raise exception 'النقاط غير صحيحة'; end if;
  if not exists (
    select 1 from public.employees e
    join public.offices o on o.id = e.office_id
    where e.id = p_employee and o.owner_id = auth.uid()
  ) then raise exception 'غير مصرح'; end if;

  insert into public.reward_events (employee_id, kind, points, note)
  values (p_employee, p_kind, p_points, p_note);

  update public.employees
  set score = score + case when p_kind = 'reward' then p_points else -p_points end
  where id = p_employee
  returning score into v_score;

  return v_score;
end;
$$;

-- تحديث الاسم الشخصي
create or replace function public.update_display_name(p_name text)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  update public.profiles set display_name = nullif(trim(p_name), '') where id = auth.uid();
end;
$$;

-- ---------- 8) الحماية (Row Level Security) ----------
alter table public.profiles        enable row level security;
alter table public.offices         enable row level security;
alter table public.employees       enable row level security;
alter table public.reward_events   enable row level security;
alter table public.listings        enable row level security;
alter table public.listing_secrets enable row level security;
alter table public.purchases       enable row level security;

-- profiles: الأسماء عامة (السوق بيعرض اسم البائع). التعديل عبر الدوال فقط.
drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles
  for select using (true);

-- offices: مكاتبك فقط (والمالك يقرأ الكل)
drop policy if exists offices_select on public.offices;
create policy offices_select on public.offices
  for select using (owner_id = auth.uid() or public.is_owner());
drop policy if exists offices_insert on public.offices;
create policy offices_insert on public.offices
  for insert with check (owner_id = auth.uid());
drop policy if exists offices_update on public.offices;
create policy offices_update on public.offices
  for update using (owner_id = auth.uid()) with check (owner_id = auth.uid());
drop policy if exists offices_delete on public.offices;
create policy offices_delete on public.offices
  for delete using (owner_id = auth.uid());

-- employees: عبر ملكية المكتب
drop policy if exists employees_select on public.employees;
create policy employees_select on public.employees
  for select using (exists (select 1 from public.offices o where o.id = office_id and (o.owner_id = auth.uid() or public.is_owner())));
drop policy if exists employees_insert on public.employees;
create policy employees_insert on public.employees
  for insert with check (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()));
drop policy if exists employees_update on public.employees;
create policy employees_update on public.employees
  for update using (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()))
  with check (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()));
drop policy if exists employees_delete on public.employees;
create policy employees_delete on public.employees
  for delete using (exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid()));

-- reward_events: عبر ملكية المكتب
drop policy if exists reward_events_select on public.reward_events;
create policy reward_events_select on public.reward_events
  for select using (exists (
    select 1 from public.employees e join public.offices o on o.id = e.office_id
    where e.id = employee_id and (o.owner_id = auth.uid() or public.is_owner())));
drop policy if exists reward_events_insert on public.reward_events;
create policy reward_events_insert on public.reward_events
  for insert with check (exists (
    select 1 from public.employees e join public.offices o on o.id = e.office_id
    where e.id = employee_id and o.owner_id = auth.uid()));

-- listings: العروض النشطة عامة للقراءة، والبائع يدير عروضه
drop policy if exists listings_select on public.listings;
create policy listings_select on public.listings
  for select using (status = 'active' or seller_id = auth.uid() or public.is_owner());
drop policy if exists listings_insert on public.listings;
create policy listings_insert on public.listings
  for insert with check (seller_id = auth.uid());
-- البائع يعدّل عرضه لكن مش يقدر يرفع الإخفاء الإداري (hidden) — المالك بس
drop policy if exists listings_update on public.listings;
drop policy if exists listings_update_seller on public.listings;
create policy listings_update_seller on public.listings
  for update using (seller_id = auth.uid() and status <> 'hidden')
  with check (seller_id = auth.uid() and status <> 'hidden');
drop policy if exists listings_update_owner on public.listings;
create policy listings_update_owner on public.listings
  for update using (public.is_owner()) with check (public.is_owner());
drop policy if exists listings_delete on public.listings;
create policy listings_delete on public.listings
  for delete using (seller_id = auth.uid() or public.is_owner());

-- listing_secrets: البائع فقط — المشتري لا يرى الكود أبداً
drop policy if exists secrets_select on public.listing_secrets;
create policy secrets_select on public.listing_secrets
  for select using (exists (select 1 from public.listings l where l.id = listing_id and (l.seller_id = auth.uid() or public.is_owner())));
drop policy if exists secrets_insert on public.listing_secrets;
create policy secrets_insert on public.listing_secrets
  for insert with check (exists (select 1 from public.listings l where l.id = listing_id and l.seller_id = auth.uid()));
drop policy if exists secrets_update on public.listing_secrets;
create policy secrets_update on public.listing_secrets
  for update using (exists (select 1 from public.listings l where l.id = listing_id and l.seller_id = auth.uid()))
  with check (exists (select 1 from public.listings l where l.id = listing_id and l.seller_id = auth.uid()));

-- purchases: المشتري يشوف مشترياته، البائع يشوف مبيعات عروضه، المالك يشوف الكل
-- (الإنشاء والتعديل عبر الدوال فقط — ممنوع مباشرة)
drop policy if exists purchases_select on public.purchases;
create policy purchases_select on public.purchases
  for select using (
    buyer_id = auth.uid()
    or exists (select 1 from public.listings l where l.id = listing_id and l.seller_id = auth.uid())
    or public.is_owner()
  );

-- ---------- 8ب) مفاتيح المنصة (تشغيل/إيقاف مميزات) ----------
create table if not exists public.site_settings (
  key text primary key,
  value text,
  updated_at timestamptz not null default now()
);

insert into public.site_settings (key, value) values
  ('market_open', 'on'),
  ('sell_open', 'on')
on conflict (key) do nothing;

alter table public.site_settings enable row level security;
drop policy if exists site_settings_select on public.site_settings;
create policy site_settings_select on public.site_settings
  for select using (true);
drop policy if exists site_settings_write on public.site_settings;
create policy site_settings_write on public.site_settings
  for insert with check (public.is_owner());
drop policy if exists site_settings_update on public.site_settings;
create policy site_settings_update on public.site_settings
  for update using (public.is_owner()) with check (public.is_owner());

-- ---------- 9) تخزين ملفات الموظفين (خاص) ----------
insert into storage.buckets (id, name, public)
values ('listing-files', 'listing-files', false)
on conflict (id) do nothing;

-- كل بائع يرفع/يقرأ داخل مجلد بمعرّف حسابه فقط
drop policy if exists listing_files_insert on storage.objects;
create policy listing_files_insert on storage.objects
  for insert with check (bucket_id = 'listing-files' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists listing_files_select on storage.objects;
create policy listing_files_select on storage.objects
  for select using (bucket_id = 'listing-files' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_owner()));
drop policy if exists listing_files_delete on storage.objects;
create policy listing_files_delete on storage.objects
  for delete using (bucket_id = 'listing-files' and (storage.foldername(name))[1] = auth.uid()::text);

-- ============================================================
-- بعد إنشاء حسابك من الموقع، نفّذ هذا السطر (بدّل بريدك)
-- عشان تبقى مالك المنصة:
--   update public.profiles set is_owner = true
--   where id = (select id from auth.users where email = 'YOUR_EMAIL_HERE');
-- ============================================================
