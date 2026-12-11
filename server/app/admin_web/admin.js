'use strict';
// UZARO web admin panel: vanilla JS over the /v1/admin API with the X-Admin-Key header.
// Every server value goes through esc() before it reaches innerHTML.

const ROLE_RANK = { viewer: 0, support: 1, finance: 2, owner: 3 };
const ROLE_LABEL = { viewer: "Kuzatuvchi", support: "Moderator", finance: "Moliya", owner: "Egasi" };
const AD_STATUS = {
  pending_review: ['Tekshiruvda', 'warn'], awaiting_payment: ["To'lov kutilmoqda", 'info'],
  approved: ['Tasdiqlangan', 'ok'], rejected: ['Rad etilgan', 'bad'],
  active: ["Faol (ko'rsatilmoqda)", 'ok'], expired: ["Muddati o'tgan", 'gold'],
};
// Ads page tabs: approved ads split into the ones being shown now and the finished ones.
const AD_TABS = ['pending_review', 'awaiting_payment', 'active', 'expired', 'rejected'];
const adShowing = (ad) => ad.status === 'approved' && ad.ends_at && new Date(ad.ends_at) > new Date();
// Interest topics of hub ads (server: app.services.interests.TOPICS).
const TOPIC_LABEL = {
  taxi: 'Taksi', pharmacy: 'Dorixona', hotel: 'Mehmonxona', doctor: 'Shifokor', car_service: 'Avtoservis', bank: 'Bank',
  travel: 'Sayohat', food: 'Taom', shops: "Do'konlar", movies: 'Kino', music: 'Musiqa', games: "O'yinlar", gifts: "Sovg'alar",
  tech: 'Texnika', fashion: 'Kiyim', beauty: "Go'zallik", education: "Ta'lim", real_estate: "Ko'chmas mulk", sport: 'Sport', kids: 'Bolalar',
};
const MAX_AD_TOPICS = 3;
const topicPills = (topics) => (topics?.length ? topics.map((t) => `<span class="pill info">${esc(TOPIC_LABEL[t] || t)}</span>`).join(' ') : '<span class="muted">Mavzu yo\'q</span>');
const ctr = (views, clicks) => (views ? `${((100 * clicks) / views).toFixed(1)}%` : '—');
const SHOP_STATUS = {
  pending: ['Tekshiruvda', 'warn'], awaiting_payment: ["To'lov kutilmoqda", 'info'], approved: ['Faol', 'ok'],
  rejected: ['Rad etilgan', 'bad'], closed: ['Yopilgan', 'bad'], close_requested: ['Yopish so\'ralgan', 'gold'],
};
const ERRORS = {
  ADMIN_KEY_INVALID: "Admin kaliti noto'g'ri", LOGIN_INVALID: "Login yoki parol noto'g'ri",
  LOGIN_DENIED: "Kirish Telegramda rad etildi", LOGIN_NOT_CONFIRMED: "Kirish Telegramda tasdiqlanmadi (90 soniya o'tdi). Qayta urinib ko'ring.",
  LOGIN_PENDING: "Telegramdagi oldingi so'rov hali kutilmoqda: uni tasdiqlang yoki rad eting", TWO_FACTOR_UNAVAILABLE: "Telegramga tasdiqlash so'rovi yuborilmadi. Birozdan keyin urinib ko'ring.", LOGIN_TAKEN: 'Bu login band', ADMIN_KEY_REQUIRED: 'Admin kaliti kerak', ADMIN_ROLE_INSUFFICIENT: "Bu amal uchun huquqingiz yetmaydi",
  RATE_LIMITED: "Juda ko'p urinish. 15 daqiqadan keyin qayta urining.", RECEIPT_REQUIRED: "To'lov cheki yuklanmagan",
  AD_NOT_PENDING_REVIEW: 'Reklama tekshiruv holatida emas', AD_NOT_EXPIRED: "Faqat muddati o'tgan reklamani o'chirish mumkin",
  AD_NOT_APPROVED: 'Faqat tasdiqlangan reklamani uzaytirish mumkin', SHOP_NOT_REVIEWABLE: "Bu do'konni hozir tekshirib bo'lmaydi",
  NETWORK: "Internet aloqasi yo'q. Ulanishni tekshirib, qayta urinib ko'ring.",
  ADMIN_NAME_TAKEN: 'Bu nom band', HTTP_422: "Maydonlarni tekshiring", CANNOT_CHANGE_OWN_ACCESS: "O'zingizning huquqingizni o'chira olmaysiz", VALIDATION_FAILED: "Maydonlarni tekshiring",
};

