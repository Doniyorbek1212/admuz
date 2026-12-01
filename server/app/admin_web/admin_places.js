'use strict';
// "Hudud ma'lumotnomasi" page: the hub's Region directory (taxi, pharmacy, clinic...). Places come from the
// OpenStreetMap import or are added here; an imported place can only be hidden, since a deleted one would come back
// on the next import. Filters live in the hash (#places/region=Namangan&category=food&page=2) so Back works.
/* global api, run, esc, toast, openModal, closeModal, confirmBox, can, ERRORS, TOPIC_LABEL, $ */

Object.assign(ERRORS, {
  PLACE_NOT_FOUND: 'Joy topilmadi', UNKNOWN_DISTRICT: "Tuman shu viloyatga tegishli emas",
  PLACE_IMPORTED_HIDE_INSTEAD: "Bu joy OpenStreetMap'dan import qilingan: o'chirsangiz keyingi importda qaytadi. Yashirib qo'ying.",
});

const PLACES_PAGE_SIZE = 50;
const placeCategory = (c) => TOPIC_LABEL[c] || c;
let placeRegions = null; // {regions: [{name, districts}], categories: [...]}, loaded once per session

async function loadPlaceRegions() {
  if (!placeRegions) placeRegions = await api('/v1/admin/places/regions');
  return placeRegions;
}

function placeFilters(arg) {
  const p = new URLSearchParams(decodeURIComponent(arg || ''));
  return { region: p.get('region') || '', category: p.get('category') || '', active: p.get('active') || '', q: p.get('q') || '', page: Math.max(0, Number(p.get('page')) || 0) };
}

function placesHash(f) {
  const p = new URLSearchParams();
  Object.entries(f).forEach(([k, v]) => { if (v !== '' && !(k === 'page' && !v)) p.set(k, String(v)); });
  const s = p.toString();
  return s ? `places/${encodeURIComponent(s)}` : 'places';
}

const options = (items, selected, label = (v) => v) => items.map((v) => `<option value="${esc(v)}" ${v === selected ? 'selected' : ''}>${esc(label(v))}</option>`).join('');

async function renderPlaces(el, arg) {
  const f = placeFilters(arg);
  const query = new URLSearchParams({ offset: String(f.page * PLACES_PAGE_SIZE), limit: String(PLACES_PAGE_SIZE) });
  ['region', 'category', 'active', 'q'].forEach((k) => { if (f[k]) query.set(k, f[k]); });
  const [meta, list] = await Promise.all([loadPlaceRegions(), api(`/v1/admin/places?${query}`)]);
  const support = can('support');
  const pages = Math.max(1, Math.ceil(list.total / PLACES_PAGE_SIZE));
  el.innerHTML = `
    <form class="card filters" id="pl-filter">
      <div class="field"><label for="pl-q">Qidirish</label><input id="pl-q" type="search" placeholder="Joy nomi" value="${esc(f.q)}" enterkeyhint="search"></div>
      <div class="field"><label for="pl-region">Viloyat</label><select id="pl-region"><option value="">Hammasi</option>${options(meta.regions.map((r) => r.name), f.region)}</select></div>
      <div class="field"><label for="pl-cat">Turi</label><select id="pl-cat"><option value="">Hammasi</option>${options(meta.categories, f.category, placeCategory)}</select></div>
      <div class="field"><label for="pl-active">Holati</label><select id="pl-active">
        <option value="">Hammasi</option><option value="true" ${f.active === 'true' ? 'selected' : ''}>Ko'rinadi</option><option value="false" ${f.active === 'false' ? 'selected' : ''}>Yashirin</option></select></div>
      <div class="filter-actions"><button class="btn primary" type="submit">Qidirish</button>${arg ? '<a class="btn" href="#places">Tozalash</a>' : ''}</div>
    </form>
    <div class="toolbar"><span class="muted">Jami: <b>${list.total}</b> ta joy</span>
      ${support ? '<button class="btn primary push-end" id="pl-new" type="button">+ Joy qo\'shish</button>' : ''}</div>
    ${list.items.length ? `<div class="table-wrap"><table><thead><tr><th>Joy</th><th>Turi</th><th>Hudud</th><th>Aloqa</th><th></th></tr></thead>
      <tbody>${list.items.map((p) => placeRow(p, support)).join('')}</tbody></table></div>` : '<div class="empty">Bu filtr bo\'yicha joy topilmadi</div>'}
    ${pages > 1 ? `<div class="pager">${f.page > 0 ? '<button class="btn" id="pl-prev" type="button">← Oldingi</button>' : ''}
      <span class="muted">${f.page + 1} / ${pages}</span>${f.page + 1 < pages ? '<button class="btn" id="pl-next" type="button">Keyingi →</button>' : ''}</div>` : ''}
    <p class="muted">Bu joylar ilovadagi "Töplam → Hudud" bo'limida chiqadi. Tumansiz joy (masalan, viloyat taksisi) viloyatning hamma tumanida ko'rinadi.
      OpenStreetMap'dan kelgan joyni o'chirib bo'lmaydi — yashiring.</p>`;
  const go = (patch) => { location.hash = placesHash({ ...f, ...patch }); };
  el.querySelector('#pl-filter').onsubmit = (e) => {
    e.preventDefault();
    go({ q: $('#pl-q').value.trim(), region: $('#pl-region').value, category: $('#pl-cat').value, active: $('#pl-active').value, page: 0 });
  };
  ['#pl-region', '#pl-cat', '#pl-active'].forEach((id) => { el.querySelector(id).onchange = () => el.querySelector('#pl-filter').requestSubmit(); });
  el.querySelector('#pl-prev')?.addEventListener('click', () => go({ page: f.page - 1 }));
  el.querySelector('#pl-next')?.addEventListener('click', () => go({ page: f.page + 1 }));
  el.querySelector('#pl-new')?.addEventListener('click', () => placeForm(null, meta, el, arg));
  el.querySelectorAll('[data-pl]').forEach((b) => {
    b.onclick = () => placeAction(b.dataset.pl, list.items.find((p) => p.id === b.dataset.id), meta, el, arg);
  });
}

