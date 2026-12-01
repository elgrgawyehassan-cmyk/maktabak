// مكتبك — الاتصال بقاعدة البيانات (Supabase) + أدوات مشتركة
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';

const cfg = window.MAKTABAK || {};
export const configured = !!(
  cfg.SUPABASE_URL && !String(cfg.SUPABASE_URL).includes('PASTE_') &&
  cfg.SUPABASE_ANON_KEY && !String(cfg.SUPABASE_ANON_KEY).includes('PASTE_')
);
export const sb = configured ? createClient(cfg.SUPABASE_URL, cfg.SUPABASE_ANON_KEY) : null;

export async function getSession() {
  if (!sb) return null;
  const { data } = await sb.auth.getSession();
  return data.session || null;
}

export async function getProfile() {
  const s = await getSession();
  if (!s) return null;
  const { data } = await sb.from('profiles').select('*').eq('id', s.user.id).maybeSingle();
  return data;
}

// الصفحات المحمية: من غير حساب → صفحة الدخول
export async function requireAuth(page) {
  const s = await getSession();
  if (!s) {
    location.href = 'login.html?next=' + encodeURIComponent(page || 'office.html');
    return null;
  }
  return s;
}

// زر الدخول/الحساب في الشريط العلوي
export async function paintAuthLink() {
  const el = document.getElementById('authLink');
  if (!el) return;
  const s = await getSession();
  if (s) {
    const p = await getProfile();
    el.textContent = '👤 ' + ((p && p.display_name) || 'حسابي');
    el.href = 'settings.html';
    // رابط لوحة تحكم المالك يظهر تلقائياً لحساب المالك فقط
    if (p && p.is_owner) {
      const links = document.querySelector('.navlinks');
      if (links && !document.getElementById('adminLink')) {
        const a = document.createElement('a');
        a.href = 'admin.html';
        a.id = 'adminLink';
        a.textContent = '👑 لوحة التحكم';
        links.appendChild(a);
      }
    }
  }
}

// مفاتيح المنصة (تشغيل/إيقاف مميزات من لوحة المالك)
export async function getFlags() {
  if (!sb) return {};
  const { data } = await sb.from('site_settings').select('key, value');
  const m = {};
  (data || []).forEach(r => { m[r.key] = r.value; });
  return m;
}

const AR = '٠١٢٣٤٥٦٧٨٩';
export const toAr = n => String(n).replace(/\d/g, d => AR[d]);
export const parseNum = v => parseFloat(String(v).replace(/[٠-٩]/g, d => AR.indexOf(d)).replace(/[^\d.]/g, '')) || 0;

export function timeAr(ts) {
  const d = new Date(ts), diff = (Date.now() - d.getTime()) / 1000;
  if (diff < 90) return 'دلوقتي';
  if (diff < 3600) return 'من ' + toAr(Math.round(diff / 60)) + ' دقيقة';
  if (diff < 86400) return 'من ' + toAr(Math.round(diff / 3600)) + ' ساعة';
  if (diff < 86400 * 7) return 'من ' + toAr(Math.round(diff / 86400)) + ' يوم';
  return d.toLocaleDateString('ar-EG');
}

export function errAr(e) {
  const m = (e && e.message) || 'حصل خطأ، جرّب تاني';
  const map = {
    'Invalid login credentials': 'الإيميل أو الباسورد غلط',
    'User already registered': 'الإيميل ده مسجل قبل كده — جرّب تسجيل الدخول',
    'Password should be at least 6 characters': 'الباسورد لازم يكون ٦ حروف على الأقل'
  };
  return map[m] || m;
}

// رسالة تنبيه صغيرة فوق الصفحة
export function toast(text, ok = true) {
  let t = document.getElementById('toast');
  if (!t) {
    t = document.createElement('div');
    t.id = 'toast';
    document.body.appendChild(t);
  }
  t.textContent = text;
  t.className = ok ? 'show' : 'show err';
  clearTimeout(t._h);
  t._h = setTimeout(() => t.classList.remove('show'), 3400);
}
