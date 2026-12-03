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

  // The "closeAllSheets is not defined" bug: a sheet must close from its own
  // action, from Escape and from a backdrop tap, and the data it saved must
  // survive. Before the kit exposed closeAllSheets(), the Save handler threw a
  // ReferenceError, the overlay stayed on screen and the app looked frozen.
  // Flows may be async: the harness awaits them, so the 240ms close animation
  // is observable instead of guessed.
  'starter/expensetracker': async function (window) {
    const doc = window.document;
    const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
    const backdrops = () => doc.querySelectorAll('.ax-sheet-backdrop');
    const onScreen = () => !!doc.querySelector('.ax-sheet-backdrop--show');
    const action = (label) => [...doc.querySelectorAll('.ax-sheet__actions button')]
      .find((b) => label.test(b.textContent || ''));
    const steps = [];

    click(window, '#add-expense');
    await sleep(40);
    if (!backdrops().length || !onScreen()) {
      return { ok: false, detail: 'add sheet never became visible' };
    }
    // An invalid save must keep the form open and say why - a sheet that
    // closes on a validation error throws the user's input away.
    const blankSave = action(/save/i);
    blankSave.click();
    await sleep(40);
    const stayedOpen = backdrops().length === 1 && onScreen();
    const errorShown = !!doc.querySelector('.ax-toast');
    steps.push(`validation open=${stayedOpen} error=${errorShown}`);

    type(window, '#exp-title', 'Coffee');
    type(window, '#exp-amount', '3.50');
    const save = action(/save/i);
    if (!save) return { ok: false, detail: 'add sheet has no Save action' };
    save.click();
    await sleep(300);
    const saveClosed = backdrops().length === 0;
    const list = doc.getElementById('list').textContent;
    const total = doc.getElementById('total').textContent;
    steps.push(`save closed=${saveClosed} listed=${/Coffee/.test(list)} total=${total}`);

    // Escape.
    click(window, '#add-expense');
    await sleep(40);
    doc.dispatchEvent(new window.KeyboardEvent('keydown', { key: 'Escape' }));
    await sleep(300);
    const escClosed = backdrops().length === 0;
    steps.push(`escape closed=${escClosed}`);

    // Backdrop tap.
    click(window, '#add-expense');
    await sleep(40);
    const newest = [...backdrops()].pop();
    if (!newest) return { ok: false, detail: 'no backdrop to tap' };
    newest.dispatchEvent(new window.MouseEvent('click', { bubbles: true }));
    await sleep(300);
    const backdropClosed = backdrops().length === 0;
    steps.push(`backdrop closed=${backdropClosed}`);

    // Settings sheet, closed by its own action.
    click(window, '#settings');
    await sleep(40);
    const settingsOpened = backdrops().length === 1 && onScreen();
    const done = action(/done/i);
    if (done) done.click();
    await sleep(300);
    const settingsClosed = backdrops().length === 0;
    steps.push(`settings open=${settingsOpened} done-closed=${settingsClosed}`);

    // Theme.
    const before = doc.documentElement.getAttribute('data-applix-theme');
    click(window, '#theme-toggle');
    const after = doc.documentElement.getAttribute('data-applix-theme');
    steps.push(`theme ${before} -> ${after}`);

    // Search and empty state.
    type(window, '#search', 'cof');
    const filtered = doc.querySelectorAll('#list .expense').length;
    type(window, '#search', 'zzz');
    const empty = doc.getElementById('empty').classList.contains('is-visible');
    steps.push(`search filtered=${filtered} empty=${empty}`);

    const ok = stayedOpen && errorShown && saveClosed && /Coffee/.test(list) &&
      /45\.70/.test(total) &&
      escClosed && backdropClosed && settingsOpened && settingsClosed &&
      before !== after && filtered === 1 && empty;
    return { ok, detail: steps.join(' | ') };
  },

  // The professional reference template: navigation, a validated sheet, search,
  // delete behind a confirm dialog and a theme switch. This is the app the
  // system prompt shows the model as its structural example, so it has to work.
  async 'starter/reference'(window) {
    const doc = window.document;
    const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
    const steps = [];
    const press = (sel) => click(window, sel);

    const startCount = doc.querySelectorAll('#list li').length;

    // Navigation: the settings screen is reachable and only one is visible.
    press('#go-settings');
    const inSettings = doc.querySelector('[data-screen="settings"]').classList.contains('is-active');
    const homeHidden = doc.querySelector('[data-screen="home"]').style.display === 'none';
    steps.push(`settings=${inSettings && homeHidden}`);
    press('.ax-bottom-nav__item');
    const backHome = doc.querySelector('[data-screen="home"]').classList.contains('is-active');
    steps.push(`back=${backHome}`);

    // The add sheet validates before it saves.
    press('#add');
    await sleep(120);            // the sheet opens on the next frame
    const sheetOpen = !!doc.querySelector('.ax-sheet-backdrop--show');
    const saveBtn = Array.from(doc.querySelectorAll('.ax-sheet__actions button'))
      .find((b) => /save/i.test(b.textContent));
    saveBtn.dispatchEvent(new window.MouseEvent('click', { bubbles: true }));
    await sleep(120);
    const stayedOpen = !!doc.querySelector('.ax-sheet-backdrop--show');
    steps.push(`validates=${sheetOpen && stayedOpen}`);

    // A real entry is added and appears in the list.
    const title = doc.querySelector('#f-title');
    const amount = doc.querySelector('#f-amount');
    title.value = 'Client dinner';
    amount.value = '64.50';
    saveBtn.dispatchEvent(new window.MouseEvent('click', { bubbles: true }));
    await sleep(320);
    const added = doc.querySelectorAll('#list li').length === startCount + 1;
    const closed = !doc.querySelector('.ax-sheet-backdrop--show');
    const hasNew = /Client dinner/.test(doc.getElementById('list').textContent);
    steps.push(`added=${added && hasNew} closed=${closed}`);

    // Search narrows the list and the empty state appears when nothing matches.
    type(window, '#q', 'Client dinner');
    const filtered = doc.querySelectorAll('#list li').length;
    type(window, '#q', 'zzzz-no-match');
    const emptyShown = !doc.getElementById('empty').hidden;
    type(window, '#q', '');
    steps.push(`search=${filtered === 1} empty=${emptyShown}`);

    // Theme toggle changes the document attribute the kit tokens read.
    press('#go-settings');
    const beforeTheme = doc.documentElement.getAttribute('data-applix-theme');
    press('#theme');
    const afterTheme = doc.documentElement.getAttribute('data-applix-theme');
    steps.push(`theme=${beforeTheme}->${afterTheme}`);

    return {
      ok: inSettings && homeHidden && backHome && sheetOpen && stayedOpen &&
        added && closed && hasNew && filtered === 1 && emptyShown &&
        beforeTheme !== afterTheme,
      detail: steps.join(' | '),
    };
  },

  // The same close helper with no kit on the page at all: the runtime guard
  // must provide a real implementation instead of letting the click throw.
  '09-sheets-no-kit'(window) {
    const doc = window.document;
    click(window, '#open');
    const opened = !!doc.querySelector('.ax-sheet-backdrop--show');
    const closedCount = window.closeAllSheets();
    const closed = !doc.querySelector('.ax-sheet-backdrop--show');

    // The overlay is reusable markup: the guard must hide it, not remove it, so
    // the same node can be shown again.
    click(window, '#open');
    const reopened = !!doc.querySelector('.ax-sheet-backdrop--show');
    click(window, '#close');
    const closedAgain = !doc.querySelector('.ax-sheet-backdrop--show');

    return {
      ok: opened && closed && closedCount === 1 && reopened && closedAgain,
      detail: `opened=${opened} closeAllSheets()=${closedCount} closed=${closed} ` +
        `reopened=${reopened} button-closed=${closedAgain}`,
    };
  },
};

module.exports = { flows };
