// مكتبك — مهارات الموظفين الحقيقية (منطق محلي، شغال فعلاً)
// كل مهارة: id، اسم، دالة match ترجع درجة الثقة، ودالة run تنفّذ وترد.
// المهارات اللي بتحفظ في قاعدة البيانات (الطلبات) بتاخذ ctx فيه sb و office.

// ---------- أدوات عربية ----------
const ALEF = /[أإآٱ]/g, TASHKIL = /[ً-ْٰ]/g;
export function normAr(s) {
  return String(s || '')
    .replace(TASHKIL, '')
    .replace(/ـ/g, '')
    .replace(ALEF, 'ا')
    .replace(/ة/g, 'ه')
    .replace(/ى/g, 'ي')
    .replace(/ؤ/g, 'و')
    .replace(/ئ/g, 'ي')
    .toLowerCase()
    .trim();
}
const STOPWORDS = new Set(['في', 'فيه', 'من', 'على', 'إلي', 'عن', 'عندكم', 'هو', 'هي', 'ده', 'دي', 'انا', 'انت', 'انتي', 'ايه', 'لل', 'لو', 'يا', 'و', 'او', 'ممكن', 'سؤال', 'عايز', 'عاوز', 'بكم', 'بكام', 'كام', 'عند', 'مع', 'معاكم', 'كل', 'حاجة', 'عليه', 'عليها', 'عليهم', 'عشان', 'بس', 'كمان', 'برضه', 'جدا', 'طيب', 'اه', 'أه', 'لأ', 'لا'].map(w => normAr(w)));
export function tokens(s) {
  return normAr(s).split(/[^\p{L}\p{N}]+/u).filter(w => w.length > 1 && !STOPWORDS.has(w));
}
// تشابه بسيط: نسبة الكلمات المشتركة
export function overlap(a, b) {
  const A = new Set(tokens(a)), B = new Set(tokens(b));
  if (!A.size || !B.size) return 0;
  let hit = 0;
  for (const w of A) if (B.has(w)) hit++;
  return hit / Math.max(A.size, B.size);
}
const AR_D = '٠١٢٣٤٥٦٧٨٩';
export const arNum = n => String(n).replace(/\d/g, d => AR_D[d]);
export function egNum(s) {
  return String(s || '').replace(/[٠-٩]/g, d => AR_D.indexOf(d));
}
function pickNum(text, re) {
  const m = egNum(text).match(re);
  return m ? parseFloat(m[1]) : null;
}
// رقم موبايل مصري
export function findPhone(text) {
  const m = egNum(text).replace(/[\s-]/g, '').match(/01[0125]\d{8}/);
  return m ? m[0] : null;
}
// تقسيم الطلب لمقاطع وتصنيف كل مقطع بمفتاحه (اسم: … / عنوان: … / طلب: …)
function parseOrder(text) {
  const phone = findPhone(text);
  // شيل الموبايل من النص الأول عشان المقاطع متتلخبطش
  const cleaned = String(text).replace(/01[0125][0-9٠-٩]{8}/, ' ');
  const segs = cleaned.split(/[—–\-،,.\n]+/).map(s => s.trim()).filter(Boolean);
  let name = null, address = null, item = null, qty = null;
  const assign = (k, v) => {
    if (/^(باسم|اسم العميل|اسم|اسمه|اسمها)$/.test(k)) { name = v; return true; }
    if (/^(العنوان|عنوان)$/.test(k)) { address = v; return true; }
    if (/^(موبايل|تليفون|رقم|رقم الموبايل|موبايل العميل)$/.test(k)) { return true; }
    if (/^(طلب|طلب جديد|عايز|عاوز|محتاج)$/.test(k)) { item = v; return true; }
    return false;
  };
  for (const seg of segs) {
    const m = seg.match(/^([^:：]{1,20})[:：]\s*(.+)$/);
    if (m && assign(normAr(m[1]).trim(), m[2].trim())) continue;
    const n = normAr(seg);
    if (/^(طلب|طلب جديد|عايز|عاوز|محتاج)\s/.test(n)) {
      // جملة طبيعية: «طلب شاحن باسم منى عنوان مدينة نصر» — قسّم بالكلمات المفتاح
      const val = seg.replace(/^\S+\s*/, '').trim();
      const cut = val.search(/\s(?:باسم|اسم|عنوان|العنوان)\s/);
      if (cut === -1) { item = val; continue; }
      item = val.slice(0, cut).trim();
      const rest = val.slice(cut).trim().split(/(?<=^|\s)(?=(?:باسم|اسم|عنوان|العنوان)\s)/);
      for (const piece of rest) {
        const pm = piece.match(/^(باسم|اسم|عنوان|العنوان)\s+(.+)$/);
        if (pm) assign(normAr(pm[1]), pm[2].trim());
      }
      continue;
    }
    if (/^(باسم|اسم|اسمه|اسمها|عنوان|العنوان)\s/.test(n)) {
      const pm = seg.match(/^(\S+)\s+(.+)$/);
      if (pm) assign(normAr(pm[1]), pm[2].trim());
      continue;
    }
    if (/^(موبايل|تليفون|رقم)/.test(n)) continue;
    if (!item && /[\u0600-\u06FF]/.test(seg)) { item = seg; }
  }
  if (item) {
    item = item.replace(/^(عميل|عميله|العميل|العميلة)\s+/, '').replace(/^(عايز|عاوز|عاوزه|محتاج|محتاجه|طالب)\s+/, '').trim();
    const q = egNum(item).match(/(\d+(?:\.\d+)?)\s*(?:قطعه|قطعة|علبه|علبة|حبه|حبة|كيلو|باكو|كس|كيس)/);
    if (q) qty = parseFloat(q[1]);
  }
  if (!phone && !item) return null;
  return { phone, name, address, item: item || 'غير محدد', qty };
}