function placeRow(p, support) {
  const contacts = [
    ...p.phones.map((ph) => `<a href="tel:${esc(ph.replace(/[^\d+]/g, ''))}">${esc(ph)}</a>`),
    p.telegram ? `<a href="https://t.me/${esc(p.telegram)}" target="_blank" rel="noopener">@${esc(p.telegram)}</a>` : '',
  ].filter(Boolean).join('<br>');
  return `<tr>
    <td><b>${esc(p.name)}</b>${p.subcategory ? ` <span class="muted">· ${esc(p.subcategory)}</span>` : ''}
      <div class="pills">${p.active ? '' : '<span class="pill bad">Yashirin</span>'}${p.verified ? '<span class="pill ok">✓ Tasdiqlangan</span>' : ''}
        ${p.featured ? '<span class="pill gold">★ Tavsiya</span>' : ''}${p.is_24h ? '<span class="pill info">24/7</span>' : ''}${p.source === 'osm' ? '<span class="pill">OSM</span>' : ''}</div>
      ${p.address ? `<span class="muted">${esc(p.address)}</span>` : ''}</td>
    <td>${esc(placeCategory(p.category))}</td>
    <td>${esc(p.region)}<br><span class="muted">${esc(p.district || 'Butun viloyat')}</span></td>
    <td>${contacts || '<span class="muted">—</span>'}</td>
    <td>${support ? `<div class="toolbar"><button class="btn" data-pl="edit" data-id="${esc(p.id)}" type="button">Tahrirlash</button>
      <button class="btn" data-pl="toggle" data-id="${esc(p.id)}" type="button">${p.active ? 'Yashirish' : "Ko'rsatish"}</button>
      ${p.source === 'osm' ? '' : `<button class="btn bad" data-pl="delete" data-id="${esc(p.id)}" type="button">O'chirish</button>`}</div>` : ''}</td></tr>`;
}

// The PUT replaces every field, so a quick toggle sends the place as it is with only `active` flipped.
const placeBody = (p) => ({
  category: p.category, region: p.region, district: p.district || null, name: p.name, subcategory: p.subcategory, description: p.description,
  address: p.address, landmark: p.landmark, phones: p.phones, telegram: p.telegram, instagram: p.instagram, website: p.website,
  working_hours: p.working_hours, is_24h: p.is_24h, latitude: p.latitude, longitude: p.longitude, verified: p.verified,
  featured: p.featured, active: p.active, sort_order: p.sort_order,
});