// In-app browsers (Telegram, Android WebView) often have no sessionStorage: reading it throws, so the session
// simply isn't remembered there instead of breaking the whole panel.
const store = {
  get(k) { try { return window.sessionStorage.getItem(k); } catch (_) { return null; } },
  set(k, v) { try { window.sessionStorage.setItem(k, v); } catch (_) { /* not remembered */ } },
  remove(k) { try { window.sessionStorage.removeItem(k); } catch (_) { /* nothing stored */ } },
};
const state = { key: store.get('uzaroAdminKey') || '', me: null, summary: {} };
const $ = (sel) => document.querySelector(sel);
const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const som = (n) => `${Number(n || 0).toLocaleString('uz-UZ').replace(/,/g, ' ')} so'm`;
const date = (iso) => (iso ? new Date(iso).toLocaleString('uz-UZ', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : '—');
const can = (role) => state.me && ROLE_RANK[state.me.role] >= ROLE_RANK[role];
const pill = (map, key) => { const [label, tone] = map[key] || [key, 'info']; return `<span class="pill ${tone}">${esc(label)}</span>`; };
const person = (p) => (p ? `${esc(`${p.first_name} ${p.last_name}`.trim() || '—')}${p.username ? ` · @${esc(p.username)}` : ''}${p.phone ? ` · ${esc(p.phone)}` : ''}` : '<span class="muted">Profil ulashilmagan</span>');

class ApiError extends Error {
  constructor(code, status) { super(code); this.code = code; this.status = status; }
}

async function api(path, { method = 'GET', body, raw = false } = {}) {
  let res;
  try {
    res = await fetch(path, {
      method,
      headers: { 'X-Admin-Key': state.key, ...(body ? { 'Content-Type': 'application/json' } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    });
  } catch (_) {
    // Phones drop off the network often: say so instead of a bare "Failed to fetch".
    throw new ApiError('NETWORK', 0);
  }
  if (res.status === 401) { logout(); throw new ApiError('ADMIN_KEY_INVALID', 401); }
  if (!res.ok) {
    let code = `HTTP_${res.status}`;
    try { const data = await res.json(); code = data?.error?.code || data?.detail?.code || data?.code || code; } catch (_) { /* not JSON */ }
    if (res.status === 429) code = 'RATE_LIMITED';
    throw new ApiError(code, res.status);
  }
  if (raw) return res;
  return res.status === 204 ? null : res.json();
}

function toast(text, bad = false) {
  const el = $('#toast');
  el.textContent = text;
  el.className = `toast${bad ? ' bad' : ''}`;
  el.hidden = false;
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => { el.hidden = true; }, 3200);
}

const errorText = (e) => ERRORS[e.code] || `Xatolik: ${e.code || e.message}`;

async function run(action, success) {
  try { const result = await action(); if (success) toast(success); return result; } catch (e) { toast(errorText(e), true); return undefined; }
}

// ------------------------------------------------------------------ modal

// On a phone the first field would pop the keyboard over half the sheet: focus the dialog itself instead.
const isTouch = () => window.matchMedia('(pointer: coarse)').matches;

function openModal(title, html) {
  if ($('#modal').hidden) openModal.returnFocus = document.activeElement;
  $('#modal-title').textContent = title;
  $('#modal-body').innerHTML = html;
  $('#modal-body').scrollTop = 0;
  $('#modal').hidden = false;
  document.body.classList.add('lock');
  if (isTouch()) $('#modal-close').focus({ preventScroll: true });
  else $('#modal-body').querySelector('input, textarea, select, button')?.focus();
  return $('#modal-body');
}
function closeModal() {
  $('#modal').hidden = true;
  $('#modal-body').querySelectorAll('img[data-blob]').forEach((img) => URL.revokeObjectURL(img.src));
  $('#modal-body').innerHTML = '';
  if (!$('#side').classList.contains('open')) document.body.classList.remove('lock');
  openModal.returnFocus?.focus?.({ preventScroll: true });
  openModal.returnFocus = null;
}

function askReason(title, placeholder) {
  return new Promise((resolve) => {
    const body = openModal(title, `
      <div class="field"><label for="reason">Sabab</label><textarea id="reason" minlength="3" maxlength="256" placeholder="${esc(placeholder)}"></textarea>
      <small>Foydalanuvchiga ko'rsatiladi. Kamida 3 belgi.</small></div>
      <div class="toolbar"><button class="btn bad" id="reason-ok" type="button">Tasdiqlash</button><button class="btn" id="reason-cancel" type="button">Bekor qilish</button></div>`);
    body.querySelector('#reason-ok').onclick = () => {
      const value = body.querySelector('#reason').value.trim();
      if (value.length < 3) { toast('Sabab kamida 3 belgi', true); return; }
      closeModal(); resolve(value);
    };
    body.querySelector('#reason-cancel').onclick = () => { closeModal(); resolve(null); };
  });
}

// Free extension of an approved ad: 1-30 days, counted from its end (or from now once it has expired).
function askDays() {
  return new Promise((resolve) => {
    const body = openModal('Reklama muddatini uzaytirish', `
      <div class="field"><label for="ext-days">Necha kun qo'shilsin</label><input id="ext-days" type="number" min="1" max="30" step="1" value="7">
      <small>Bepul qo'shiladi. Muddati o'tgan reklama hozirdan boshlab yana ko'rsatiladi.</small></div>
      <div class="toolbar"><button class="btn primary" id="ext-ok" type="button">Uzaytirish</button><button class="btn" id="ext-no" type="button">Bekor qilish</button></div>`);
    body.querySelector('#ext-ok').onclick = () => {
      const days = Number(body.querySelector('#ext-days').value);
      if (!Number.isInteger(days) || days < 1 || days > 30) { toast("1 dan 30 gacha kun kiriting", true); return; }
      closeModal(); resolve(days);
    };
    body.querySelector('#ext-no').onclick = () => { closeModal(); resolve(null); };
  });
}

function confirmBox(title, text, okLabel = 'Ha') {
  return new Promise((resolve) => {
    const body = openModal(title, `<p class="pre-line">${esc(text)}</p><div class="toolbar"><button class="btn primary" id="c-ok" type="button">${esc(okLabel)}</button><button class="btn" id="c-no" type="button">Bekor qilish</button></div>`);
    body.querySelector('#c-ok').onclick = () => { closeModal(); resolve(true); };
    body.querySelector('#c-no').onclick = () => { closeModal(); resolve(false); };
  });
}

async function showReceipt(path) {
  const res = await run(() => api(path, { raw: true }));
  if (!res) return;
  const url = URL.createObjectURL(await res.blob());
  openModal("To'lov cheki", `<img class="receipt" data-blob src="${url}" alt="To'lov cheki">`);
}

function mediaHtml(type, url) {
  if (!url) return '<span class="muted">Media yo\'q</span>';
  if (type === 'video' && /\.mp4($|\?)/i.test(url)) return `<video src="${esc(url)}" muted controls preload="metadata"></video>`;
  if (type === 'video') return `<a href="${esc(url)}" target="_blank" rel="noopener">Videoni ochish ↗</a>`;
  return `<img src="${esc(url)}" alt="" loading="lazy">`;
}

// ------------------------------------------------------------------ pages

// `short` labels the phone's bottom bar, where a full title does not fit.
const PAGES = {
  dashboard: { title: 'Bosh sahifa', short: 'Asosiy', role: 'viewer', render: renderDashboard },
  ads: { title: 'Reklamalar', short: 'Reklama', role: 'viewer', render: renderAds, count: 'ads_pending' },
  shops: { title: 'Biznes profillar', short: "Do'konlar", role: 'viewer', render: renderShops, count: 'shops_pending' },
  places: { title: "Hudud ma'lumotnomasi", role: 'viewer', render: (el, arg) => renderPlaces(el, arg) }, // admin_places.js
  movies: { title: 'Kinolar', role: 'viewer', render: (el, arg) => renderMovies(el, arg) }, // admin_movies.js
  music: { title: 'Musiqa', role: 'viewer', render: (el, arg) => renderMusic(el, arg) }, // admin_music.js
  gifts: { title: "Sovg'alar", role: 'viewer', render: (el, arg) => renderGifts(el, arg) }, // admin_gifts.js
  banned: { title: 'Taqiqlangan kanallar', role: 'viewer', render: (el) => renderBanned(el) }, // admin_banned.js
  quick: { title: 'Tezkor havolalar', role: 'viewer', render: (el) => renderQuickLinks(el) }, // admin_quick_links.js
  ai: { title: 'UZARO AI', role: 'viewer', render: (el) => renderAi(el) }, // admin_ai.js
  games: { title: "O'yinlar va musobaqalar", role: 'viewer', render: (el, arg) => renderGames(el, arg) }, // admin_games.js
  users: { title: 'Foydalanuvchilar', short: 'Odamlar', role: 'support', render: renderUsers },
  settings: { title: 'Sozlamalar', role: 'viewer', render: renderSettings },
  admins: { title: 'Adminlar', role: 'owner', render: renderAdmins },
  audit: { title: 'Audit jurnali', role: 'owner', render: renderAudit },
};

function renderNav() {
  const current = location.hash.slice(1).split('/')[0] || 'dashboard';
  $('#nav').innerHTML = Object.entries(PAGES).filter(([, p]) => can(p.role)).map(([id, p]) => {
    const n = p.count ? state.summary[p.count] || 0 : 0;
    return `<a href="#${id}" ${id === current ? 'aria-current="page"' : ''}>${icon(id)}<span class="nav-label">${esc(p.title)}</span>${n ? `<span class="count">${n}</span>` : ''}</a>`;
  }).join('');
  renderBottomNav(); // admin_shell.js
}

const SKELETON = '<div class="skeleton-page" aria-label="Yuklanmoqda"><div class="sk sk-row"></div><div class="sk-grid"><div class="sk"></div><div class="sk"></div><div class="sk"></div></div><div class="sk sk-tall"></div></div>';

async function route() {
  const [id, arg] = location.hash.slice(1).split('/');
  const page = PAGES[id] && can(PAGES[id].role) ? PAGES[id] : PAGES.dashboard;
  const changed = route.last !== id;
  route.last = id;
  $('#page-title').textContent = page.title;
  document.title = `${page.title} · UZARO Admin`;
  $('#top-actions').innerHTML = '';
  closeDrawer(); // admin_shell.js
  $('#refresh').classList.add('spinning');
  state.summary = (await run(() => api('/v1/admin/review/summary'))) || state.summary;
  renderNav();
  if (changed) { $('#page').innerHTML = SKELETON; window.scrollTo({ top: 0 }); }
  try { await page.render($('#page'), arg); } catch (e) {
    $('#page').innerHTML = `<div class="empty">${esc(errorText(e))}<div><button class="btn gap-top" type="button" id="retry">Qayta urinish</button></div></div>`;
    $('#retry').onclick = () => route();
  }
  $('#refresh').classList.remove('spinning');
}

// dashboard

function barChart(points, key, gold, format) {
  const w = 600; const h = 170; const pad = 22;
  const max = Math.max(1, ...points.map((p) => p[key]));
  const step = (w - pad) / points.length;
  const bars = points.map((p, i) => {
    const bh = ((h - pad - 8) * p[key]) / max;
    return `<rect class="bar${gold ? ' gold' : ''}" x="${pad + i * step + 1}" y="${h - pad - bh}" width="${Math.max(2, step - 3)}" height="${bh}" rx="2"><title>${esc(p.date)}: ${esc(format(p[key]))}</title></rect>`;
  }).join('');
  const labels = [0, Math.floor(points.length / 2), points.length - 1].map((i) =>
    `<text x="${pad + i * step}" y="${h - 6}">${esc(points[i].date.slice(5))}</text>`).join('');
  return `<svg viewBox="0 0 ${w} ${h}" role="img"><line class="grid" x1="${pad}" x2="${w}" y1="${h - pad}" y2="${h - pad}"/>
    <text x="0" y="12">${esc(format(max))}</text>${bars}${labels}</svg>`;
}

const gb = (bytes) => `${(bytes / 1024 ** 3).toFixed(1)} GB`;

/** Server disk card: free space, with a bar that turns amber at 85% and red at 95% full. */
function diskKpi(disk) {
  if (!disk) return '';
  const pct = Math.round((disk.used_bytes / disk.total_bytes) * 100);
  const level = pct >= 95 ? 'bad' : pct >= 85 ? 'warn' : 'ok';
  return `<div class="kpi disk ${level}"><span class="label">Serverda bo'sh joy</span><span class="value">${gb(disk.free_bytes)}</span>
    <progress class="disk-bar" max="100" value="${pct}" aria-label="Disk band: ${pct}%"></progress>
    <span class="sub">${pct}% band · ${gb(disk.used_bytes)} / ${gb(disk.total_bytes)}</span></div>`;
}

async function renderDashboard(el) {
  const [s, activity, interests] = await Promise.all([api('/v1/admin/stats'), api('/v1/admin/activity'), api('/v1/admin/interests')]);
  const sum = state.summary;
  const shopsActive = s.shops.approved || 0;
  el.innerHTML = `
    <div class="kpis">
      <div class="kpi lead"><span class="label">Foydalanuvchilar</span><span class="value">${s.users.total}</span><span class="sub">+${s.users.new_7d} oxirgi 7 kunda</span></div>
      <div class="kpi"><span class="label">Faol biznes profillar</span><span class="value">${shopsActive}</span><span class="sub">${s.products_active} ta mahsulot sotuvda</span></div>
      <div class="kpi"><span class="label">Hozir ko'rsatilayotgan reklama</span><span class="value">${s.ads_live}</span><span class="sub">${s.ads.approved || 0} ta tasdiqlangan jami</span></div>
      <div class="kpi money"><span class="label">Tushum (tasdiqlangan)</span><span class="value">${esc(som(s.revenue_uzs.total))}</span><span class="sub">Reklama ${esc(som(s.revenue_uzs.ads))} · Do'kon ${esc(som(s.revenue_uzs.shops))}</span></div>
      ${diskKpi(s.disk)}
    </div>
    <div class="queues">
      ${queue('#ads', 'Reklama tekshiruvi', sum.ads_pending)}
      ${queue('#shops', "Do'kon tekshiruvi", sum.shops_pending)}
      ${queue('#shops/close_requested', "Yopish so'rovlari", sum.shops_closing)}
      ${queue('#ads/awaiting_payment', "To'lov kutilayotgan reklama", s.ads.awaiting_payment || 0, true)}
    </div>
    <div class="charts">
      <div class="card chart"><h3>Yangi foydalanuvchilar — 30 kun</h3>${barChart(s.daily, 'new_users', false, (v) => `${v} ta`)}</div>
      <div class="card chart"><h3>Reklama tushumi — 30 kun</h3>${barChart(s.daily, 'ad_income_uzs', true, som)}</div>
    </div>
    ${activityHtml(activity)}
    ${interestsHtml(interests)}`;
}

// What the audience is interested in (learnt by the AI ads engine) and how ads on each topic perform.
function interestsHtml(data) {
  const max = Math.max(1, ...data.topics.map((t) => t.users));
  const rows = data.topics.map((t) => `<tr><td>${esc(TOPIC_LABEL[t.topic] || t.topic)}</td>
      <td><progress class="meter" max="${max}" value="${t.users}" aria-label="${t.users} kishi"></progress></td>
      <td class="num"><b>${t.users}</b></td><td class="num">${t.ads}</td><td class="num">${t.views}</td><td class="num">${t.clicks}</td><td class="num">${t.ctr ? `${t.ctr}%` : '—'}</td></tr>`).join('');
  return `<div class="card"><h3>AI reklama: foydalanuvchilar qiziqishlari</h3>
    <p class="muted">${data.profiled_users} kishining qiziqishi aniqlangan. Faqat Töplam bo'limidagi harakatlar va reklama bosishlari hisobga olinadi, chatlar o'qilmaydi.</p>
    <div class="table-wrap"><table><thead><tr><th>Mavzu</th><th></th><th class="num">Qiziqqanlar</th><th class="num">Faol reklama</th><th class="num">Ko'rish</th><th class="num">Bosish</th><th class="num">CTR</th></tr></thead>
    <tbody>${rows}</tbody></table></div></div>`;
}

const ACTIVITY_LABEL = { app_open: 'Ilovani ochganlar', hub_open: "Töplam bo'limini ko'rganlar", movies_open: "Kino bo'limini ko'rganlar" };

function activityHtml(a) {
  const rows = Object.entries(ACTIVITY_LABEL).map(([k, label]) => {
    const t = a.totals[k];
    return `<tr><td>${esc(label)}</td><td class="num"><b>${t.day}</b></td><td class="num">${t.week}</td><td class="num">${t.month}</td><td class="num">${t.year}</td></tr>`;
  }).join('');
  return `<div class="card"><h3>Faol foydalanuvchilar (har biri bir marta sanaladi)</h3><div class="table-wrap"><table>
      <thead><tr><th></th><th class="num">Bugun</th><th class="num">7 kun</th><th class="num">30 kun</th><th class="num">1 yil</th></tr></thead><tbody>${rows}</tbody></table></div></div>
    <div class="charts">
      <div class="card chart"><h3>Kunlik faol foydalanuvchilar — 30 kun</h3>${barChart(a.daily, 'app_open', false, (v) => `${v} kishi`)}</div>
      <div class="card chart"><h3>Töplam bo'limini kunlik ko'rganlar — 30 kun</h3>${barChart(a.daily, 'hub_open', true, (v) => `${v} kishi`)}</div>
    </div>`;
}

function queue(href, label, n, info = false) {
  return `<a class="queue${n ? '' : ' zero'}${info ? ' info' : ''}" href="${href}"><span>${esc(label)}</span><b>${n || 0}</b></a>`;
}

// ads

async function renderAds(el, status = 'pending_review') {
  const ads = await api(`/v1/admin/ads?status=${encodeURIComponent(status)}&limit=200`);
  const tabs = AD_TABS.map((k) => `<button class="tab" data-status="${k}" aria-pressed="${k === status}">${esc(AD_STATUS[k][0])}</button>`).join('');
  el.innerHTML = `<div class="tabs">${tabs}</div>` + (ads.length ? `<div class="grid-cards">${ads.map(adCard).join('')}</div>` : '<div class="empty">Bu holatda reklama yo\'q</div>');
  el.querySelectorAll('.tab').forEach((b) => { b.onclick = () => { location.hash = `ads/${b.dataset.status}`; }; });
  el.querySelectorAll('[data-act]').forEach((b) => {
    b.onclick = () => (b.dataset.act === 'topics' ? editAdTopics(b.dataset.id, b.dataset.topics, status) : adAction(b.dataset.act, b.dataset.id, status));
  });
}

// Which interests an ad is shown to: the advertiser's pick or the automatic guess, corrected here.
function editAdTopics(id, current, status) {
  const chosen = new Set((current || '').split(',').filter(Boolean));
  const boxes = Object.entries(TOPIC_LABEL).map(([k, label]) =>
    `<label class="check"><input type="checkbox" value="${k}" ${chosen.has(k) ? 'checked' : ''}> ${esc(label)}</label>`).join('');
  const body = openModal('Reklama qiziqishlari', `<p class="muted">Reklama shu mavzularga qiziqqan foydalanuvchilarga ko'proq ko'rsatiladi. Ko'pi bilan ${MAX_AD_TOPICS} ta.</p>
    <div class="checks">${boxes}</div>
    <div class="toolbar"><button class="btn primary" id="t-ok" type="button">Saqlash</button><button class="btn" id="t-no" type="button">Bekor qilish</button></div>`);
  body.querySelector('#t-no').onclick = closeModal;
  body.querySelector('#t-ok').onclick = async () => {
    const topics = [...body.querySelectorAll('input:checked')].map((i) => i.value);
    if (topics.length > MAX_AD_TOPICS) { toast(`Ko'pi bilan ${MAX_AD_TOPICS} ta mavzu`, true); return; }
    const ok = await run(() => api(`/v1/admin/ads/${id}/topics`, { method: 'PUT', body: { topics } }), 'Qiziqishlar saqlandi');
    if (ok) { closeModal(); location.hash = `ads/${status}`; route(); }
  };
}

function adCard(ad) {
  const support = can('support');
  return `<article class="item">
    <div class="media">${mediaHtml(ad.media_type, ad.media_url)}</div>
    <div class="body">
      <div class="toolbar">${pill(AD_STATUS, ad.status === 'approved' ? (adShowing(ad) ? 'active' : 'expired') : ad.status)}<span class="pill gold">${esc(som(ad.price_uzs))}</span></div>
      <h4>${ad.title ? esc(ad.title) : '<span class="muted">Sarlavhasiz</span>'}</h4>
      ${ad.text ? `<p class="text">${esc(ad.text)}</p>` : ''}
      <dl class="facts">
        <dt>Hududlar</dt><dd>${esc(ad.regions.join(', '))}</dd>
        <dt>Qiziqishlar</dt><dd>${topicPills(ad.topics)}</dd>
        ${ad.status === 'approved' ? `<dt>Natija</dt><dd>${ad.views} ko'rish · ${ad.clicks} bosish · CTR ${esc(ctr(ad.views, ad.clicks))}</dd>` : ''}
        <dt>Muddat</dt><dd>${ad.days} kun</dd>
        ${ad.paid_from_wallet ? `<dt>To'lov</dt><dd>UZARO balansidan to'langan</dd>` : ''}
        ${ad.link_url ? `<dt>Havola</dt><dd><a href="${esc(ad.link_url)}" target="_blank" rel="noopener">${esc(ad.link_url)}</a></dd>` : ''}
        <dt>Yuborilgan</dt><dd>${esc(date(ad.created_at))}</dd>
        ${ad.ends_at ? `<dt>Tugaydi</dt><dd>${esc(date(ad.ends_at))}</dd>` : ''}
        ${ad.reject_reason ? `<dt>Sabab</dt><dd>${esc(ad.reject_reason)}</dd>` : ''}
      </dl>
    </div>
    <div class="actions">
      ${ad.has_receipt && support ? `<button class="btn" data-act="receipt" data-id="${esc(ad.id)}">Chekni ko'rish</button>` : ''}
      ${support ? `<button class="btn" data-act="topics" data-id="${esc(ad.id)}" data-topics="${esc((ad.topics || []).join(','))}">Qiziqishlar</button>` : ''}
      ${ad.status === 'pending_review' && support ? `<button class="btn ok" data-act="approve" data-id="${esc(ad.id)}">Tasdiqlash</button><button class="btn bad" data-act="reject" data-id="${esc(ad.id)}">Rad etish</button>` : ''}
      ${ad.status === 'approved' && support ? `<button class="btn ok" data-act="extend" data-id="${esc(ad.id)}">Muddatni uzaytirish</button>` : ''}
      ${adShowing(ad) && support ? `<button class="btn bad" data-act="stop" data-id="${esc(ad.id)}">To'xtatish</button>` : ''}
      ${ad.status === 'approved' && !adShowing(ad) && support ? `<button class="btn bad" data-act="delete" data-id="${esc(ad.id)}">O'chirish</button>` : ''}
    </div>
  </article>`;
}

async function adAction(act, id, status) {
  if (act === 'receipt') return showReceipt(`/v1/admin/ads/${id}/receipt`);
  if (act === 'approve') {
    if (!(await confirmBox('Reklamani tasdiqlash', "To'lov tekshirildimi? Tasdiqlangach reklama darhol ko'rsatila boshlaydi.", 'Tasdiqlash'))) return undefined;
    await run(() => api(`/v1/admin/ads/${id}/approve`, { method: 'POST' }), 'Reklama tasdiqlandi');
  } else if (act === 'extend') {
    const days = await askDays();
    if (!days) return undefined;
    await run(() => api(`/v1/admin/ads/${id}/extend`, { method: 'POST', body: { days } }), `Reklama ${days} kunga uzaytirildi`);
  } else if (act === 'delete') {
    if (!(await confirmBox("Reklamani o'chirish", "Muddati o'tgan reklama butunlay o'chiriladi. Buni qaytarib bo'lmaydi.", "O'chirish"))) return undefined;
    await run(() => api(`/v1/admin/ads/${id}`, { method: 'DELETE' }), "Reklama o'chirildi");
  } else {
    const reason = await askReason(act === 'stop' ? "Reklamani to'xtatish" : 'Reklamani rad etish', 'Masalan: chek summasi mos emas');
    if (!reason) return undefined;
    await run(() => api(`/v1/admin/ads/${id}/reject`, { method: 'POST', body: { reason } }), act === 'stop' ? "Reklama to'xtatildi" : 'Reklama rad etildi');
  }
  location.hash = `ads/${status}`;
  return route();
}

// shops (business profiles)

async function renderShops(el, status = 'pending') {
  if (status.startsWith('id:')) return renderShopDetail(el, status.slice(3));
  const shops = await api(`/v1/admin/shops?status=${encodeURIComponent(status)}&limit=200`);
  const tabs = Object.entries(SHOP_STATUS).map(([k, [label]]) => `<button class="tab" data-status="${k}" aria-pressed="${k === status}">${esc(label)}</button>`).join('');
  const rows = shops.map((s) => `<tr class="clickable" data-id="${esc(s.id)}">
      <td>${s.logo_url ? `<img class="logo" src="${esc(s.logo_url)}" alt="">` : `<span class="logo">${esc((s.name || '?')[0])}</span>`}</td>
      <td><b>${esc(s.name)}</b><br><span class="muted">${esc(s.region)}</span></td>
      <td>${person(s.owner)}</td>
      <td class="num">${s.product_count ?? 0}</td>
      <td class="num">${s.price_uzs ? esc(som(s.price_uzs)) : '<span class="muted">Bepul</span>'}</td>
      <td>${pill(SHOP_STATUS, s.close_requested && s.status !== 'closed' ? 'close_requested' : s.status)}</td>
      <td class="muted">${esc(date(s.created_at))}</td></tr>`).join('');
  el.innerHTML = `<div class="tabs">${tabs}</div>` + (shops.length
    ? `<div class="table-wrap"><table><thead><tr><th></th><th>Do'kon</th><th>Egasi</th><th>Mahsulot</th><th>To'lov</th><th>Holat</th><th>Ochilgan</th></tr></thead><tbody>${rows}</tbody></table></div>`
    : '<div class="empty">Bu holatda do\'kon yo\'q</div>');
  el.querySelectorAll('.tab').forEach((b) => { b.onclick = () => { location.hash = `shops/${b.dataset.status}`; }; });
  el.querySelectorAll('tr[data-id]').forEach((tr) => { tr.onclick = () => { location.hash = `shops/id:${tr.dataset.id}`; }; });
  return undefined;
}

async function renderShopDetail(el, id) {
  const s = await api(`/v1/admin/shops/${encodeURIComponent(id)}`);
  const support = can('support');
  const statusKey = s.close_requested && s.status !== 'closed' ? 'close_requested' : s.status;
  $('#top-actions').innerHTML = '<a class="btn" href="#shops">← Ro\'yxatga</a>';
  el.innerHTML = `
    <div class="card">
      <div class="toolbar">${s.logo_url ? `<img class="logo" src="${esc(s.logo_url)}" alt="">` : `<span class="logo">${esc((s.name || '?')[0])}</span>`}
        <h3 class="flush">${esc(s.name)}</h3>${pill(SHOP_STATUS, statusKey)}${s.price_uzs ? `<span class="pill gold">${esc(som(s.price_uzs))}</span>` : ''}</div>
      <dl class="facts gap-top">
        <dt>Hudud</dt><dd>${esc(s.region)}</dd>
        <dt>Egasi</dt><dd>${person(s.owner)}</dd>
        <dt>Telefon</dt><dd>${esc(s.phone || '—')}</dd>
        <dt>Telegram</dt><dd>${s.telegram ? `@${esc(s.telegram)}` : '—'}</dd>
        <dt>Tavsif</dt><dd>${esc(s.description || '—')}</dd>
        <dt>Ochilgan</dt><dd>${esc(date(s.created_at))}</dd>
        ${s.reject_reason ? `<dt>Rad sababi</dt><dd>${esc(s.reject_reason)}</dd>` : ''}
        ${s.close_requested ? `<dt>Yopish sababi</dt><dd>${esc(s.close_reason || '—')}</dd>` : ''}
      </dl>
      ${support ? `<div class="toolbar gap-top">
        ${s.has_receipt ? '<button class="btn" data-act="receipt">Chekni ko\'rish</button>' : ''}
        ${['pending', 'rejected'].includes(s.status) ? '<button class="btn ok" data-act="approve">Tasdiqlash</button>' : ''}
        ${s.status !== 'closed' && s.status !== 'rejected' ? '<button class="btn bad" data-act="reject">Rad etish</button>' : ''}
        ${s.close_requested && s.status !== 'closed' ? '<button class="btn" data-act="keep">Yopishni rad etish</button>' : ''}
        ${s.status !== 'closed' ? '<button class="btn bad" data-act="close">Do\'konni yopish</button>' : ''}
      </div>` : ''}
    </div>
    <div class="card"><h3>Mahsulotlar (${s.products.length})</h3>
      ${s.products.length ? `<div class="products">${s.products.map((p) => `<div class="product${p.active ? '' : ' off'}">
        ${p.image_url ? `<img src="${esc(p.image_url)}" alt="" loading="lazy">` : `<div class="no-image">Rasm yo'q</div>`}
        <div class="p-body"><b>${esc(p.title)}</b><span class="num">${esc(som(p.price_uzs))}</span>
        <span class="muted">Qoldiq: ${p.stock} · ${p.active ? 'Sotuvda' : 'Yashirilgan'}</span>
        ${support ? `<button class="btn" data-product="${esc(p.id)}" data-active="${p.active}">${p.active ? 'Yashirish' : "Qayta ko'rsatish"}</button>` : ''}</div></div>`).join('')}</div>`
        : '<p class="muted">Hali mahsulot yo\'q</p>'}
    </div>`;
  el.querySelectorAll('[data-act]').forEach((b) => { b.onclick = () => shopAction(b.dataset.act, s.id); });
  el.querySelectorAll('[data-product]').forEach((b) => { b.onclick = () => productVisibility(b.dataset.product, b.dataset.active !== 'true', s.id); });
}

async function shopAction(act, id) {
  const base = `/v1/admin/shops/${id}`;
  if (act === 'receipt') return showReceipt(`${base}/receipt`);
  if (act === 'approve') {
    if (!(await confirmBox("Do'konni tasdiqlash", "Do'kon va uning mahsulotlari ilovada hammaga ko'rinadi.", 'Tasdiqlash'))) return undefined;
    await run(() => api(`${base}/approve`, { method: 'POST' }), "Do'kon tasdiqlandi");
  } else if (act === 'reject') {
    const reason = await askReason("Do'konni rad etish", "Masalan: ma'lumotlar to'liq emas");
    if (!reason) return undefined;
    await run(() => api(`${base}/reject`, { method: 'POST', body: { reason } }), "Do'kon rad etildi");
  } else if (act === 'close') {
    if (!(await confirmBox("Do'konni yopish", "Do'kon butunlay yopiladi, mahsulotlari ilovadan yo'qoladi. Buni qaytarib bo'lmaydi.", 'Yopish'))) return undefined;
    await run(() => api(`${base}/close`, { method: 'POST' }), "Do'kon yopildi");
  } else if (act === 'keep') {
    await run(() => api(`${base}/keep`, { method: 'POST' }), "Yopish so'rovi rad etildi");
  }
  return route();
}

async function productVisibility(id, active, shopId) {
  const reason = await askReason(active ? "Mahsulotni qayta ko'rsatish" : 'Mahsulotni yashirish', active ? 'Masalan: kamchilik tuzatildi' : "Masalan: taqiqlangan mahsulot");
  if (!reason) return;
  await run(() => api(`/v1/admin/products/${id}/visibility`, { method: 'POST', body: { active, reason } }), active ? "Mahsulot qayta ko'rsatildi" : 'Mahsulot yashirildi');
  location.hash = `shops/id:${shopId}`;
  route();
}

// users

// Server codes shown in Uzbek; an unknown code is shown as it came.
const PLATFORM = { android: 'Android', ios: 'iPhone (iOS)', web: 'Veb' };
const TIER = { free: 'Bepul', pro: 'Pro', business: 'Biznes' };
const ENTITLEMENT = { pro: "Pro (mavzular, ko'rinish)", ai_writer: 'AI yozuvchi', business: 'Biznes' };
const ENTITLEMENT_SOURCE = { subscription: 'obuna orqali', override: 'admin bergan' };
const SUB_STATUS = {
  active: 'Faol', cancelled: "Bekor qilingan (muddati tugaguncha ishlaydi)", in_grace: "To'lov kutilmoqda (ishlaydi)",
  billing_retry: "To'lov o'tmadi", paused: "To'xtatilgan", expired: 'Muddati tugagan', refunded: 'Pul qaytarilgan', revoked: 'Bekor qilingan',
};
const uz = (map, code) => esc(map[code] || code || '—');

async function renderUsers(el, arg = '') {
  const [q, pageRaw] = decodeURIComponent(arg).split('|');
  const page = Number(pageRaw || 0);
  const limit = 50;
  const data = await api(`/v1/admin/users?q=${encodeURIComponent(q || '')}&offset=${page * limit}&limit=${limit}`);
  el.innerHTML = `
    <form class="toolbar" id="user-search"><input id="user-q" type="search" placeholder="Ism, @username yoki telefon" value="${esc(q || '')}"><button class="btn primary" type="submit">Qidirish</button>
      <span class="muted">Jami: ${data.total}</span></form>
    ${data.users.length ? `<div class="table-wrap"><table><thead><tr><th class="num">№</th><th>Foydalanuvchi</th><th>Platforma</th><th>Hamyon</th><th>Do'kon</th><th>Reklama</th><th>Ro'yxatdan o'tgan</th></tr></thead><tbody>
      ${data.users.map((u) => `<tr class="clickable" data-id="${esc(u.id)}"><td class="num muted">${Number(u.number) || ''}</td><td>${person(u.profile)}${u.other_installs > 0 ? ` <span class="muted" title="Shu telefon raqamli eski o'rnatishlar bitta qatorga yig'ilgan; qidiruvda alohida ko'rinadi">+${Number(u.other_installs)} eski o'rnatish</span>` : ''}</td><td>${uz(PLATFORM, u.platform)}</td><td class="num">${som(u.wallet_uzs)}</td><td class="num">${u.shops}</td><td class="num">${u.ads}</td><td class="muted">${esc(date(u.created_at))}</td></tr>`).join('')}
    </tbody></table></div>` : '<div class="empty">Foydalanuvchi topilmadi</div>'}
    <div class="pager">${page > 0 ? '<button class="btn" id="prev">← Oldingi</button>' : ''}<span class="muted">${page + 1}-sahifa</span>${(page + 1) * limit < data.total ? '<button class="btn" id="next">Keyingi →</button>' : ''}</div>`;
  el.querySelector('#user-search').onsubmit = (e) => { e.preventDefault(); location.hash = `users/${encodeURIComponent(`${$('#user-q').value.trim()}|0`)}`; };
  el.querySelector('#prev')?.addEventListener('click', () => { location.hash = `users/${encodeURIComponent(`${q || ''}|${page - 1}`)}`; });
  el.querySelector('#next')?.addEventListener('click', () => { location.hash = `users/${encodeURIComponent(`${q || ''}|${page + 1}`)}`; });
  el.querySelectorAll('tr[data-id]').forEach((tr) => { tr.onclick = () => customerDetail(tr.dataset.id); });
}

async function customerDetail(id) {
  const c = await run(() => api(`/v1/admin/customers/${id}`));
  if (!c) return;
  const body = openModal('Foydalanuvchi', `
    <dl class="facts"><dt>ID</dt><dd class="mono">${esc(c.customer_id)}</dd><dt>Tarif</dt><dd>${uz(TIER, c.tier)}</dd><dt>Hudud</dt><dd>${esc(c.region || '—')}</dd>
      <dt>Ro'yxatdan o'tgan</dt><dd>${esc(date(c.created_at))}</dd><dt>Hamyon</dt><dd class="num">${som(c.wallet_uzs)}</dd>
      <dt>AI kreditlar</dt><dd class="num">${c.credits.allowance} limit · ${c.credits.purchased} sotib olingan · ${c.credits.reserved} band</dd></dl>
    ${can('finance') ? `<form id="bonus" class="card stack"><b>Hamyonga bonus (keshbek)</b>
      <div class="form-grid"><div class="field"><label for="bn-amount">Summa (so'm)</label><input id="bn-amount" type="number" min="100" max="5000000" step="100" required></div>
      <div class="field"><label for="bn-reason">Sabab</label><input id="bn-reason" required minlength="3" maxlength="256" placeholder="Keshbek: noyabr aksiyasi"></div></div>
      <button class="btn primary" type="submit">Hamyonga qo'shish</button></form>` : ''}
    <h4>Imkoniyatlar</h4>
    ${c.entitlements.length ? `<ul>${c.entitlements.map((e) => `<li>${uz(ENTITLEMENT, e.entitlement)} · ${uz(ENTITLEMENT_SOURCE, e.source)} · ${esc(date(e.expires_at))} gacha</li>`).join('')}</ul>` : '<p class="muted">Pullik imkoniyat yo\'q</p>'}
    <h4>Obunalar</h4>
    ${c.subscriptions.length ? `<ul>${c.subscriptions.map((s) => `<li>${esc(s.product_id)} · ${uz(SUB_STATUS, s.status)} · ${esc(date(s.expires_at))} gacha</li>`).join('')}</ul>` : '<p class="muted">Obuna yo\'q</p>'}
    <form id="grant" class="card stack"><b>Imkoniyat berish</b>
      <div class="form-grid"><div class="field"><label for="g-ent">Imkoniyat</label><select id="g-ent" required><option value="pro">Pro (mavzular, ko'rinish)</option><option value="ai_writer">AI yozuvchi</option><option value="business">Biznes</option></select></div>
      <div class="field"><label for="g-exp">Qachongacha</label><input id="g-exp" type="date" required></div></div>
      <div class="field"><label for="g-reason">Sabab</label><input id="g-reason" required minlength="5"></div>
      <button class="btn primary" type="submit">Berish</button></form>
    ${can('finance') ? `<form id="credits" class="card stack"><b>AI kreditlarni o'zgartirish</b>
      <div class="form-grid"><div class="field"><label for="cr-amount">Miqdor (+/−)</label><input id="cr-amount" type="number" required></div>
      <div class="field"><label for="cr-ref">Hujjat raqami</label><input id="cr-ref" required pattern="[A-Za-z0-9._:-]+"></div></div>
      <div class="field"><label for="cr-reason">Sabab</label><input id="cr-reason" required minlength="5"></div>
      <button class="btn primary" type="submit">Saqlash</button></form>` : ''}`);
  body.querySelector('#grant').onsubmit = async (e) => {
    e.preventDefault();
    const expires = new Date(`${body.querySelector('#g-exp').value}T23:59:59`).toISOString();
    const ok = await run(() => api(`/v1/admin/customers/${id}/overrides`, { method: 'POST', body: { entitlement: body.querySelector('#g-ent').value.trim(), expires_at: expires, reason: body.querySelector('#g-reason').value.trim() } }), 'Imkoniyat berildi');
    if (ok) { closeModal(); customerDetail(id); }
  };
  body.querySelector('#bonus')?.addEventListener('submit', async (e) => {
    e.preventDefault();
    const payload = { customer_id: id, amount_uzs: Number(body.querySelector('#bn-amount').value), reason: body.querySelector('#bn-reason').value.trim() };
    // The confirmation replaces this modal, so the detail is reopened afterwards either way.
    const yes = await confirmBox('Bonusni tasdiqlang', `${som(payload.amount_uzs)} shu foydalanuvchi hamyoniga qo'shiladi. Qaytarib bo'lmaydi.`, "Qo'shish");
    const done = yes && await run(() => api('/v1/admin/gifts/credit', { method: 'POST', body: payload }));
    if (done) toast(`Qo'shildi. Yangi balans: ${som(done.balance_uzs)}`);
    customerDetail(id);
  });
  body.querySelector('#credits')?.addEventListener('submit', async (e) => {
    e.preventDefault();
    const ok = await run(() => api(`/v1/admin/customers/${id}/credits`, { method: 'POST', body: { amount: Number(body.querySelector('#cr-amount').value), reference: body.querySelector('#cr-ref').value.trim(), reason: body.querySelector('#cr-reason').value.trim() } }), 'Kreditlar yangilandi');
    if (ok) { closeModal(); customerDetail(id); }
  });
}

// settings

async function renderSettings(el) {
  const s = await api('/v1/admin/settings');
  const release = await api('/v1/app/release');
  const owner = can('owner');
  const field = (id, label, value, type = 'text', hint = '') =>
    `<div class="field"><label for="${id}">${esc(label)}</label><input id="${id}" type="${type}" value="${esc(value)}" ${owner ? '' : 'disabled'}>${hint ? `<small>${esc(hint)}</small>` : ''}</div>`;
  el.innerHTML = `
    <form class="card stack" id="settings-form">
      <h3>Narxlar</h3>
      <div class="form-grid">
        ${field('ad_price_per_region_day_uzs', "Reklama: 1 hudud × 1 kun (so'm)", s.ad_price_per_region_day_uzs, 'number')}
        ${field('extra_shop_price_uzs', "Qo'shimcha do'kon narxi (so'm)", s.extra_shop_price_uzs, 'number')}
        ${field('shop_free_limit', "Bepul do'konlar soni", s.shop_free_limit, 'number')}
      </div>
      <h3>Qisqa UZARO username</h3>
      <div class="form-grid">
        ${field('username_price_2_uzs', "2 harfli nom (so'm)", s.username_price_2_uzs, 'number', '0 — sotilmaydi')}
        ${field('username_price_3_uzs', "3 harfli nom (so'm)", s.username_price_3_uzs, 'number', '0 — sotilmaydi')}
        ${field('username_price_4_uzs', "4 harfli nom (so'm)", s.username_price_4_uzs, 'number', "0 — sotilmaydi. 5+ harfli nomlar bepul. Sotib olish: ilova, uzaromessenger.uz/nom va bot.")}
        ${field('badge_price_uzs', "Ism yonidagi belgi, 30 kun (so'm)", s.badge_price_uzs, 'number', "Galochka yoki istalgan emoji. 0 — sotilmaydi.")}
        ${field('welcome_bonus_uzs', "Yangi foydalanuvchiga bonus (so'm)", s.welcome_bonus_uzs, 'number', "Har bir Telegram hisobiga bir marta, hisob tasdiqlanganda. Sovg'a, reklama, belgi, nomga ishlatiladi. 0 — berilmaydi.")}
        ${field('topup_bonus_percent', "Balans to'ldirganda bonus (%)", s.topup_bonus_percent, 'number', "Har bir to'lovga shu foiz qo'shib beriladi: 20 — 100 000 so'm to'lasa, yana 20 000 so'm bonus. Karta, Payme, bot, Google Play, App Store — hammasiga. 0 — o'chiq.")}
      </div>
      <h3>To'lov kartasi</h3>
      <div class="form-grid">
        ${field('ad_payment_card', 'Karta raqami', s.ad_payment_card, 'text', 'Reklama va do\'kon egalari shu kartaga pul o\'tkazadi')}
        ${field('ad_payment_card_holder', 'Karta egasi', s.ad_payment_card_holder)}
      </div>
      <h3>To'lov boti (@UzaroPay_bot)</h3>
      <div class="form-grid">
        ${field('stars_uzs_per_star', "1 Telegram Star = ? so'm", s.stars_uzs_per_star, 'number', "0 — Stars orqali to'lov o'chiq. Summa yuqoriga yaxlitlanadi.")}
        ${field('ton_uzs_per_ton', "1 TON = ? so'm", s.ton_uzs_per_ton, 'number', "0 — TON o'chiq. Kursni vaqti-vaqti bilan yangilab turing.")}
        ${field('ton_wallet', 'TON hamyon manzili', s.ton_wallet, 'text', "To'lovlar shu manzilga keladi. Bo'sh — TON o'chiq.")}
      </div>
      <p class="muted">Karta orqali to'lov yuqoridagi kartadan foydalanadi: foydalanuvchi botga chek yuboradi, «Hamyon» bo'limida tasdiqlaysiz.</p>
      <h3>Kontent bot (kino va musiqa yuklash)</h3>
      <div class="form-grid">
        ${field('content_bot_admins', "Qo'shimcha yuklovchilar (Telegram ID)", s.content_bot_admins, 'text', "Vergul bilan ajrating: 123456789, 987654321. Ular botga kino va qo'shiq yubora oladi. ID ni @userinfobot dan bilish mumkin. Asosiy adminlar server sozlamasida qoladi.")}
      </div>
      <h3>AI reklama (qiziqishga qarab)</h3>
      <div class="form-grid">
        <div class="field"><label for="ads_personalization">Holati</label><select id="ads_personalization" ${owner ? '' : 'disabled'}>
          <option value="1" ${s.ads_personalization ? 'selected' : ''}>Yoqilgan: har kimga qiziqishiga mos reklama</option>
          <option value="0" ${s.ads_personalization ? '' : 'selected'}>O'chirilgan: hammaga navbat bilan</option></select>
          <small>O'chirilganda yangi qiziqishlar yig'ilmaydi.</small></div>
        <div class="field"><label for="ads_topic_picker">"Kimlarga ko'rsatilsin" bo'limi</label><select id="ads_topic_picker" ${owner ? '' : 'disabled'}>
          <option value="1" ${s.ads_topic_picker ? 'selected' : ''}>Yoqilgan: reklama beruvchi o'zi tanlaydi</option>
          <option value="0" ${s.ads_topic_picker ? '' : 'selected'}>O'chirilgan: ilovada ko'rinmaydi</option></select>
          <small>O'chirilganda mavzular reklama matnidan avtomatik aniqlanadi.</small></div>
        ${field('ads_interest_weight', "Qiziqish ta'siri (%)", s.ads_interest_weight, 'number', "0 — oddiy navbat, 100 — faqat qiziqish. Tavsiya: 70. Mos kelmagan reklama ham baribir ko'rinadi.")}
        ${field('ads_interest_half_life_days', 'Qiziqish eskirishi (kun)', s.ads_interest_half_life_days, 'number', "Shuncha kundan keyin eski qiziqish ikki baravar kuchsizlanadi. Tavsiya: 14.")}
      </div>
      <h3>Ilova versiyasi</h3>
      <div class="form-grid">
        ${field('app_version', 'Versiya', s.app_version, 'text', 'Masalan: 1.1.0')}
        ${field('app_build', 'Build raqami', s.app_build, 'number')}
      </div>
      <div class="field"><label for="app_release_notes">Yangiliklar (har qator — alohida band)</label><textarea id="app_release_notes" ${owner ? '' : 'disabled'}>${esc(s.app_release_notes)}</textarea></div>
      <p class="muted">Yuklab olish sahifasi: <a href="/download" target="_blank" rel="noopener">${esc(location.origin)}/download</a> · APK ${release.available ? `joylangan (${(release.size_bytes / 1048576).toFixed(1)} MB)` : 'hali joylanmagan'}</p>
      ${owner ? '<div><button class="btn primary" type="submit">Saqlash</button></div>' : '<p class="muted">Sozlamalarni faqat egasi o\'zgartira oladi.</p>'}
    </form>`;
  el.querySelector('#settings-form').onsubmit = async (e) => {
    e.preventDefault();
    const body = {};
    ['ad_price_per_region_day_uzs', 'extra_shop_price_uzs', 'shop_free_limit', 'app_build', 'ads_personalization', 'ads_topic_picker', 'ads_interest_weight',
      'username_price_2_uzs', 'username_price_3_uzs', 'username_price_4_uzs', 'badge_price_uzs', 'welcome_bonus_uzs', 'topup_bonus_percent', 'stars_uzs_per_star', 'ton_uzs_per_ton'].forEach((k) => { body[k] = Number(el.querySelector(`#${k}`).value || 0); });
    ['ad_payment_card', 'ad_payment_card_holder', 'app_version', 'app_release_notes', 'ton_wallet', 'content_bot_admins'].forEach((k) => { body[k] = el.querySelector(`#${k}`).value.trim(); });
    body.ads_interest_half_life_days = Math.max(1, Number(el.querySelector('#ads_interest_half_life_days').value || 14));
    await run(() => api('/v1/admin/settings', { method: 'PUT', body }), 'Sozlamalar saqlandi');
  };
}

// admins

async function renderAdmins(el) {
  const admins = await api('/v1/admin/admins');
  const roleOptions = (selected) => Object.entries(ROLE_LABEL).map(([k, v]) => `<option value="${k}" ${k === selected ? 'selected' : ''}>${esc(v)}</option>`).join('');
  el.innerHTML = `
    <form class="card toolbar" id="new-admin"><b>Yangi admin</b><input id="na-name" required placeholder="Nomi (lotin harflari)" pattern="[A-Za-z0-9._-]+" class="narrow">
      <select id="na-role" class="narrow">${roleOptions('support')}</select><button class="btn primary" type="submit">Yaratish</button></form>
    <div class="table-wrap"><table><thead><tr><th>Nomi</th><th>Login</th><th>Rol</th><th>Holat</th><th>Yaratilgan</th><th></th></tr></thead><tbody>
      ${admins.map((a) => `<tr><td><b>${esc(a.name)}</b>${a.id === state.me.id ? ' <span class="pill info">Siz</span>' : ''}</td>
        <td>${a.login ? esc(a.login) : '<span class="muted">—</span>'}</td>
        <td><select data-role="${esc(a.id)}" ${a.name === state.me.name ? 'disabled' : ''}>${roleOptions(a.role)}</select></td>
        <td>${a.active ? '<span class="pill ok">Faol</span>' : '<span class="pill bad">O\'chirilgan</span>'}</td>
        <td class="muted">${esc(date(a.created_at))}</td>
        <td class="toolbar"><button class="btn" data-creds="${esc(a.id)}" data-login="${esc(a.login || '')}">Login/parol</button>
          ${a.name === state.me.name ? '' : `<button class="btn ${a.active ? 'bad' : ''}" data-toggle="${esc(a.id)}" data-active="${a.active}">${a.active ? "O'chirish" : 'Yoqish'}</button>`}</td></tr>`).join('')}
    </tbody></table></div>
    <p class="muted">Rollar: Kuzatuvchi — faqat ko'radi; Moderator — reklama va do'konlarni tekshiradi; Moliya — kreditlarni ham o'zgartiradi; Egasi — hammasi, adminlar va sozlamalar.</p>`;
  el.querySelector('#new-admin').onsubmit = async (e) => {
    e.preventDefault();
    const created = await run(() => api('/v1/admin/admins', { method: 'POST', body: { name: $('#na-name').value.trim(), role: $('#na-role').value } }));
    if (!created) return;
    renderAdmins(el);
    if (!created.key) {
      toast(`${created.name} yaratildi: endi «Login/parol» tugmasi bilan kirish ma'lumotini bering`);
      return;
    }
    const body = openModal('Admin yaratildi', `<p><b>${esc(created.name)}</b> uchun kalit. U faqat hozir ko'rsatiladi — nusxa olib, xavfsiz yo'l bilan bering.</p>
      <div class="keybox" id="new-key">${esc(created.key)}</div><button class="btn primary" id="copy-key" type="button">Nusxa olish</button>`);
    body.querySelector('#copy-key').onclick = async () => {
      try { await navigator.clipboard.writeText(created.key); toast('Nusxa olindi'); } catch (_) { getSelection().selectAllChildren(body.querySelector('#new-key')); }
    };
  };
  el.querySelectorAll('[data-role]').forEach((s) => { s.onchange = () => run(() => api(`/v1/admin/admins/${s.dataset.role}`, { method: 'PATCH', body: { role: s.value } }), 'Rol o\'zgartirildi'); });
  el.querySelectorAll('[data-creds]').forEach((b) => {
    b.onclick = () => {
      const body = openModal('Panelga kirish uchun login va parol', `
        <div class="field"><label for="cr-login">Login</label><input id="cr-login" value="${esc(b.dataset.login)}" pattern="[A-Za-z0-9._@+-]+" minlength="3"></div>
        <div class="field"><label for="cr-pass">Yangi parol</label><input id="cr-pass" type="password" minlength="10"><small>Kamida 10 belgi, logindan (telefon raqamidan) farqli. Uzun va tasodifiy parol xavfsizroq.</small></div>
        <button class="btn primary" id="cr-save" type="button">Saqlash</button>`);
      body.querySelector('#cr-save').onclick = async () => {
        const ok = await run(() => api(`/v1/admin/admins/${b.dataset.creds}/credentials`, { method: 'PUT', body: { login: body.querySelector('#cr-login').value.trim(), password: body.querySelector('#cr-pass').value } }), 'Login va parol saqlandi');
        if (ok) { closeModal(); renderAdmins(el); }
      };
    };
  });
  el.querySelectorAll('[data-toggle]').forEach((b) => {
    b.onclick = async () => {
      const active = b.dataset.active !== 'true';
      if (!active && !(await confirmBox("Adminni o'chirish", 'Bu admin kaliti bilan endi kira olmaydi.', "O'chirish"))) return;
      await run(() => api(`/v1/admin/admins/${b.dataset.toggle}`, { method: 'PATCH', body: { active } }), active ? 'Admin yoqildi' : "Admin o'chirildi");
      renderAdmins(el);
    };
  });
}

// audit

const ACTION_LABEL = {
  ad_approved: 'Reklama tasdiqlandi', ad_rejected: 'Reklama rad etildi', shop_approved: "Do'kon tasdiqlandi", shop_rejected: "Do'kon rad etildi",
  shop_closed: "Do'kon yopildi", shop_close_declined: "Yopish so'rovi rad etildi", shop_viewed: "Do'kon ko'rildi", users_listed: "Foydalanuvchilar ko'rildi",
  customer_viewed: "Foydalanuvchi ko'rildi", override_granted: 'Imkoniyat berildi', override_revoked: 'Imkoniyat olib qo\'yildi', credits_adjusted: "Kreditlar o'zgartirildi",
  movie_created: "Kino qo'shildi", movie_updated: 'Kino tahrirlandi', movie_deleted: "Kino o'chirildi", movie_video_started: 'Video yuklash boshlandi', movie_video_published: 'Video bot orqali joylandi',movie_video_deleted: "Video o'chirildi",
  settings_updated: "Sozlamalar o'zgartirildi", admin_login: 'Panelga kirdi', admin_credentials_set: 'Login/parol berildi', admin_created: 'Admin yaratildi', admin_updated: "Admin o'zgartirildi", product_hidden: 'Mahsulot yashirildi', product_shown: "Mahsulot qayta ko'rsatildi",
  place_created: "Joy qo'shildi", place_updated: 'Joy tahrirlandi', place_deleted: "Joy o'chirildi",
};

async function renderAudit(el) {
  const rows = await api('/v1/admin/audit?limit=500');
  if (!rows.length) { el.innerHTML = '<div class="empty">Jurnal bo\'sh</div>'; return; }
  const text = (r) => `${r.actor} ${ACTION_LABEL[r.action] || r.action} ${r.target} ${JSON.stringify(r.details || {})}`.toLowerCase();
  el.innerHTML = `<div class="toolbar"><input id="au-q" type="search" placeholder="Kim, amal yoki obyekt bo'yicha" class="narrow"><span class="muted" id="au-n">${rows.length} ta yozuv</span></div>
    <div class="table-wrap"><table><thead><tr><th>Vaqt</th><th>Kim</th><th>Amal</th><th>Obyekt</th><th>Tafsilot</th></tr></thead><tbody id="au-list">
    ${rows.map((r) => `<tr data-q="${esc(text(r))}"><td class="muted num">${esc(date(r.at))}</td><td>${esc(r.actor)}</td><td>${esc(ACTION_LABEL[r.action] || r.action)}</td>
      <td class="mono wrap">${esc(r.target)}</td><td class="muted wrap">${esc(Object.entries(r.details || {}).map(([k, v]) => `${k}: ${v}`).join(', '))}</td></tr>`).join('')}
  </tbody></table></div>`;
  el.querySelector('#au-q').oninput = (e) => {
    const q = e.target.value.trim().toLowerCase();
    let shown = 0;
    el.querySelectorAll('#au-list tr').forEach((tr) => { tr.hidden = Boolean(q) && !tr.dataset.q.includes(q); if (!tr.hidden) shown += 1; });
    el.querySelector('#au-n').textContent = q ? `${shown} / ${rows.length} ta` : `${rows.length} ta yozuv`;
  };
}

// ------------------------------------------------------------------ session

async function login(key) {
  state.key = key;
  const me = await api('/v1/admin/me');
  const admins = me.role === 'owner' ? await api('/v1/admin/admins') : [];
  state.me = { ...me, id: admins.find((a) => a.name === me.name)?.id };
  store.set('uzaroAdminKey', key);
  $('#login').hidden = true;
  $('#app').hidden = false;
  $('#whoami').innerHTML = `<b>${esc(me.name)}</b>${esc(ROLE_LABEL[me.role] || me.role)}`;
  await route();
}

async function loginWithPassword(loginName, password) {
  const res = await fetch('/v1/admin/login', {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ login: loginName, password }),
  });
  if (!res.ok) {
    let code = res.status === 429 ? 'RATE_LIMITED' : `HTTP_${res.status}`;
    try { code = (await res.json())?.detail?.code || code; } catch (_) { /* not JSON */ }
    throw new ApiError(res.status === 429 ? 'RATE_LIMITED' : code, res.status);
  }
  const { token } = await res.json();
  await login(token);
}