// ---------- سارة — خدمة العملاء ----------
const saraGreet = {
  id: 'greet', name: 'ترحيب',
  match: t => /^(اهلا|اهلين|السلام عليكم|صباح|مساء|هاي|ازيك|عامل ايه|hello|hi|hey)(\s|$|!|؟|\?|,)/.test(normAr(t)) ? 1 : 0,
  run: async (t, ctx) => ({
    text: `أهلاً وسهلاً بيك! 👋 أنا ${ctx.emp.name} من خدمة العملاء. اسألني عن المنتجات والأسعار والشحن والاسترجاع، ولو في حاجة مش عارفاها هحوّلها لصاحب المكتب فوراً.`
  })
};
const saraThanks = {
  id: 'thanks', name: 'شكر',
  match: t => /شكرا|تسلم|ربنا يخليك|متشكر/.test(normAr(t)) ? 0.9 : 0,
  run: async () => ({ text: 'العفو! 🌟 ده واجبنا. لو احتجت أي حاجة تانية أنا موجودة ٢٤ ساعة.' })
};
const saraHandoff = {
  id: 'handoff', name: 'طلب صاحب المكتب',
  match: t => /عايز اكلم صاحب|عايزه اكلم|ممكن اكلم المدير|كلم صاحب|شكوي|شكوى/.test(normAr(t)) ? 0.95 : 0,
  run: async (t, ctx) => ({
    text: 'حاضر، بلّغت صاحب المكتب برسالتك وهيرد عليك في أقرب وقت. 🙏 لو تحب أسجّل تفاصيل أكتر ابعتها وأنا هضيفها.',
    memory: { kind: 'fact', content: 'عميل طلب يكلم صاحب المكتب: ' + t.slice(0, 120) }
  })
};