async function placeAction(act, p, meta, el, arg) {
  if (act === 'edit') return placeForm(p, meta, el, arg);
  if (act === 'toggle') {
    const active = !p.active;
    if (await run(() => api(`/v1/admin/places/${p.id}`, { method: 'PUT', body: { ...placeBody(p), active } }), active ? "Joy ko'rsatildi" : 'Joy yashirildi')) renderPlaces(el, arg);
    return undefined;
  }
  if (!(await confirmBox(`"${p.name}" ni o'chirish`, "Joy ma'lumotnomadan butunlay o'chiriladi. Buni qaytarib bo'lmaydi.", "O'chirish"))) return undefined;
  if (await run(() => api(`/v1/admin/places/${p.id}`, { method: 'DELETE' }), "O'chirildi") !== undefined) renderPlaces(el, arg);
  return undefined;
}

function districtOptions(meta, region, selected) {
  const districts = meta.regions.find((r) => r.name === region)?.districts || [];
  const list = selected && !districts.includes(selected) ? [...districts, selected] : districts;
  return `<option value="">Butun viloyat</option>${options(list, selected || '')}`;
}

function placeForm(p, meta, el, arg) {
  const region = p?.region || placeFilters(arg).region || meta.regions[0].name;
  const field = (id, label, value, attrs = '', hint = '') => `<div class="field"><label for="${id}">${esc(label)}</label>
    <input id="${id}" value="${esc(value ?? '')}" ${attrs}>${hint ? `<small>${esc(hint)}</small>` : ''}</div>`;
  const check = (id, label, on) => `<label class="chip"><input type="checkbox" id="${id}" ${on ? 'checked' : ''}> ${esc(label)}</label>`;
  const body = openModal(p ? "Joyni tahrirlash" : "Yangi joy", `
    <form class="stack" id="pf-form" novalidate>
      <div class="form-grid">
        ${field('pf-name', 'Nomi', p?.name, 'required maxlength="200"')}
        <div class="field"><label for="pf-cat">Turi</label><select id="pf-cat">${options(meta.categories, p?.category || placeFilters(arg).category || meta.categories[0], placeCategory)}</select></div>
        ${field('pf-sub', 'Aniq turi (ixtiyoriy)', p?.subcategory, 'maxlength="80" placeholder="Masalan: Stomatologiya"')}
        <div class="field"><label for="pf-region">Viloyat</label><select id="pf-region">${options(meta.regions.map((r) => r.name), region)}</select></div>
        <div class="field"><label for="pf-district">Tuman</label><select id="pf-district">${districtOptions(meta, region, p?.district)}</select>
          <small>"Butun viloyat" — viloyatning hamma tumanida ko'rinadi.</small></div>
        ${field('pf-address', 'Manzil', p?.address, 'maxlength="300"')}
        ${field('pf-landmark', "Mo'ljal", p?.landmark, 'maxlength="200" placeholder="Masalan: bozor yonida"')}
        ${field('pf-phones', 'Telefonlar (vergul bilan)', (p?.phones || []).join(', '), 'inputmode="tel" placeholder="+998 69 123 45 67"', "Ko'pi bilan 6 ta, har biri 5–20 belgi")}
        ${field('pf-tg', 'Telegram', p?.telegram, 'autocapitalize="none" placeholder="username (@ siz)"')}
        ${field('pf-ig', 'Instagram', p?.instagram, 'autocapitalize="none" placeholder="username"')}
        ${field('pf-web', 'Sayt', p?.website, 'type="url" inputmode="url" autocapitalize="none" placeholder="https://…"')}
        ${field('pf-hours', 'Ish vaqti', p?.working_hours, 'maxlength="200" placeholder="Du–Sh 9:00–18:00"')}
        ${field('pf-lat', 'Kenglik (latitude)', p?.latitude, 'type="number" step="any" min="-90" max="90" inputmode="decimal" placeholder="41.0011"')}
        ${field('pf-lon', 'Uzunlik (longitude)', p?.longitude, 'type="number" step="any" min="-180" max="180" inputmode="decimal" placeholder="71.2367"')}
        ${field('pf-sort', 'Tartib (katta — yuqorida)', p?.sort_order ?? 0, 'type="number" min="-1000" max="1000" inputmode="numeric"')}
      </div>
      <p class="muted flush" id="pf-map"></p>
      <div class="field"><label for="pf-desc">Tavsif</label><textarea id="pf-desc" maxlength="3000">${esc(p?.description || '')}</textarea></div>
      <div class="chips">${check('pf-24h', 'Kecha-kunduz (24/7)', p?.is_24h)}${check('pf-verified', 'Tasdiqlangan', p?.verified)}
        ${check('pf-featured', 'Tavsiya etilgan (yuqorida)', p?.featured)}${check('pf-active', "Ilovada ko'rinsin", p ? p.active : true)}</div>
      <div class="sheet-actions"><button class="btn primary" type="submit">Saqlash</button><button class="btn" type="button" id="pf-cancel">Bekor qilish</button></div>
    </form>`);
  const $b = (id) => body.querySelector(id);
  $b('#pf-region').onchange = () => { $b('#pf-district').innerHTML = districtOptions(meta, $b('#pf-region').value, ''); };
  const mapLink = () => {
    const lat = Number($b('#pf-lat').value); const lon = Number($b('#pf-lon').value);
    const ok = $b('#pf-lat').value && $b('#pf-lon').value && Math.abs(lat) <= 90 && Math.abs(lon) <= 180;
    $b('#pf-map').innerHTML = ok ? `<a href="https://www.openstreetmap.org/?mlat=${lat}&mlon=${lon}#map=17/${lat}/${lon}" target="_blank" rel="noopener">Xaritada tekshirish ↗</a>` : '';
  };
  $b('#pf-lat').oninput = mapLink; $b('#pf-lon').oninput = mapLink; mapLink();
  $b('#pf-cancel').onclick = closeModal;
  $b('#pf-form').onsubmit = async (e) => {
    e.preventDefault();
    const payload = placePayload($b);
    if (!payload) return;
    const save = () => api(p ? `/v1/admin/places/${p.id}` : '/v1/admin/places', { method: p ? 'PUT' : 'POST', body: payload });
    if (await run(save, 'Saqlandi')) { closeModal(); renderPlaces(el, arg); }
  };
}

