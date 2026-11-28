/* WiwyXuper - port webOS 4.0 - catalogo completo del PC - ES5 / Chromium 53 */
(function () {
  'use strict';

  var VERSION = '2.0.7';
  var SERVICE = 'com.wiwyxuper.deportivos.service';
  var HTTP = 'http://127.0.0.1:8912/';
  var FAV_KEY = 'wiwyxuper.favorites.v1';
  var LONG_OK_MS = 550;
  var PREFETCH_TTL = 10 * 60 * 1000;
  var PAGE_SIZE = 48;
  var COLS = 6;
  var K_LEFT = 37, K_UP = 38, K_RIGHT = 39, K_DOWN = 40;
  var K_OK = 13, K_SPACE = 32, K_BACK = 461, K_ESC = 27;

  var TABS = [
    ['folders', 'Países'], ['sports', 'Deportes'],
    ['favorites', 'Favoritos'], ['search', 'Buscar'], ['settings', 'Ajustes']
  ];

  var state = {
    tab: 'folders', catalog: null, channels: [], selection: [], fullList: [],
    index: 0, page: 0, pageCount: 1, folder: '', query: '',
    favoriteIds: [], loading: false, player: false, current: null,
    toastTimer: null, service: 'luna', zone: 'content', tabIndex: 0,
    kind: 'channel', focusTimer: null, okDown: false, okTimer: null,
    okTarget: null, okItem: null, menuOpen: false, menuIndex: 0,
    favoriteTarget: null, lastBack: 0,
    prefetch: {}, prefetchTimer: null
  };

  function $(id) { return document.getElementById(id); }
  function esc(s) {
    return String(s == null ? '' : s).replace(/&/g, '&amp;').replace(/</g, '&lt;')
      .replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  }
  function toast(msg, ms) {
    var el = $('toast');
    if (!el) { return; }
    el.innerHTML = esc(msg);
    el.className = 'show';
    if (state.toastTimer) { clearTimeout(state.toastTimer); }
    state.toastTimer = setTimeout(function () { el.className = ''; }, ms || 3500);
  }
  function fatal(msg) {
    var el = $('fatal');
    if (!el) { return; }
    el.innerHTML = esc(msg);
    el.className = 'show';
  }
  function norm(s) {
    return String(s == null ? '' : s).toLowerCase()
      .replace(/[áàäâã]/g, 'a').replace(/[éèëê]/g, 'e')
      .replace(/[íìïî]/g, 'i').replace(/[óòöôõ]/g, 'o')
      .replace(/[úùüû]/g, 'u').replace(/ñ/g, 'n')
      .replace(/^\s+|\s+$/g, '');
  }
  function same(a, b) { return norm(a) === norm(b); }

  /* ---------------- favoritos persistentes ---------------- */
  function favoriteKey(item) {
    return String(item && (item.id || item.url || item.name) || '');
  }
  function loadFavorites() {
    var raw = [], out = [], i;
    try { raw = JSON.parse(localStorage.getItem(FAV_KEY) || '[]'); } catch (e) { raw = []; }
    if (!raw || typeof raw.length !== 'number') { return []; }
    for (i = 0; i < raw.length; i++) {
      if (raw[i] && out.indexOf(String(raw[i])) < 0) { out.push(String(raw[i])); }
    }
    return out;
  }
  function saveFavorites() {
    try { localStorage.setItem(FAV_KEY, JSON.stringify(state.favoriteIds)); } catch (e) { }
  }
  function isFavorite(item) {
    var k = favoriteKey(item);
    return !!k && state.favoriteIds.indexOf(k) >= 0;
  }
  function toggleFavorite(item) {
    var k = favoriteKey(item), i;
    if (!k) { return; }
    i = state.favoriteIds.indexOf(k);
    if (i >= 0) { state.favoriteIds.splice(i, 1); toast('Quitado de favoritos.'); }
    else { state.favoriteIds.push(k); toast('Agregado a favoritos.'); }
    saveFavorites();
  }

  /* ---------------- transporte Luna / HTTP ---------------- */
  function call(method, params, ok, fail, timeoutMs) {
    params = params || {};
    if (window.WiwyNative && window.WiwyNative.call) {
      window.WiwyNative.call(method, params, ok, fail, timeoutMs);
      return;
    }
    var done = false;
    function success(res) {
      if (done) { return; }
      done = true;
      if (res && res.returnValue === false) { fail(res); } else { ok(res || {}); }
    }
    function failure(err) {
      if (done) { return; }
      done = true;
      http(method, params, ok, fail);
    }
    var timer = setTimeout(function () { failure({ errorText: 'timeout' }); }, timeoutMs || 15000);
    function finish() { if (timer) { clearTimeout(timer); timer = null; } }
    var _ok = function (r) { finish(); success(r); };
    var _fail = function (r) { finish(); failure(r); };
    try {
      if (typeof webOS !== 'undefined' && webOS.service && webOS.service.request) {
        webOS.service.request('luna://' + SERVICE + '/', {
          method: method, parameters: params, onSuccess: _ok, onFailure: _fail
        });
        return;
      }
      if (typeof PalmServiceBridge !== 'undefined') {
        var bridge = new PalmServiceBridge();
        bridge.onservicecallback = function (msg) {
          try { _ok(JSON.parse(msg)); } catch (e) { _fail(msg); }
        };
        bridge.call('luna://' + SERVICE + '/' + method, JSON.stringify(params));
        return;
      }
    } catch (e) { /* fallback */ }
    finish();
    http(method, params, ok, fail);
  }

  function http(method, params, ok, fail) {
    state.service = 'http';
    try {
      var xhr = new XMLHttpRequest();
      xhr.open('POST', HTTP + method, true);
      xhr.setRequestHeader('Content-Type', 'application/json;charset=utf-8');
      xhr.onreadystatechange = function () {
        if (xhr.readyState !== 4) { return; }
        if (xhr.status < 200 || xhr.status >= 300) {
          fail({ errorText: 'HTTP ' + xhr.status });
          return;
        }
        try {
          var res = JSON.parse(xhr.responseText);
          if (res.returnValue === false) { fail(res); } else { ok(res); }
        } catch (e) { fail({ errorText: 'JSON inválido' }); }
      };
      xhr.send(JSON.stringify(params || {}));
    } catch (e) { fail({ errorText: String(e) }); }
  }

  function loadCatalog(force, cb) {
    if (state.catalog && !force) { cb(state.catalog); return; }
    state.loading = true;
    call('catalog', { force: !!force }, function (res) {
      state.loading = false;
      state.catalog = res;
      cb(res);
    }, function (err) {
      state.loading = false;
      var detail = (err && err.errorText) || 'error';
      fatal('No se pudo cargar el catálogo: ' + detail);
      toast('No se pudo cargar el catálogo: ' + detail);
      if (cb) { cb(null); }
    }, 120000);
  }

  /* Al enfocar un canal se resuelve su señal antes de pulsar OK. El servicio
     tiene sesion y proxy calientes, asi la apertura posterior es casi
     inmediata. Solo se prefetcha notyitan/cristal para no saturar el portal. */
  function isSpecialUrl(u) {
    return /^(notyitan|cristal):/i.test(String(u || ''));
  }
  function prefetchFocused() {
    if (state.player || state.menuOpen || state.zone === 'tabs' || !state.selection.length) { return; }
    var it = state.selection[state.index];
    if (!it || it.kind === 'folder') { return; }
    var o = (it.options && it.options[0]) || {},
      u = o.url || it.url;
    if (!isSpecialUrl(u)) { return; }
    var hit = state.prefetch[u];
    if (hit && (Date.now() - hit.at) < PREFETCH_TTL) { return; }
    if (state.prefetchTimer) { clearTimeout(state.prefetchTimer); }
    state.prefetchTimer = setTimeout(function () {
      state.prefetchTimer = null;
      if (state.player || state.menuOpen) { return; }
      var current = state.selection[state.index],
        opt = (current && current.options && current.options[0]) || {},
        url = opt.url || (current && current.url);
      if (!isSpecialUrl(url)) { return; }
      call('resolveLive', { url: url, headers: opt.headers || current.headers || {} }, function (res) {
        state.prefetch[url] = { at: Date.now(), res: res };
      }, function () { }, 15000);
    }, 350);
  }

  /* ---------------- catalogo ---------------- */
  function allChannels() {
    return (state.catalog && state.catalog.channels) || [];
  }
  function sportsChannels() {
    return allChannels().filter(function (c) {
      return same(c.group, 'Deportes') || same(c.category, 'Deportes');
    });
  }
  function favoriteChannels() {
    return allChannels().filter(isFavorite);
  }
  function countryFolders() {
    var names = [], counts = {}, list = allChannels(), i, c, name;
    if (state.catalog && state.catalog.countries && state.catalog.countries.length) {
      for (i = 0; i < state.catalog.countries.length; i++) {
        names.push(state.catalog.countries[i]);
      }
    }
    for (i = 0; i < list.length; i++) {
      c = list[i] || {};
      name = norm(c.country) || 'internacional';
      counts[name] = (counts[name] || 0) + 1;
    }
    for (name in counts) {
      if (Object.prototype.hasOwnProperty.call(counts, name) && names.indexOf(name) < 0) {
        names.push(name);
      }
    }
    names.sort(function (a, b) {
      if (same(a, 'Todos')) { return -1; }
      if (same(b, 'Todos')) { return 1; }
      if (same(a, 'Internacional')) { return -1; }
      if (same(b, 'Internacional')) { return 1; }
      return String(a).localeCompare(String(b));
    });
    var out = [{
      id: 'folder:todos', name: 'Todos', count: list.length,
      logo: 'assets/brand.png', source: 'carpeta'
    }];
    for (i = 0; i < names.length; i++) {
      name = names[i];
      if (same(name, 'Todos')) { continue; }
      out.push({
        id: 'folder:' + name,
        name: state.catalog && state.catalog.countries && state.catalog.countries.indexOf(name) >= 0 ? name : (countLabel(name) || name),
        count: counts[norm(name)] || 0,
        logo: 'assets/brand.png', source: 'carpeta', folder: name
      });
    }
    return out;
  }
  function countLabel(name) {
    var names = (state.catalog && state.catalog.countries) || [], i;
    for (i = 0; i < names.length; i++) {
      if (same(names[i], name)) { return names[i]; }
    }
    return '';
  }
  function channelsForFolder(name) {
    var list = allChannels();
    if (!name || same(name, 'Todos')) { return list; }
    return list.filter(function (c) { return same(c.country, name); });
  }
  function globalSearch(q) {
    var needle = norm(q);
    if (!needle) { return []; }
    return allChannels().filter(function (c) {
      var tag = [c.name, c.country, c.group, c.category, c.source].join(' ');
      return norm(tag).indexOf(needle) >= 0;
    });
  }
  function pageSlice(list) {
    var total = list.length,
      pages = Math.max(1, Math.ceil(total / PAGE_SIZE)),
      start, items;
    if (state.page < 0) { state.page = 0; }
    if (state.page >= pages) { state.page = pages - 1; }
    state.pageCount = pages;
    start = state.page * PAGE_SIZE;
    items = list.slice(start, start + PAGE_SIZE);
    state.selection = items;
    state.fullList = list;
    return items;
  }
  function pageInfo(list) {
    return '<p class="pageinfo">Página ' + (state.page + 1) + '/' + state.pageCount +
      ' · ' + list.length + ' canales</p>';
  }
  function pageButtons() {
    var out = [];
    if (state.page > 0) {
      out.push('<div class="button focusable" data-kind="button" data-action="page-prev" tabindex="-1">◀ Anterior</div>');
    }
    if (state.page + 1 < state.pageCount) {
      out.push('<div class="button focusable" data-kind="button" data-action="page-next" tabindex="-1">Siguiente ▶</div>');
    }
    return out.join('');
  }

  /* ---------------- UI ---------------- */
  function renderTabs() {
    var out = [], i;
    for (i = 0; i < TABS.length; i++) {
      out.push('<div class="tab focusable' + (state.tab === TABS[i][0] ? ' active' : '') +
        '" data-kind="tab" data-tab="' + TABS[i][0] + '" data-index="' + i +
        '" tabindex="-1">' + esc(TABS[i][1]) + '</div>');
    }
    $('tabs').innerHTML = out.join('');
    for (i = 0; i < TABS.length; i++) {
      if (state.tab === TABS[i][0]) { state.tabIndex = i; }
    }
    updateBackNav();
  }

  function updateBackNav() {
    var el = $('back-nav');
    if (!el) { return; }
    var show = !state.player && (!!state.folder || state.tab === 'search' ||
      state.tab === 'settings' || state.tab === 'favorites');
    el.className = show ? 'back-nav focusable show' : 'back-nav focusable';
  }

  function card(item, kind, index) {
    var img = item.logo || item.poster || '';
    var title = item.name || item.title || '';
    var sub = kind === 'folder'
      ? (item.count + ' canales')
      : (item.country || item.group || item.category || item.league || '');
    var src = /^https?:\/\//i.test(img) ? img : (img ? img : 'brand.png');
    return '<div class="card focusable" data-kind="' + kind + '" data-id="' + esc(item.id || '') +
      '" data-index="' + index + '" tabindex="-1"><div class="thumb"><img src="' + esc(src) + '" alt=""></div>' +
      '<div class="name">' + esc(title) + '</div><div class="sub">' + esc(sub) + '</div></div>';
  }

  function setFocus(el) {
    if (!el) { return; }
    if (state.focusTimer) { clearTimeout(state.focusTimer); }
    try { el.focus(); } catch (e) { }
    state.focusTimer = setTimeout(function () {
      try { el.focus(); } catch (e) { }
    }, 0);
  }

  function clearFocusClasses() {
    var groups = [$('tabs').getElementsByClassName('tab'),
      $('content').getElementsByClassName('card'),
      $('content').getElementsByClassName('button')],
      g, i, n;
    for (g = 0; g < groups.length; g++) {
      for (i = 0; i < groups[g].length; i++) {
        n = groups[g][i];
        n.className = n.className.replace(/\sfocused/g, '');
      }
    }
  }

  function applySelection(zone) {
    var node = null, tabs, cards, buttons, top, h, box;
    if (zone) { state.zone = zone; }
    clearFocusClasses();
    if (state.zone === 'tabs') {
      tabs = $('tabs').getElementsByClassName('tab');
      if (state.tabIndex < 0) { state.tabIndex = 0; }
      if (state.tabIndex >= tabs.length) { state.tabIndex = tabs.length - 1; }
      node = tabs[state.tabIndex];
      state.kind = 'tab';
    } else {
      var nodes = contentNodes();
      if (state.index < 0) { state.index = 0; }
      if (state.index >= nodes.length) { state.index = nodes.length - 1; }
      if (state.index < 0) { state.index = 0; }
      node = nodes[state.index];
      if (node) { state.kind = String(node.getAttribute('data-kind') || ''); }
    }
    if (!node) { return; }
    node.className += ' focused';
    setFocus(node);
    box = $('content');
    top = node.offsetTop;
    h = node.offsetHeight;
    if (top < box.scrollTop) { box.scrollTop = top; }
    else if (top + h > box.scrollTop + box.clientHeight) { box.scrollTop = top + h - box.clientHeight; }
    prefetchFocused();
  }

  function render(title, items, kind, showBack) {
    var out = ['<h1>' + esc(title) + '</h1>'], i,
      pageItems = pageSlice(items || []), box;
    out.push(pageInfo(items || []));
    if (!items || !items.length) {
      out.push('<p class="empty">No hay canales en esta vista. Pulsa Ajustes para actualizar el catálogo.</p>');
      out.push('<div class="button focusable" data-kind="button" data-action="reload" tabindex="-1">Reintentar actualización</div>');
    } else {
      out.push('<div class="grid">');
      for (i = 0; i < pageItems.length; i++) { out.push(card(pageItems[i], kind, i)); }
      out.push('</div>');
      if (state.pageCount > 1) { out.push('<div class="pager">' + pageButtons() + '</div>'); }
    }
    if (showBack) {
      out.push('<div class="button focusable" data-kind="button" data-action="back" tabindex="-1">Volver</div>');
    }
    box = $('content');
    box.innerHTML = out.join('');
    state.zone = 'content';
    state.kind = kind || '';
    state.index = 0;
    applySelection('content');
  }

  function renderSearchResults() {
    var box = $('search-results'), q = norm(state.query), list, out, i, pageItems;
    if (!box) { return; }
    if (!q) {
      box.innerHTML = '<p class="empty">Escribe nombre, país o fuente con el teclado del televisor.</p>';
      state.selection = [];
      state.fullList = [];
      return;
    }
    list = globalSearch(q);
    if (!list.length) {
      box.innerHTML = '<p class="empty">Sin resultados para ' + esc(state.query) + '.</p>';
      state.selection = [];
      state.fullList = [];
      return;
    }
    pageItems = pageSlice(list);
    out = [pageInfo(list), '<div class="grid">'];
    for (i = 0; i < pageItems.length; i++) { out.push(card(pageItems[i], 'channel', i)); }
    out.push('</div>');
    if (state.pageCount > 1) { out.push('<div class="pager">' + pageButtons() + '</div>'); }
    box.innerHTML = out.join('');
    state.zone = 'content';
    state.kind = 'channel';
    state.index = 0;
    if (document.activeElement !== $('search-input')) { applySelection('content'); }
  }

  function showTab(tab, keepFilters) {
    state.tab = tab;
    if (!keepFilters) { state.query = ''; state.page = 0; state.folder = ''; }
    renderTabs();
    if (tab === 'settings') { showSettings(); return; }
    if (tab === 'search') {
      var out = ['<h1>Buscar en todo el catálogo</h1>',
        '<div class="panel search-panel">',
        '<input id="search-input" type="text" placeholder="Canal, país o fuente" autocomplete="off" tabindex="0">',
        '</div>',
        '<div id="search-results"></div>'];
      $('content').innerHTML = out.join('');
      state.selection = [];
      state.fullList = [];
      state.index = 0;
      state.zone = 'content';
      state.kind = 'channel';
      var input = $('search-input');
      setTimeout(function () {
        try { input.focus(); input.click(); } catch (e) { }
      }, 50);
      if (state.catalog) { renderSearchResults(); }
      return;
    }
    if (!state.catalog) {
      $('content').innerHTML = '<h1>' + esc(TAB_NAME(tab)) +
        '</h1><p class="empty">Cargando catálogo completo… puede tardar unos segundos.</p>';
      state.selection = [];
      state.index = 0;
      state.zone = 'content';
      state.kind = '';
      loadCatalog(false, function () { showTab(tab, keepFilters); });
      return;
    }
    if (tab === 'folders') {
      render('Países · ' + allChannels().length + ' canales', countryFolders(), 'folder', false);
    } else if (tab === 'sports') {
      render('Deportes', sportsChannels(), 'channel', false);
    } else if (tab === 'favorites') {
      var favs = favoriteChannels();
      render('Favoritos', favs, 'channel', false);
      if (!favs.length) {
        var empty = $('content').getElementsByClassName('empty')[0];
        if (empty) { empty.innerHTML = 'Aún no hay favoritos. Mantén pulsado OK sobre un canal para agregarlo.'; }
      }
    }
  }
  function TAB_NAME(tab) {
    for (var i = 0; i < TABS.length; i++) {
      if (TABS[i][0] === tab) { return TABS[i][1]; }
    }
    return 'WiwyXuper';
  }

  function showFolder(name, keepPage) {
    state.tab = 'folders';
    state.folder = name;
    if (!keepPage) { state.page = 0; }
    renderTabs();
    var list = channelsForFolder(name);
    render(name + ' · ' + list.length + ' canales', list, 'channel', true);
  }

  function showSettings() {
    var s = (state.catalog && state.catalog.sources) || {},
      counts = s.counts || {},
      out = ['<h1>Ajustes y fuentes</h1>',
        '<div class="panel">',
        '<p>Versión ' + VERSION + ' · transporte ' + esc(state.service) + '</p>',
        '<p>Canales: ' + esc(s.total || allChannels().length) +
          ' · países: ' + esc(((state.catalog && state.catalog.countries) || []).length) +
          ' · favoritos: ' + esc(state.favoriteIds.length) + '</p>',
        '<p>Deportes: ' + esc(s.sports || sportsChannels().length) +
          ' · notyitan: ' + esc(counts.notyitan || 0) +
          ' · Kronos: ' + esc(counts.kronostv || 0) +
          ' · RQTV: ' + esc(counts.rqtvplus || 0) + '</p>',
        '<p>El catálogo se sirve completo al arrancar y se actualiza en segundo plano desde las fuentes autorizadas.</p>',
        '<div class="button focusable" data-kind="button" data-action="reload" tabindex="-1">Actualizar catálogo ahora</div>',
        '<div class="button focusable" data-kind="button" data-action="diagnostics" tabindex="-1">Diagnóstico del servicio</div>',
        '</div>'];
    $('content').innerHTML = out.join('');
    state.selection = [];
    state.fullList = [];
    state.index = 0;
    state.zone = 'content';
    state.kind = 'button';
    applySelection('content');
  }

  /* ---------------- reproduccion ---------------- */
  function setPlayerStatus(text) {
    var el = $('player-status');
    if (!el) { return; }
    el.innerHTML = esc(text || '');
    el.className = text ? 'show' : '';
  }

  function clearVideo(v) {
    try { v.pause(); v.removeAttribute('src'); v.load(); } catch (e) { }
    while (v.firstChild) { v.removeChild(v.firstChild); }
    v.onerror = null;
    v.onplaying = null;
  }

  function play(item) {
    if (!item || (!item.url && !(item.options && item.options.length))) { toast('Esta entrada no tiene una fuente de video.'); return; }
    state.current = item;
    state.player = true;
    $('stage').className = 'player';
    updateBackNav();
    setPlayerStatus('Abriendo ' + (item.name || 'canal') + '…');

    var options = (item.options && item.options.length) ? item.options
      : [{ label: 'Opción 1', url: item.url, headers: item.headers || {} }];
    var attempts = [], lastResolveError = '';

    function launch() {
      if (!state.player) { return; }
      if (!attempts.length) {
        setPlayerStatus('No se pudo abrir la señal.' + (lastResolveError ? ' ' + lastResolveError : ''));
        return;
      }
      call('openPlayer', { name: item.name || '', items: attempts }, function () {
        setPlayerStatus('');
      }, function (err) {
        setPlayerStatus('No se pudo abrir el reproductor: ' + (err.errorText || 'error'));
      });
    }

    function collect(i) {
      if (!state.player) { return; }
      if (i >= options.length) { launch(); return; }
      var o = options[i] || {},
        u = o.url || item.url;

      function use(res) {
        if (!state.player) { return; }
        if (res.proxyPath) { attempts.push({ url: res.proxyPath, headers: {} }); }
        attempts.push({ url: res.url || u, headers: o.headers || item.headers || {} });
        collect(i + 1);
      }

      /* Si el canal estaba enfocado, la resolucion ya esta lista. */
      var hit = state.prefetch[u];
      if (hit && (Date.now() - hit.at) < PREFETCH_TTL) { use(hit.res); return; }

      /* Notyitan y Cristal se resuelven en el servicio al abrir el canal. */
      call('resolveLive', { url: u, headers: o.headers || item.headers || {} }, function (res) {
        state.prefetch[u] = { at: Date.now(), res: res };
        use(res);
      }, function (err) {
        lastResolveError = (err && err.errorText) || 'error al resolver la señal';
        if (/^https?:\/\//i.test(u)) {
          attempts.push({ url: u, headers: o.headers || item.headers || {} });
        }
        collect(i + 1);
      });
    }

    collect(0);
  }

  function stopPlayer() {
    var v = $('video');
    clearVideo(v);
    call('stopMedia', {}, function () { }, function () { });
    state.player = false;
    setPlayerStatus('');
    $('stage').className = '';
    updateBackNav();
  }

  function clearFiltersAndHome() {
    state.query = '';
    state.folder = '';
    state.page = 0;
    closeFavoriteMenu();
    showTab('folders');
  }

  function rerenderCurrent() {
    if (state.tab === 'search') { renderSearchResults(); return; }
    if (state.tab === 'settings') { showSettings(); return; }
    if (state.tab === 'folders' && state.folder) { showFolder(state.folder, true); return; }
    showTab(state.tab, true);
  }

  /* ---------------- menu de favoritos (OK prolongado) ---------------- */
  function menuButtons() {
    var m = $('favorite-menu');
    return m ? m.getElementsByClassName('button') : [];
  }
  function applyMenuSelection() {
    var b = menuButtons(), i, n;
    for (i = 0; i < b.length; i++) {
      n = b[i];
      n.className = n.className.replace(/\sfocused/g, '');
      n.tabIndex = -1;
    }
    if (state.menuIndex < 0) { state.menuIndex = 0; }
    if (state.menuIndex >= b.length) { state.menuIndex = b.length - 1; }
    if (b[state.menuIndex]) {
      b[state.menuIndex].className += ' focused';
      setFocus(b[state.menuIndex]);
    }
  }
  function openFavoriteMenu(item) {
    var m = $('favorite-menu'), btn = $('fav-toggle');
    if (!m || !btn || !item) { return; }
    state.favoriteTarget = item;
    state.menuOpen = true;
    state.menuIndex = 0;
    state.okDown = false;
    btn.innerHTML = isFavorite(item) ? 'Quitar de favoritos' : 'Agregar a favoritos';
    m.className = 'favorite-menu show';
    applyMenuSelection();
  }
  function closeFavoriteMenu() {
    if (!state.menuOpen) { return; }
    state.menuOpen = false;
    state.favoriteTarget = null;
    var m = $('favorite-menu'), input = $('search-input');
    if (m) { m.className = 'favorite-menu'; }
    if (state.tab === 'search' && input) {
      try { input.focus(); input.click(); } catch (e) { }
      return;
    }
    if (!document.activeElement || document.activeElement.id !== 'search-input') {
      applySelection(state.zone === 'tabs' ? 'tabs' : 'content');
    }
  }
  function doFavoriteAction() {
    var item = state.favoriteTarget;
    if (!item) { closeFavoriteMenu(); return; }
    toggleFavorite(item);
    closeFavoriteMenu();
    if (state.tab === 'favorites') { showTab('favorites', true); }
  }
  function handleMenuKey(k) {
    var b = menuButtons();
    if (k === K_BACK || k === K_ESC) { closeFavoriteMenu(); return; }
    if (k === K_UP || k === K_DOWN) {
      if (b.length) { state.menuIndex = (state.menuIndex + (k === K_DOWN ? 1 : b.length - 1)) % b.length; }
      applyMenuSelection();
      return;
    }
    if ((k === K_OK || k === K_SPACE) && b.length) {
      if (state.menuIndex === 0) { doFavoriteAction(); }
      else { closeFavoriteMenu(); }
    }
  }

  function activate(el) {
    if (!el || state.player) { return; }
    var idx = -1, kind = '', id = '', action = '', tab = '', it = null, i;
    if (el.getAttribute) {
      idx = parseInt(el.getAttribute('data-index'), 10);
      if (isNaN(idx)) { idx = -1; }
      kind = el.getAttribute('data-kind') || '';
      id = el.getAttribute('data-id') || '';
      action = el.getAttribute('data-action') || '';
      tab = el.getAttribute('data-tab') || '';
    }
    if (tab) {
      showTab(tab);
      if (tab === 'search') {
        var si = $('search-input');
        if (si) { try { si.focus(); si.click(); } catch (e) { } }
      }
      return;
    }
    if (action === 'back') { clearFiltersAndHome(); return; }
    if (action === 'fav-toggle') { doFavoriteAction(); return; }
    if (action === 'fav-cancel') { closeFavoriteMenu(); return; }
    if (action === 'page-prev') { state.page--; rerenderCurrent(); return; }
    if (action === 'page-next') { state.page++; rerenderCurrent(); return; }
    if (action === 'reload') {
      loadCatalog(true, function () { toast('Catálogo actualizado.'); showTab('folders'); });
      return;
    }
    if (action === 'diagnostics') {
      call('diagnostics', {}, function (res) {
        toast('Servicio ' + (res.luna ? 'Luna' : 'HTTP') + ' · proxy ' + (res.proxyPort || 'sin puerto'));
      }, function (err) { toast('Diagnóstico falló: ' + (err.errorText || 'error')); });
      return;
    }
    if (idx >= 0 && idx < state.selection.length) { it = state.selection[idx]; }
    if (!it && id) {
      for (i = 0; i < state.selection.length; i++) {
        if (String(state.selection[i].id || '') === id) { it = state.selection[i]; break; }
      }
    }
    if (!it) { it = state.selection[state.index]; }
    if (!it) { return; }
    if (!kind) { kind = state.kind; }
    if (kind === 'folder' && (it.folder || same(it.name, 'Todos'))) {
      showFolder(it.folder || 'Todos');
      return;
    }
    if (kind === 'channel' && (it.url || (it.options && it.options.length))) { play(it); return; }
  }

  function contentNodes() {
    var cards = $('content').getElementsByClassName('card'),
      buttons = $('content').getElementsByClassName('button'),
      searchCards = $('search-results') ? $('search-results').getElementsByClassName('card') : [],
      searchButtons = $('search-results') ? $('search-results').getElementsByClassName('button') : [],
      nodes = [], i;
    for (i = 0; i < cards.length; i++) { nodes.push(cards[i]); }
    for (i = 0; i < searchCards.length; i++) { nodes.push(searchCards[i]); }
    for (i = 0; i < buttons.length; i++) { nodes.push(buttons[i]); }
    for (i = 0; i < searchButtons.length; i++) { nodes.push(searchButtons[i]); }
    return nodes;
  }

  function activeZone() {
    var active = document.activeElement,
      tabs = $('tabs').getElementsByClassName('tab'), i;
    if (active) {
      for (i = 0; i < tabs.length; i++) { if (tabs[i] === active) { return 'tabs'; } }
    }
    return state.zone;
  }

  function move(dx, dy) {
    if (state.player) { return; }
    var tabs = $('tabs').getElementsByClassName('tab'),
      nodes = contentNodes(),
      zone = activeZone();

    if (zone === 'tabs') {
      if (dy > 0) {
        state.zone = 'content';
        applySelection('content');
        return;
      }
      if (dy < 0) { return; }
      state.tabIndex = Math.max(0, Math.min(tabs.length - 1, state.tabIndex + dx));
      applySelection('tabs');
      return;
    }

    if (dy < 0 && !dx) {
      state.zone = 'tabs';
      applySelection('tabs');
      return;
    }
    if (!nodes.length) { return; }
    if (dx && (state.index + dx < 0 || state.index + dx >= nodes.length)) {
      if (state.page + (dx < 0 ? -1 : 1) >= 0 && state.page + (dx < 0 ? -1 : 1) < state.pageCount) {
        state.page += (dx < 0 ? -1 : 1);
        rerenderCurrent();
        return;
      }
    }
    if (dx) { state.index = Math.max(0, Math.min(nodes.length - 1, state.index + dx)); }
    if (dy) { state.index = Math.max(0, Math.min(nodes.length - 1, state.index + dy * COLS)); }
    applySelection('content');
  }

  function keyCodeOf(e) {
    var k = e.keyCode || 0, key = e.key || '';
    if (key === 'Enter') { k = 13; }
    else if (key === ' ') { k = 32; }
    else if (key === 'ArrowLeft') { k = 37; }
    else if (key === 'ArrowUp') { k = 38; }
    else if (key === 'ArrowRight') { k = 39; }
    else if (key === 'ArrowDown') { k = 40; }
    else if (key === 'Escape') { k = 27; }
    else if (key === 'Backspace') { k = 461; }
    return k;
  }

  function focusedTarget() {
    var el = document.activeElement,
      tabs = $('tabs').getElementsByClassName('tab'),
      nodes = contentNodes();
    if (el && el !== document.body && el.getAttribute && el.className.indexOf('focusable') >= 0) { return el; }
    if (state.zone === 'tabs') { return tabs[state.tabIndex] || null; }
    return nodes[state.index] || null;
  }

  function favoriteItemFromTarget(el) {
    var kind, idx;
    if (!el || !el.getAttribute) { return null; }
    kind = el.getAttribute('data-kind') || '';
    idx = parseInt(el.getAttribute('data-index'), 10);
    if (kind !== 'channel' || isNaN(idx) || idx < 0) { return null; }
    return state.selection[idx] || null;
  }
  function startOkPress(e, forcedItem) {
    var target = focusedTarget(), it = forcedItem || favoriteItemFromTarget(target);
    if (!it) { activate(target); e.preventDefault(); return; }
    if (state.okDown) { e.preventDefault(); return; }
    state.okDown = true;
    state.okTarget = target;
    state.okItem = it;
    state.okTimer = setTimeout(function () {
      state.okTimer = null;
      if (!state.okDown) { return; }
      state.okDown = false;
      openFavoriteMenu(state.okItem);
    }, LONG_OK_MS);
    e.preventDefault();
  }
  function endOkPress(e) {
    if (!state.okDown) { return; }
    state.okDown = false;
    if (state.okTimer) { clearTimeout(state.okTimer); state.okTimer = null; }
    if (!state.menuOpen) { activate(state.okTarget); }
    e.preventDefault();
  }
  function onKey(e) {
    var k = keyCodeOf(e), v, now;
    if (state.menuOpen) { handleMenuKey(k); e.preventDefault(); return; }
    if (document.activeElement && document.activeElement.id === 'search-input') {
      if (k === K_BACK || k === K_ESC) {
        try { document.activeElement.blur(); } catch (err) { }
        clearFiltersAndHome();
        e.preventDefault();
        return;
      }
      if (k === K_OK) {
        if (state.selection.length) { startOkPress(e, state.selection[state.index] || state.selection[0]); }
        else { toast('Sin resultados.'); e.preventDefault(); }
        return;
      }
      return;
    }
    if (state.player) {
      if (k === K_BACK || k === K_ESC || k === K_SPACE) { stopPlayer(); e.preventDefault(); return; }
      if (k === K_OK) {
        v = $('video');
        if (v.paused) { v.play(); } else { v.pause(); }
        e.preventDefault();
      }
      return;
    }
    if (k === K_LEFT) { move(-1, 0); e.preventDefault(); }
    else if (k === K_RIGHT) { move(1, 0); e.preventDefault(); }
    else if (k === K_UP) { move(0, -1); e.preventDefault(); }
    else if (k === K_DOWN) { move(0, 1); e.preventDefault(); }
    else if (k === K_OK) { startOkPress(e); }
    else if (k === K_SPACE) { activate(focusedTarget()); e.preventDefault(); }
    else if (k === K_BACK || k === K_ESC) {
      if (state.query || state.folder || state.tab !== 'folders') {
        clearFiltersAndHome();
        e.preventDefault();
        return;
      }
      now = Date.now();
      if (now - state.lastBack < 2500) { window.close(); }
      else { state.lastBack = now; toast('Pulsa Atrás de nuevo para salir.'); }
      e.preventDefault();
    }
  }
  function onKeyUp(e) {
    if (keyCodeOf(e) === K_OK) { endOkPress(e); }
  }

  function tick() {
    var d = new Date();
    $('clock').innerHTML = ('0' + d.getHours()).slice(-2) + ':' + ('0' + d.getMinutes()).slice(-2);
  }

  function scaleStage() {
    var w = window.innerWidth || 1920, h = window.innerHeight || 1080;
    var r = Math.min(w / 1920, h / 1080);
    var x = Math.max(0, Math.round((w - 1920 * r) / 2));
    var y = Math.max(0, Math.round((h - 1080 * r) / 2));
    var s = $('stage');
    var tf = 'translate(' + x + 'px,' + y + 'px) scale(' + r + ')';
    s.style.webkitTransform = tf;
    s.style.transform = tf;
  }

  function init() {
    window.WiwyOnPlayerClosed = function () {
      if (!state.player) { return; }
      state.player = false;
      setPlayerStatus('');
      $('stage').className = '';
    };
    scaleStage();
    state.favoriteIds = loadFavorites();
    window.addEventListener('resize', scaleStage, false);
    document.addEventListener('keydown', onKey, true);
    document.addEventListener('keyup', onKeyUp, true);
    document.addEventListener('click', function (e) {
      var el = e.target;
      while (el && el.getAttribute && String(el.className).indexOf('focusable') < 0) { el = el.parentNode; }
      if (el && el.getAttribute && String(el.className).indexOf('focusable') >= 0) { activate(el); }
    }, false);
    document.addEventListener('input', function (e) {
      if (e.target && e.target.id === 'search-input') {
        state.query = e.target.value || '';
        state.page = 0;
        renderSearchResults();
      }
    }, false);
    var touchX = 0, touchY = 0;
    document.addEventListener('touchstart', function (e) {
      if (e.touches && e.touches.length === 1) {
        touchX = e.touches[0].clientX;
        touchY = e.touches[0].clientY;
      }
    }, { passive: true });
    document.addEventListener('touchend', function (e) {
      if (!e.changedTouches || !e.changedTouches.length || state.player || state.menuOpen) { return; }
      var dx = e.changedTouches[0].clientX - touchX;
      var dy = e.changedTouches[0].clientY - touchY;
      if (dx > 90 && Math.abs(dx) > Math.abs(dy) * 1.4) {
        clearFiltersAndHome();
        e.preventDefault();
      }
    }, { passive: false });
    setInterval(tick, 30000);
    tick();
    renderTabs();
    setTimeout(function () {
      if (!state.catalog && !(window.WiwyNative && window.WiwyNative.call)) {
        fatal('Puente nativo no disponible. Reinicia la app o reinstala el IPA.');
      }
    }, 5000);
    loadCatalog(false, function () {
      showTab('folders');
      call('ping', {}, function (res) {
        toast('Servicio listo · ' + res.version + ' · ' + (res.luna ? 'Luna' : 'HTTP'));
      }, function () { toast('Servicio en modo HTTP local.'); });
    });
  }

  if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', init); }
  else { init(); }
})();
