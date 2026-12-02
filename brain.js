// مكتبك — عقل الموظف (مرحلة أولى حقيقية)
// خط الرد: ١) مهارة محلية ٢) قاعدة معرفة المكتب ٣) تصحيحات متعلّمة
// ٤) عقل مجاني تجريبي (Pollinations — بدون مفاتيح) ٥) رد احتياطي + تسجيل سؤال للتعليم
import { ROLES, runSkill, normAr, overlap, tokens } from './skills.js';

const LLM_URL = 'https://text.pollinations.ai/openai';

async function loadMemory(ctx) {
  const { data } = await ctx.sb.from('employee_memory')
    .select('kind, question, content').eq('employee_id', ctx.emp.id)
    .order('created_at', { ascending: false }).limit(30);
  return data || [];
}
async function loadKb(ctx) {
  const { data } = await ctx.sb.from('employee_kb')
    .select('id, topic, answer').eq('employee_id', ctx.emp.id)
    .order('created_at', { ascending: true }).limit(50);
  return data || [];
}
async function saveMemory(ctx, kind, question, content) {
  await ctx.sb.from('employee_memory').insert({
    employee_id: ctx.emp.id, kind, question: question || null, content
  });
}

// بحث قاعدة المعرفة والتصحيحات المتعلّمة
function bestKbHit(text, kb, minScore) {
  let best = null, bs = 0;
  for (const k of kb) {
    const s = overlap(text, k.topic);
    if (s > bs) { bs = s; best = k; }
  }
  return bs >= minScore ? { hit: best, score: bs } : null;
}

// احتواء: نسبة تطابق الكلمات على أساس الجانب الأقصر — للتصحيحات المتعلّمة
function containment(text, topic) {
  const A = new Set(tokens(text)), B = new Set(tokens(topic));
  if (!A.size || !B.size) return 0;
  let hit = 0;
  for (const w of A) if (B.has(w)) hit++;
  return hit / Math.min(A.size, B.size);
}

async function callFreeBrain(ctx, history, kb, mem) {
  const role = ROLES[ctx.emp.role] || ROLES.generic;
  const facts = mem.filter(m => m.kind !== 'unanswered')
    .map(m => '- ' + m.content).slice(0, 12).join('\n');
  const knowledge = kb.map(k => `- س: ${k.topic}\n  ج: ${k.answer}`).slice(0, 15).join('\n');
  const sys =
    `أنت ${ctx.emp.name}، ${role.persona}\n` +
    `قواعد صارمة: رد بالعامية المصرية، باختصار (٣ جمل كحد أقصى)، والتزم بالمعلومات المتاحة فقط. ` +
    `ممنوع تخترع منتجات أو أسعار أو سياسات. لو السؤال مش مغطى في المعلومات، قول إنك هتحوّل لصاحب المكتب.\n` +
    (knowledge ? `معلومات المكتب الرسمية:\n${knowledge}\n` : '') +
    (facts ? `ملاحظات متعلّمة من صاحب المكتب:\n${facts}\n` : '');
  const messages = [{ role: 'system', content: sys }];
  history.slice(-6).forEach(m => messages.push({
    role: m.sender === 'user' ? 'user' : 'assistant', content: m.text
  }));
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 25000);
  try {
    const res = await fetch(LLM_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ model: 'openai', messages, private: true }),
      signal: ctrl.signal
    });
    if (!res.ok) return null; // 402/429/5xx — العقل المجاني مشغول أو وقف
    const data = await res.json();
    const text = data && data.choices && data.choices[0] && data.choices[0].message
      ? String(data.choices[0].message.content || '').trim() : '';
    return text || null;
  } catch (_) {
    return null;
  } finally {
    clearTimeout(timer);
  }
}

// الدالة الرئيسية: ترد على رسالة وترجع { text, source, skillName? }
export async function think(ctx, userText, history) {
  // ١) مهارة محلية (منطق حقيقي)
  try {
    const sk = await runSkill(ctx.emp.role, userText, ctx);
    if (sk && sk.text) {
      if (sk.memory) await saveMemory(ctx, sk.memory.kind, userText, sk.memory.content);
      return { text: sk.text, source: 'skill', skillName: sk.skillName };
    }
  } catch (_) { /* المهارة فشلت — نكمل للي بعدها */ }

  const kb = await loadKb(ctx);
  const mem = await loadMemory(ctx);

  // ٢) قاعدة معرفة المكتب (الصاحب علّمها)
  const kbHit = bestKbHit(userText, kb, 0.45);
  if (kbHit) return { text: kbHit.hit.answer, source: 'kb' };

  // ٣) تصحيح متعلّم لسؤال شبه ده
  const corr = mem.filter(m => m.kind === 'correction')
    .map(m => ({ topic: m.question || '', answer: m.content }));
  let cBest = null, cScore = 0;
  for (const c of corr) {
    const s = containment(userText, c.topic);
    if (s > cScore) { cScore = s; cBest = c; }
  }
  if (cBest && cScore >= 0.5) return { text: cBest.answer, source: 'memory' };

  // ٤) العقل المجاني التجريبي
  const llm = await callFreeBrain(ctx, history, kb, mem);
  if (llm) return { text: llm, source: 'llm' };

  // ٥) احتياطي: سجّل السؤال عشان صاحب المكتب يعلّمه
  await saveMemory(ctx, 'unanswered', userText, 'سؤال محتاج تعليم: ' + userText.slice(0, 140));
  return {
    text: 'سؤال وجيه! 🤔 دي أول مرة تتسأل قدامي، سجّلتها لصاحب المكتب يعلّمني الرد الصح — جرّب تسألني تاني بعد ما يعلّمني.',
    source: 'fallback'
  };
}

export const SOURCE_LABELS = {
  skill: '⚙️ مهارة حقيقية (منطق المنصة)',
  kb: '📚 من قاعدة معرفة المكتب',
  memory: '🎓 من حاجة اتعلّمها',
  llm: '🧠 عقل تجريبي مجاني — الرد مش مضمون',
  fallback: '📝 سؤال جديد اتسجّل للتعليم'
};
