// Loads a bundled JSON asset with fetch() and renders it.
// Exercises: relative asset loading, async boot, a second script file.
(function () {
  var title = document.getElementById('title');
  var list = document.getElementById('items');

  function render(items) {
    list.innerHTML = items.map(function (t) { return '<li>' + t + '</li>'; }).join('');
  }

  function load() {
    title.textContent = 'Loading...';
    fetch('js/data.json')
      .then(function (r) { return r.json(); })
      .then(function (d) {
        title.textContent = d.title || 'No title';
        render(d.items || []);
        window.__multiFileLoaded = true;
      })
      .catch(function (err) {
        title.textContent = 'Could not load data';
        console.error('fetch data.json failed: ' + err);
      });
  }

  document.getElementById('reload').addEventListener('click', load);
  load();
})();