// ---------- كريم — تأكيد الطلبات ----------
const karimOrderNew = {
  id: 'order_new', name: 'تسجيل طلب',
  match: t => {
    const n = normAr(t);
    if (/الغي|كنسل|اكد|أكد|تاكيد|تأكيد|الطلبات|تقرير/.test(n)) return 0;
    return findPhone(t) || /طلب( جديد)?[:\s]/.test(n) ? 0.95 : 0;
  },
  run: async (t, ctx) => {
    const o = parseOrder(t);
    if (!o) return { text: 'ابعتلي الطلب بالشكل ده: «طلب: اسم المنتج — اسم: العميل — عنوان: … — موبايل: 01xxxxxxxxx» وسجلّه فوراً. 📦' };
    const missing = [];
    if (!o.name) missing.push('اسم العميل');
    if (!o.address) missing.push('العنوان');
    if (!o.phone) missing.push('الموبايل');
    let orderId = null;
    if (ctx.sb && ctx.office) {
      const { data, error } = await ctx.sb.from('orders').insert({
        office_id: ctx.office.id, employee_id: ctx.emp.id,
        customer_name: o.name, phone: o.phone, address: o.address,
        item: o.item, status: 'pending'
      }).select('id').single();
      if (!error && data) orderId = data.id;
    }
    let reply = `✅ سجّلت الطلب${orderId ? ' — رقم #' + orderId.slice(0, 8) : ''}:\n` +
      `📦 ${o.item}\n` +
      (o.name ? `👤 ${o.name}\n` : '') +
      (o.phone ? `📞 ${o.phone}\n` : '') +
      (o.address ? `📍 ${o.address}\n` : '');
    if (missing.length) reply += `\n⚠️ ناقص: ${missing.join('، ')} — ابعتهملي أكمّل الطلب.`;
    else reply += `\nالطلب في حالة «منتظر التأكيد». قولي «أكد الطلب ${orderId ? orderId.slice(0, 8) : ''}» لما تتأكد من العميل.`;
    return { text: reply };
  }
};
async function findOrder(ctx, shortId) {
  if (!ctx.sb || !ctx.office) return null;
  const { data } = await ctx.sb.from('orders').select('*').eq('office_id', ctx.office.id)
    .order('created_at', { ascending: false }).limit(50);
  if (!data) return null;
  if (shortId) return data.find(o => o.id.startsWith(shortId.toLowerCase())) || null;
  return data.find(o => o.status === 'pending') || null;
}
const karimOrderConfirm = {
  id: 'order_confirm', name: 'تأكيد طلب',
  match: t => /اكد|أكد|تاكيد|تأكيد|اتاكد/.test(normAr(t)) && /طلب/.test(normAr(t)) ? 0.95 : 0,
  run: async (t, ctx) => {
    const m = t.match(/#?([0-9a-f]{6,8})\b/i);
    const o = await findOrder(ctx, m ? m[1] : null);
    if (!o) return { text: 'مفيش طلب منتظر بالرقم ده. قولي «الطلبات النهاردة» وأعرضلك الموجود. 📋' };
    if (o.status !== 'pending') return { text: `الطلب #${o.id.slice(0, 8)} حالته بالفعل «${o.status === 'confirmed' ? 'مؤكد' : o.status}».` };
    await ctx.sb.from('orders').update({ status: 'confirmed', updated_at: new Date().toISOString() }).eq('id', o.id);
    return {
      text: `تم ✅ الطلب #${o.id.slice(0, 8)} اتأكد.\n\nرسالة التأكيد اللي بتتبعت للعميل:\n«أهلاً ${o.customer_name || 'بيك'}، طلبك (${o.item}) اتأكد ✅ وهيوصلك على العنوان: ${o.address || '—'}. لو محتاج تعديل رد علينا.»`
    };
  }
};
const karimOrderCancel = {
  id: 'order_cancel', name: 'إلغاء طلب',
  match: t => /الغي|كنسل|الغاء|إلغاء/.test(normAr(t)) ? 0.9 : 0,
  run: async (t, ctx) => {
    const m = t.match(/#?([0-9a-f]{6,8})\b/i);
    const o = await findOrder(ctx, m ? m[1] : null);
    if (!o) return { text: 'مش لاقي الطلب ده. ابعتلي رقمه من قائمة «الطلبات النهاردة».' };
    await ctx.sb.from('orders').update({ status: 'cancelled', updated_at: new Date().toISOString() }).eq('id', o.id);
    return { text: `تم إلغاء الطلب #${o.id.slice(0, 8)} 🗑️` };
  }
};
const karimOrderList = {
  id: 'order_list', name: 'قائمة الطلبات',
  match: t => /الطلبات|طلبات( النهارده| النهاردة| اليوم)?|تقرير الطلبات/.test(normAr(t)) ? 0.85 : 0,
  run: async (t, ctx) => {
    if (!ctx.sb || !ctx.office) return { text: 'قاعدة البيانات مش متوصلة دلوقتي.' };
    const today = new Date(); today.setHours(0, 0, 0, 0);
    const { data } = await ctx.sb.from('orders').select('*').eq('office_id', ctx.office.id)
      .gte('created_at', today.toISOString()).order('created_at', { ascending: false });
    const all = data || [];
    if (!all.length) return { text: 'مفيش طلبات النهاردة لسه. أول طلب ييجي ابعتهولي أسجلّه 📦' };
    const c = s => all.filter(o => o.status === s).length;
    let r = `📋 طلبات النهاردة: ${arNum(all.length)} — منتظرة ${arNum(c('pending'))}، مؤكدة ${arNum(c('confirmed'))}، ملغية ${arNum(c('cancelled'))}\n\n`;
    all.slice(0, 10).forEach(o => {
      const st = { pending: '⏳', confirmed: '✅', cancelled: '🗑️', delivered: '🚚' }[o.status] || '•';
      r += `${st} #${o.id.slice(0, 8)} — ${o.item}${o.customer_name ? ' — ' + o.customer_name : ''}\n`;
    });
    return { text: r.trim() };
  }
};

// ---------- المدير — يعرف كل المهارات ويغطي أي موظف ----------
const mgrTeam = {
  id: 'team', name: 'تقرير الفريق',
  match: t => /الفريق|الموظفين|التقرير|مين شغال|مين غايب|غايب|غياب|الحاله|الحالة|تقرير|الشغل عامل ايه/.test(normAr(t)) ? 0.85 : 0,
  run: async (t, ctx) => {
    if (!ctx.sb || !ctx.office) return { text: 'قاعدة البيانات مش متوصلة دلوقتي.' };
    const { data: emps } = await ctx.sb.from('employees').select('*').eq('office_id', ctx.office.id).order('created_at');
    if (!emps || !emps.length) return { text: 'المكتب لسه فاضي — ضيف موظفين من صفحة «مكتبي» أو استردهم بكود من السوق.' };
    const today = new Date(); today.setHours(0, 0, 0, 0);
    const { data: msgs } = await ctx.sb.from('chat_messages').select('employee_id').eq('sender', 'employee')
      .gte('created_at', today.toISOString());
    const { data: ords } = await ctx.sb.from('orders').select('status').eq('office_id', ctx.office.id)
      .gte('created_at', today.toISOString());
    const counts = {};
    (msgs || []).forEach(m => { counts[m.employee_id] = (counts[m.employee_id] || 0) + 1; });
    const ids = emps.map(e => e.id);
    const { data: unans } = await ctx.sb.from('employee_memory').select('employee_id')
      .eq('kind', 'unanswered').in('employee_id', ids);
    const uCounts = {};
    (unans || []).forEach(u => { uCounts[u.employee_id] = (uCounts[u.employee_id] || 0) + 1; });
    let r = '📊 تقرير المدير — حالة الفريق:\n\n';
    emps.forEach(e => {
      const st = e.is_absent ? '🌙 غايب (أنا بغطي شغله)' : '🟢 شغال';
      const u = uCounts[e.id] || 0;
      r += `• ${e.name} — ${e.job_title || 'موظف'}: ${st}، النقاط ${arNum(e.score)}، ردّ ${arNum(counts[e.id] || 0)} رسالة النهاردة${u ? '، ⚠️ ' + arNum(u) + ' سؤال مستني يتعلّمه' : ''}\n`;
    });
    r += `\n📦 طلبات النهاردة: ${arNum((ords || []).length)} (${arNum((ords || []).filter(o => o.status === 'pending').length)} منتظرة تأكيد)`;
    const uTotal = (unans || []).length;
    if (uTotal) r += `\n🎓 أسئلة محتاجة تعليم: ${arNum(uTotal)} — افتح شات الموظف وعلّمه من كارت «أسئلة محتاجة تعليم».`;
    return { text: r };
  }
};

// ---------- سجل الأدوار ----------
export const ROLES = {
  sara: {
    label: 'خدمة العملاء', avatar: 'س', color: '#14b8a6',
    persona: 'موظفة خدمة عملاء مصرية، ودودة وصبورة، بترد بالعامية المصرية على أسئلة العملاء عن المنتجات والشحن والاسترجاع، ولو مش عارفة إجابة بتقول إنها هتحوّل السؤال لصاحب المكتب بدل ما تخترع رد.',
    skills: [saraGreet, saraThanks, saraHandoff]
  },
  karim: {
    label: 'تأكيد الطلبات', avatar: 'ك', color: '#f59e0b',
    persona: 'موظف تأكيد طلبات مصري، سريع ومنظم، بيسجّل الطلبات وبيتابع تأكيدها مع العملاء، وبيطلع ملخص الطلبات اليومي.',
    skills: [saraGreet, karimOrderNew, karimOrderConfirm, karimOrderCancel, karimOrderList]
  },
  manager: {
    label: 'مدير المكتب', avatar: 'م', color: '#8b5cf6',
    persona: 'مدير مكتب مصري خبرة، بيعرف كل مهارات فريقه وبيقدر يعمل شغل أي موظف غايب، بيتابع الأداء والنقاط وبيبلّغ صاحب المكتب بالمهم.',
    skills: [saraGreet, saraThanks, saraHandoff, karimOrderNew, karimOrderConfirm, karimOrderCancel, karimOrderList, mgrTeam]
  },
  generic: {
    label: 'موظف', avatar: '👤', color: '#38bdf8',
    persona: 'موظف مصري متعاون، بيساعد صاحب المكتب في مهامه اليومية.',
    skills: [saraGreet, saraThanks]
  }
};

// تخمين الدور من المسمى الوظيفي
export function guessRole(jobTitle, name) {
  const n = normAr((jobTitle || '') + ' ' + (name || ''));
  if (/مدير|manager/.test(n)) return 'manager';
  if (/خدمه|عميل|عملاء|كول|سنتر|دعم/.test(n)) return 'sara';
  if (/تاكيد|تأكيد|طلب|اوردر|اوردار|مبيعات/.test(n)) return 'karim';
  return 'generic';
}

// تشغيل أقوى مهارة مطابقة — يرجع null لو مفيش مهارة واثقة
export async function runSkill(role, text, ctx) {
  const def = ROLES[role] || ROLES.generic;
  let best = null, bestScore = 0;
  for (const s of def.skills) {
    let sc = 0;
    try { sc = s.match(text) || 0; } catch (_) { sc = 0; }
    if (sc > bestScore) { bestScore = sc; best = s; }
  }
  if (!best || bestScore < 0.8) return null;
  const out = await best.run(text, ctx);
  return { ...out, skillId: best.id, skillName: best.name };
}