/** Reads and checks the form the same way the server does; null (with a toast) when something is off. */
function placePayload($b) {
  const text = (id) => $b(id).value.trim();
  const coord = (id) => (text(id) === '' ? null : Number(text(id)));
  const phones = text('#pf-phones').split(',').map((s) => s.trim()).filter(Boolean);
  const telegram = text('#pf-tg').replace(/^@/, '').replace(/^https?:\/\/t\.me\//, '');
  const instagram = text('#pf-ig').replace(/^@/, '');
  const fail = (msg, id) => { toast(msg, true); $b(id).focus(); return null; };
  if (!text('#pf-name')) return fail('Joy nomini yozing', '#pf-name');
  if (phones.length > 6) return fail("Ko'pi bilan 6 ta telefon", '#pf-phones');
  if (phones.some((ph) => !/^\+?[0-9 ()-]{5,20}$/.test(ph))) return fail("Telefon raqami noto'g'ri", '#pf-phones');
  if (telegram && !/^[A-Za-z][A-Za-z0-9_]{3,31}$/.test(telegram)) return fail("Telegram username noto'g'ri", '#pf-tg');
  if (instagram && !/^[A-Za-z0-9._]{1,30}$/.test(instagram)) return fail("Instagram username noto'g'ri", '#pf-ig');
  if (text('#pf-web') && !/^https:\/\/[^\s<>"']+$/.test(text('#pf-web'))) return fail('Sayt https:// bilan boshlansin', '#pf-web');
  const lat = coord('#pf-lat'); const lon = coord('#pf-lon');
  if ((lat === null) !== (lon === null)) return fail('Kenglik va uzunlikni birga kiriting', lat === null ? '#pf-lat' : '#pf-lon');
  if (lat !== null && (Number.isNaN(lat) || Math.abs(lat) > 90)) return fail("Kenglik −90 … 90 oralig'ida", '#pf-lat');
  if (lon !== null && (Number.isNaN(lon) || Math.abs(lon) > 180)) return fail("Uzunlik −180 … 180 oralig'ida", '#pf-lon');
  return {
    category: $b('#pf-cat').value, region: $b('#pf-region').value, district: $b('#pf-district').value || null,
    name: text('#pf-name'), subcategory: text('#pf-sub'), description: text('#pf-desc'), address: text('#pf-address'),
    landmark: text('#pf-landmark'), phones, telegram, instagram, website: text('#pf-web'), working_hours: text('#pf-hours'),
    is_24h: $b('#pf-24h').checked, latitude: lat, longitude: lon, verified: $b('#pf-verified').checked,
    featured: $b('#pf-featured').checked, active: $b('#pf-active').checked, sort_order: Math.trunc(Number(text('#pf-sort')) || 0),
  };
}
