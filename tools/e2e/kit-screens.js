#!/usr/bin/env node
/*
 * Unit tests for the UI kit's screen router (mountScreens).
 *
 * Generated apps used to hand-roll screen switching, which is why so many of them
 * were a single screen: nothing in the kit made navigation a primitive. This test
 * pins the contract the prompt documents, so the helper cannot silently regress.
 *
 *   node tools/e2e/kit-screens.js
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
  `<!doctype html><html><head><style>
     .ax-screen{display:none}.ax-screen.is-active{display:block}
   </style></head><body>
   <div id="root">
     <section class="ax-screen" data-screen="home">home</section>
     <section class="ax-screen" data-screen="items">items</section>
     <section class="ax-screen" data-screen="more">more</section>
   </div></body></html>`,
  {
    url: 'https://appassets.androidplatform.net/assets/app/index.html',
    runScripts: 'outside-only',
    pretendToBeVisual: true,
  }
);
const { window } = dom;
window.eval(fs.readFileSync(KIT, 'utf8'));

const { document } = window;
const root = document.getElementById('root');
const node = (id) => root.querySelector(`[data-screen="${id}"]`);

// 1. The API is exported the way the prompt tells apps to call it.
check(window.AppliX && typeof window.AppliX.mountScreens === 'function',
  'window.AppliX.mountScreens is not a function');
check(typeof window.mountScreens === 'function', 'mountScreens is not a global');

// 2. Mounting shows the first screen and hides the rest.
const router = window.mountScreens(root);
check(router.ids.join(',') === 'home,items,more', 'ids = ' + router.ids.join(','));
check(router.active === 'home', 'first screen is not active: ' + router.active);
check(node('home').classList.contains('is-active'), 'home is not marked active');
check(!node('items').classList.contains('is-active'), 'items is marked active');
check(node('items').style.display === 'none', 'inactive screen is not hidden inline');
check(node('home').getAttribute('aria-hidden') === 'false', 'home aria-hidden');

// 3. show() switches, and only one screen ends up visible.
let notified = [];
router.show('items');
check(notified.length === 0, 'onChange fired before any listener existed');
const router2 = window.mountScreens(root, { active: 'items', onChange: (id) => notified.push(id) });
check(router2.active === 'items', 'explicit active screen ignored');
router2.show('more');
check(notified.join(',') === 'more', 'onChange payload: ' + notified.join(','));
check(router2.active === 'more', 'active did not follow show()');
router2.show('home');
const visible = ['home', 'items', 'more'].filter(
  (id) => node(id).style.display !== 'none' && node(id).classList.contains('is-active'));
check(visible.length === 1 && visible[0] === 'home',
  'exactly one screen must be visible, saw ' + JSON.stringify(visible));
check(node('items').style.display === 'none', 'items stayed visible after switching away');

// 4. An unknown id is ignored instead of blanking the app.
router2.show('does-not-exist');
check(router2.active === 'home', 'unknown screen changed the active screen');
check(node('home').classList.contains('is-active'), 'unknown screen hid everything');

// 5. Explicit screen lists work even without data-screen attributes.
const bare = document.createElement('div');
bare.innerHTML = '<section class="ax-screen">a</section><section class="ax-screen">b</section>';
const bareRouter = window.mountScreens(bare, { screens: ['alpha', 'beta'] });
check(bareRouter.ids.join(',') === 'alpha,beta', 'explicit ids: ' + bareRouter.ids.join(','));
check(bareRouter.active === 'alpha', 'explicit ids did not start on alpha');

// 6. A missing root must not throw during startup.
let threw = false;
try {
  const none = window.mountScreens(null);
  check(none.active === '', 'null root returned an active screen');
} catch (err) {
  threw = true;
}
check(!threw, 'mountScreens(null) threw: the app would fail on first paint');

// 7. It composes with the bottom nav: tapping an item switches the screen.
const navHost = document.createElement('div');
document.body.appendChild(navHost);
const nav = window.mountBottomNav(navHost, {
  items: [{ id: 'home', label: 'Home' }, { id: 'items', label: 'Items' }],
  onChange: (item) => router2.show(item.id),
});
const buttons = navHost.querySelectorAll('.ax-bottom-nav__item');
check(buttons.length === 2, 'bottom nav items: ' + buttons.length);
buttons[1].dispatchEvent(new window.MouseEvent('click', { bubbles: true }));
check(router2.active === 'items', 'bottom nav did not switch the screen');
check(node('items').classList.contains('is-active'), 'nav did not activate items');
check(typeof nav.setActive === 'function', 'nav does not expose setActive');

if (failures) {
  console.error(`kit-screens: ${failures} failure(s)`);
  process.exit(1);
}
console.log('kit-screens: all passing');
