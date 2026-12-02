#!/usr/bin/env node
/*
 * Unit tests for the UI kit's overlay API, run without the runtime guard.
 *
 * The guard backfills closeAllSheets() for apps that never load the kit, so an
 * app-level test cannot prove the kit itself still provides it. This one loads
 * applix-ui.js on its own and fails if the kit regresses - it is the test that
 * would have caught the original "closeAllSheets is not defined".
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { JSDOM } = require('jsdom');

const ROOT = path.resolve(__dirname, '../..');
const KIT = process.env.APPLIX_KIT || path.join(ROOT, 'src/container_app/assets/applix-ui.js');

let failures = 0;
function check(condition, message) {
  if (condition) return;
  failures++;
  console.error('  FAIL ' + message);
}

const dom = new JSDOM(
  '<!doctype html><html><body><div id="app">ready</div></body></html>',
  {
    url: 'https://appassets.androidplatform.net/assets/app/index.html',
    runScripts: 'outside-only',
    pretendToBeVisual: true,
  }
);
const { window } = dom;
window.eval(fs.readFileSync(KIT, 'utf8'));

// 1. The API exists and is reachable the way the prompt tells apps to call it.
check(window.AppliX && typeof window.AppliX.closeAllSheets === 'function',
  'window.AppliX.closeAllSheets is not a function');
check(typeof window.closeAllSheets === 'function', 'closeAllSheets is not a global');
check(typeof window.hasOpenSheet === 'function', 'hasOpenSheet is not a global');

// 2. Two stacked sheets close in one call, each onClose fires exactly once.
let closedA = 0;
let closedB = 0;
window.openSheet({ title: 'A', content: 'a', onClose: () => closedA++ });
window.openSheet({ title: 'B', content: 'b', onClose: () => closedB++ });
check(window.document.querySelectorAll('.ax-sheet-backdrop').length === 2,
  'two openSheet() calls did not create two backdrops');
check(window.hasOpenSheet() === true, 'hasOpenSheet() is false with two sheets open');

const count = window.closeAllSheets();
check(count === 2, `closeAllSheets() returned ${count}, expected 2`);
check(closedA === 1 && closedB === 1,
  `onClose fired ${closedA}/${closedB} times, expected 1/1`);
check(!window.document.querySelector('.ax-sheet-backdrop--show'),
  'a backdrop is still marked open after closeAllSheets()');
check(window.hasOpenSheet() === false, 'hasOpenSheet() is still true after closeAllSheets()');
check(window.closeAllSheets() === 0, 'a second closeAllSheets() must be a no-op');

// 3. A throwing action handler must still close the sheet, and say why.
window.openSheet({
  title: 'C',
  content: 'c',
  actions: [{
    label: 'Save',
    onClick: () => { throw new Error('handler blew up'); },
  }],
});
const save = window.document.querySelector('.ax-sheet__actions button');
check(!!save, 'the action button was not rendered');
if (save) save.click();
check(!window.document.querySelector('.ax-sheet-backdrop--show'),
  'a throwing action handler left the sheet open');
check(!!window.document.querySelector('.ax-toast'),
  'the error from the action handler was not surfaced to the user');

// 4. Single close() is idempotent and unregisters the sheet.
const single = window.openSheet({ title: 'D', content: 'd' });
single.close();
single.close();
check(window.closeAllSheets() === 0, 'a closed sheet stayed in the registry');

// 5. Foreign overlays: a hidden node is reusable markup and must survive; a
// visible one is hidden but stays attached so the app can reopen it.
const hidden = window.document.createElement('div');
hidden.className = 'ax-sheet-backdrop';
hidden.style.display = 'none';
window.document.body.appendChild(hidden);
check(window.closeAllSheets() === 0, 'closeAllSheets() touched a hidden reusable overlay');
check(hidden.isConnected, 'a hidden reusable overlay was removed from the document');

const foreign = window.document.createElement('div');
foreign.className = 'ax-sheet-backdrop ax-sheet-backdrop--show';
foreign.style.display = 'flex';
window.document.body.appendChild(foreign);
check(window.closeAllSheets() === 1, 'closeAllSheets() did not close a visible foreign overlay');
check(foreign.isConnected, 'a foreign overlay was removed instead of hidden');
check(foreign.style.display === 'none', 'a foreign overlay is still displayed');
check(!foreign.classList.contains('ax-sheet-backdrop--show'), 'a foreign overlay is still marked open');

// A reopened foreign overlay must be closeable on the next call too.
foreign.classList.add('ax-sheet-backdrop--show');
foreign.style.display = 'flex';
check(window.closeAllSheets() === 1, 'a reopened foreign overlay could not be closed again');

const leftovers = [...window.document.querySelectorAll('.ax-sheet-backdrop')];
check(leftovers.length === 6,
  `expected four closed nodes still animating out, found ${leftovers.length}`);
check(leftovers.slice(0, 4).every((node) => node.dataset.axClosing === '1'),
  'a closed kit backdrop is not marked data-ax-closing, so a later sweep would count it twice');
check(hidden.dataset.axClosing !== '1',
  'a hidden reusable overlay was marked as closing');
check(window.hasOpenSheet() === false, 'hasOpenSheet() is true after every sheet closed');

dom.window.close();

if (failures) {
  console.error(`UI kit sheet API: ${failures} failure(s)`);
  process.exit(1);
}
console.log('UI kit sheet API OK: open, closeAllSheets, close, hasOpenSheet, throwing action');
