/*
 * End-to-end flows: drive the generated app like a user and check that it
 * really works, not only that it renders.
 *
 * Every flow receives the jsdom window after the app has settled and returns
 * { ok, detail }. A failing flow fails the run.
 */
'use strict';

function click(window, selector) {
  const el = window.document.querySelector(selector);
  if (!el) throw new Error('no element for ' + selector);
  el.dispatchEvent(new window.MouseEvent('click', { bubbles: true }));
  return el;
}

function type(window, selector, value) {
  const el = window.document.querySelector(selector);
  if (!el) throw new Error('no element for ' + selector);
  el.value = value;
  el.dispatchEvent(new window.Event('input', { bubbles: true }));
  return el;
}

const flows = {
  // A control that is present must actually change something.
  '01-static'(window) {
    const out = window.document.getElementById('out');
    const before = out.textContent;
    click(window, 'button');
    const after = out.textContent;
    return {
      ok: before !== after && /clicked/.test(after),
      detail: `button click: "${before}" -> "${after}"`,
    };
  },

  // Navigation between screens.
  '02-multiscreen'(window) {
    click(window, '#nav-b');
    const b = window.document.getElementById('screen-b');
    const a = window.document.getElementById('screen-a');
    const ok = b.classList.contains('active') && !a.classList.contains('active');
    if (!ok) return { ok, detail: 'screen B did not become active' };
    click(window, '#nav-c');
    const c = window.document.getElementById('screen-c');
    return {
      ok: c.classList.contains('active') && !b.classList.contains('active'),
      detail: 'A -> B -> C navigation',
    };
  },

  // Data entry that has to survive a restart: the store is handed back to the
  // caller, which boots a second instance of the app with it.
  '03-persistent'(window) {
    type(window, '#inp', 'Harness note');
    click(window, '#add');
    const list = window.document.getElementById('list').textContent;
    const stored = window.iappyxStorage.load('notes') || '';
    return {
      ok: list.includes('Harness note') && stored.includes('Harness note'),
      detail: `list="${list.trim().slice(0, 40)}" stored=${stored.length}B`,
    };
  },

  // Filtering an interactive dashboard.
  '04-dashboard'(window) {
    const doc = window.document;
    const allRows = doc.getElementById('rows').textContent;
    type(window, '#filter', 'gam');
    const filtered = doc.getElementById('rows').textContent;
    const points = doc.getElementById('line').getAttribute('points') || '';
    const ok = allRows.includes('Alpha') && !filtered.includes('Alpha') &&
      filtered.includes('Gamma') && points.split(' ').length >= 1;
    return {
      ok,
      detail: `filter gam: "${filtered.trim().slice(0, 40)}" chart="${points}"`,
    };
  },

  // Native bridge at startup: the namespace must exist on the first script.
  '05-bridge'(window) {
    const doc = window.document;
    const brand = doc.getElementById('brand');
    const visits = doc.getElementById('visits');
    if (!brand) return { ok: false, detail: 'bridge UI never rendered' };
    return {
      ok: /Harness/.test(brand.textContent) && /Visits: \d+/.test(visits.textContent),
      detail: `bridge at document start: ${brand.textContent} / ${visits.textContent}`,
    };
  },

  // External assets and several script files.
  multifile(window) {
    const title = window.document.getElementById('title');
    const items = window.document.getElementById('items');
    const ok = window.__multiFileLoaded === true &&
      items.children.length === 3 &&
      title.textContent.includes('Bundled data');
    click(window, '#reload');
    return {
      ok,
      detail: `fetch data.json -> "${title.textContent}" (${items.children.length} items)`,
    };
  },
};

module.exports = { flows };
