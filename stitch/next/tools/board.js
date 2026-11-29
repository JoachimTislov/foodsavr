// Overview board: every step of a flow with a live thumbnail, its note and
// where each control leads. Built from the same embedded flow data.
(function () {
  var flow = JSON.parse(document.getElementById('flow').textContent);
  var byId = {};
  flow.steps.forEach(function (s) { byId[s.id] = s; });
  var root = document.getElementById('board');
  var SCALE = 0.5;

  function el(tag, attrs, children) {
    var n = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) {
      if (k === 'text') n.textContent = attrs[k];
      else n.setAttribute(k, attrs[k]);
    });
    (children || []).forEach(function (c) { if (c) n.appendChild(c); });
    return n;
  }

  var cards = flow.steps.map(function (s) {
    var v = s.variants['compact-light'] || s.variants[Object.keys(s.variants)[0]];
    var size = flow.sizes[v.size];
    var thumb = el('div', { class: 'bd__thumb', style: 'width:' + size.width * SCALE + 'px;height:' + size.height * SCALE + 'px' }, [
      el('iframe', { src: v.href, title: s.title, width: String(size.width), height: String(size.height), tabindex: '-1', style: 'transform:scale(' + SCALE + ')' }),
    ]);
    var edges = Object.keys(s.on).map(function (a) {
      var t = s.on[a];
      return el('li', {}, [el('span', { class: 'bd__ctl', text: t.label }), el('span', { text: ' → ' }), el('a', { href: '#' + t.to, text: byId[t.to].n + '. ' + byId[t.to].title })]);
    });
    var branches = Object.keys(s.on).length > 1 ? el('span', { class: 'bd__branch', text: Object.keys(s.on).length + ' ways on' }) : null;
    return el('article', { class: 'bd__card', id: s.id }, [
      el('header', { class: 'bd__cardhead' }, [el('span', { class: 'bd__n', text: String(s.n) }), el('h2', { text: s.title }), branches]),
      thumb,
      s.note ? el('p', { class: 'bd__note', text: s.note }) : null,
      el('ul', { class: 'bd__edges' }, edges.length ? edges : [el('li', { class: 'bd__end', text: 'End of flow' })]),
      el('p', { class: 'bd__variants', text: 'Drawn: ' + Object.keys(s.variants).join(', ') }),
      el('p', { class: 'bd__src', text: 'screens/' + s.screen + '.mjs #' + s.state }),
    ]);
  });

  root.appendChild(el('header', { class: 'bd__head' }, [
    el('h1', { text: flow.title + ': overview' }),
    el('p', { text: flow.description }),
    el('p', {}, [el('a', { href: 'preview.html', text: 'Open clickable preview' }), document.createTextNode(' · '), el('a', { href: '../../index.html', text: 'Preview home' })]),
  ]));
  root.appendChild(el('div', { class: 'bd__grid' }, cards));
})();
