-- ============================================================
-- مكتبك — المكاتب الإضافية المدفوعة (فتح يدوي بتأكيد المالك زي طلبات السوق)
-- شغّل الملف ده في Supabase SQL Editor
-- ============================================================

-- عدد المكاتب الإضافية المفتوحة لكل مكتب
alter table public.offices add column if not exists extra_desks int not null default 0;

-- سعر المكتب الإضافي (المالك يقدر يغيّره من لوحة التحكم)
insert into public.site_settings (key, value) values
  ('desk_price', '100')
on conflict (key) do nothing;

-- طلبات فتح المكاتب
create table if not exists public.desk_requests (
  id uuid primary key default gen_random_uuid(),
  office_id uuid not null references public.offices(id) on delete cascade,
  requester_id uuid not null references public.profiles(id),
  amount numeric(12,2) not null,
  status text not null default 'pending' check (status in ('pending','confirmed','cancelled')),
  created_at timestamptz not null default now(),
  confirmed_at timestamptz
);
create index if not exists desk_requests_office_idx on public.desk_requests(office_id, status);

alter table public.desk_requests enable row level security;
drop policy if exists desk_req_select on public.desk_requests;
create policy desk_req_select on public.desk_requests
  for select using (requester_id = auth.uid() or public.is_owner());
drop policy if exists desk_req_insert on public.desk_requests;
create policy desk_req_insert on public.desk_requests
  for insert with check (
    requester_id = auth.uid()
    and exists (select 1 from public.offices o where o.id = office_id and o.owner_id = auth.uid())
  );
drop policy if exists desk_req_update on public.desk_requests;
create policy desk_req_update on public.desk_requests
  for update using (public.is_owner()) with check (public.is_owner());

grant select, insert, update on public.desk_requests to authenticated;

-- طلب فتح مكتب إضافي (العميل)
create or replace function public.request_desk_unlock(p_office uuid, p_amount numeric)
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
  if exists (select 1 from public.desk_requests r where r.office_id = p_office and r.status = 'pending') then
    raise exception 'عندك طلب فتح مكتب مستني تأكيد المالك بالفعل';
  end if;
  insert into public.desk_requests (office_id, requester_id, amount)
  values (p_office, auth.uid(), coalesce(p_amount, 100))
  returning id into v_id;
  return v_id;
end;
$$;

-- تأكيد الدفع وفتح المكتب (المالك)
create or replace function public.confirm_desk_request(p_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_office uuid;
begin
  if not public.is_owner() then raise exception 'للمالك فقط'; end if;
  update public.desk_requests
  set status = 'confirmed', confirmed_at = now()
  where id = p_id and status = 'pending'
  returning office_id into v_office;
  if v_office is null then raise exception 'الطلب غير موجود أو اتعامل معاه قبل كده'; end if;
  update public.offices set extra_desks = extra_desks + 1 where id = v_office;
end;
$$;

-- إلغاء الطلب (المالك)
create or replace function public.cancel_desk_request(p_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_owner() then raise exception 'للمالك فقط'; end if;
  update public.desk_requests set status = 'cancelled' where id = p_id and status = 'pending';
end;
$$;
