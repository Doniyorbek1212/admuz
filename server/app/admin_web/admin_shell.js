'use strict';
// Panel shell for phones and desktops: section icons, the bottom tab bar (phones), the slide-in drawer with its
// scrim, and data-label stamping so every table can fold into stacked cards on a narrow screen (admin_mobile.css).
/* global PAGES, can, state, esc, $, route */

// 24x24 line icons; presentation attributes only (the panel CSP forbids style attributes).
const ICON_PATHS = {
  dashboard: '<path d="M3 13h8V3H3zM13 21h8V11h-8zM3 21h8v-6H3zM13 3v6h8V3z"/>',
  ads: '<path d="M3 11v2a1 1 0 0 0 1 1h2l5 4V6L6 10H4a1 1 0 0 0-1 1z"/><path d="M15.5 8.5a5 5 0 0 1 0 7M18.5 5.5a9 9 0 0 1 0 13"/>',
  shops: '<path d="M4 7h16l-1 4a3 3 0 0 1-5 1 3 3 0 0 1-4 0 3 3 0 0 1-5-1z"/><path d="M5 12v8h14v-8M10 20v-5h4v5M6 7l1-3h10l1 3"/>',
  places: '<path d="M12 21s-7-6.2-7-11a7 7 0 0 1 14 0c0 4.8-7 11-7 11z"/><circle cx="12" cy="10" r="2.5"/>',
  movies: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M10 9.5v5l4.5-2.5z"/>',
  music: '<path d="M9 18V5l11-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="17" cy="16" r="3"/>',
  gifts: '<rect x="3" y="8" width="18" height="4" rx="1"/><path d="M5 12v9h14v-9M12 8v13M12 8S10.5 3 8 4s-.5 4 4 4zm0 0s1.5-5 4-4 .5 4-4 4z"/>',
  banned: '<circle cx="12" cy="12" r="9"/><path d="M5.6 5.6l12.8 12.8"/>',
  quick: '<path d="M13 3L5 14h6l-1 7 8-11h-6z"/>',
  ai: '<path d="M12 3l1.8 4.7L18.5 9.5l-4.7 1.8L12 16l-1.8-4.7L5.5 9.5l4.7-1.8zM18.5 15l.9 2.1 2.1.9-2.1.9-.9 2.1-.9-2.1-2.1-.9 2.1-.9z"/>',
  games: '<path d="M8 21h8M10 21v-3h4v3M9 18l-1-6h8l-1 6M8 12a4 4 0 1 1 8 0M12 4v2"/>',
  users: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20a6.5 6.5 0 0 1 13 0M16 4.5a3.5 3.5 0 0 1 0 7M18 14a6 6 0 0 1 3.5 6"/>',
  settings: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-2.9 1.2V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-2.9-1.2l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1A1.7 1.7 0 0 0 3.1 14H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.2-2.9l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1A1.7 1.7 0 0 0 10 3.1V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 2.9 1.2l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0 1.2 2.9h.1a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>',
  admins: '<path d="M12 3l8 3v6c0 4.5-3.4 8.3-8 9-4.6-.7-8-4.5-8-9V6z"/><path d="M9 12l2 2 4-4"/>',
  audit: '<path d="M8 3h8l4 4v14H4V3z"/><path d="M8 11h8M8 15h8M8 7h4"/>',
  more: '<path d="M4 6h16M4 12h16M4 18h16"/>',
};

const icon = (id) => `<svg class="ico" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"
  stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICON_PATHS[id] || ICON_PATHS.more}</svg>`;

// Bottom bar on phones: the daily work first; everything else stays one tap away in the drawer ("Menyu").
const BOTTOM_PREFERENCE = ['dashboard', 'ads', 'shops', 'users', 'gifts', 'movies'];
const BOTTOM_SLOTS = 4;

function currentPageId() {
  return location.hash.slice(1).split('/')[0] || 'dashboard';
}