function logout() {
  // A session token dies on the server too; a permanent key is unaffected.
  if (state.key) fetch('/v1/admin/logout', { method: 'POST', headers: { 'X-Admin-Key': state.key } }).catch(() => {});
  state.key = '';
  state.me = null;
  store.remove('uzaroAdminKey');
  if (!$('#modal').hidden) closeModal();
  closeDrawer(); // admin_shell.js
  $('#app').hidden = true;
  $('#login').hidden = false;
  $('#admin-key').value = '';
  $('#admin-password').value = '';
}

document.addEventListener('DOMContentLoaded', () => {
  $('#login-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const err = $('#login-error');
    err.hidden = true;
    const submit = e.target.querySelector('button[type="submit"]');
    const label = submit?.textContent;
    try {
      // A password sign-in may wait for the admin's tap in Telegram (up to 90 s).
      if (submit) { submit.disabled = true; submit.textContent = $('#by-key').hidden ? 'Kutilmoqda… Telegramda tasdiqlang' : 'Kirilmoqda…'; }
      if ($('#by-key').hidden) await loginWithPassword($('#admin-login').value.trim(), $('#admin-password').value);
      else await login($('#admin-key').value.trim());
    } catch (ex) { err.textContent = errorText(ex); err.hidden = false; } finally {
      if (submit) { submit.disabled = false; submit.textContent = label; }
    }
  });
  $('#switch-mode').onclick = () => {
    const byKey = $('#by-key').hidden;
    $('#by-key').hidden = !byKey;
    $('#by-password').hidden = byKey;
    $('#switch-mode').textContent = byKey ? 'Login va parol bilan kirish' : 'Kalit bilan kirish';
  };
  $('#logout').onclick = logout;
  $('#modal-close').onclick = closeModal;
  $('#modal').addEventListener('click', (e) => { if (e.target.id === 'modal') closeModal(); });
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && !$('#modal').hidden) closeModal(); });
  window.addEventListener('hashchange', () => { if (state.me) route(); });
  if (state.key) login(state.key).catch(() => logout()); else logout();
});