function renderBottomNav() {
  const bar = $('#bottom-nav');
  if (!bar) return;
  const current = currentPageId();
  const ids = BOTTOM_PREFERENCE.filter((id) => PAGES[id] && can(PAGES[id].role)).slice(0, BOTTOM_SLOTS);
  const inBar = ids.includes(current);
  const items = ids.map((id) => {
    const page = PAGES[id];
    const n = page.count ? state.summary[page.count] || 0 : 0;
    return `<a href="#${id}" ${id === current ? 'aria-current="page"' : ''}>${icon(id)}
      <span class="bn-label">${esc(page.short || page.title)}</span>${n ? `<span class="bn-badge">${n > 99 ? '99+' : n}</span>` : ''}</a>`;
  }).join('');
  bar.innerHTML = `${items}<button type="button" id="bn-more" ${inBar ? '' : 'aria-current="page"'} aria-label="Barcha bo'limlar">${icon('more')}<span class="bn-label">Menyu</span></button>`;
  bar.querySelector('#bn-more').onclick = () => openDrawer();
}

// ------------------------------------------------------------------ drawer

function openDrawer() {
  $('#side').classList.add('open');
  $('#scrim').hidden = false;
  document.body.classList.add('lock');
  $('#menu').setAttribute('aria-expanded', 'true');
  $('#side').querySelector('nav a[aria-current="page"], nav a')?.focus();
}

function closeDrawer() {
  if (!$('#side').classList.contains('open')) return;
  $('#side').classList.remove('open');
  $('#scrim').hidden = true;
  if ($('#modal').hidden) document.body.classList.remove('lock');
  $('#menu').setAttribute('aria-expanded', 'false');
}

// ------------------------------------------------------------------ tables as cards

/** Copies each column header onto its cells, so a phone can show "Header: value" rows instead of a wide table. */
function labelTables(root) {
  root.querySelectorAll('table').forEach((table) => {
    const heads = [...table.querySelectorAll('thead th')].map((th) => th.textContent.trim());
    if (!heads.length) return;
    table.closest('.table-wrap')?.classList.add('stackable');
    table.querySelectorAll('tbody tr').forEach((tr) => {
      [...tr.children].forEach((td, i) => { if (!td.hasAttribute('data-label')) td.setAttribute('data-label', heads[i] || ''); });
    });
  });
}

/** Keeps the selected tab in view when a tab row scrolls sideways on a phone. */
function revealActiveTab(root) {
  root.querySelectorAll('.tabs').forEach((tabs) => {
    const active = tabs.querySelector('[aria-pressed="true"]');
    if (active && tabs.scrollWidth > tabs.clientWidth) tabs.scrollLeft = active.offsetLeft - (tabs.clientWidth - active.offsetWidth) / 2;
  });
}

function watchRenders() {
  let pending = false;
  const sweep = () => {
    pending = false;
    labelTables($('#page'));
    labelTables($('#modal-body'));
    revealActiveTab($('#page'));
  };
  const observer = new MutationObserver(() => {
    if (pending) return;
    pending = true;
    requestAnimationFrame(sweep);
  });
  observer.observe($('#page'), { childList: true, subtree: true });
  observer.observe($('#modal-body'), { childList: true, subtree: true });
}

document.addEventListener('DOMContentLoaded', () => {
  $('#menu').onclick = () => ($('#side').classList.contains('open') ? closeDrawer() : openDrawer());
  $('#scrim').onclick = closeDrawer;
  $('#side-close').onclick = closeDrawer;
  $('#refresh').onclick = () => { if (state.me) route(); };
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && $('#modal').hidden) closeDrawer(); });
  // A tap on a section link closes the drawer before the page changes.
  $('#nav').addEventListener('click', (e) => { if (e.target.closest('a')) closeDrawer(); });
  // Rotating a tablet to landscape brings the fixed sidebar back: drop the drawer state with it.
  window.matchMedia('(min-width: 901px)').addEventListener('change', (e) => { if (e.matches) closeDrawer(); });
  watchRenders();
});
