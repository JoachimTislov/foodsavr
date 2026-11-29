// Clickable flow preview. Reads the flow (steps, branches, which control
// leads where) from the embedded JSON and shows each step's standalone
// screen page in a device-sized iframe.
(function () {
  var flow = JSON.parse(document.getElementById('flow').textContent);
  var byId = {};
  flow.steps.forEach(function (s) { byId[s.id] = s; });
  var hash = new URLSearchParams(location.hash.slice(1));
  var state = {
    step: byId[hash.get('step')] ? hash.get('step') : flow.start,
    size: hash.get('size') || 'compact',
    theme: hash.get('theme') || 'light',
    hot: hash.get('hot') !== '0',
    history: [],
  };
  var app = document.getElementById('app');

  function variantFor(step) {
    var want = state.size + '-' + state.theme;
    if (step.variants[want]) return { v: step.variants[want], key: want, exact: true };
    var sameSize = state.size + '-light';
    if (step.variants[sameSize]) return { v: step.variants[sameSize], key: sameSize, exact: false };
    var key = step.variants['compact-' + state.theme] ? 'compact-' + state.theme : 'compact-light';
    return { v: step.variants[key], key: key, exact: false };
  }

  function el(tag, attrs, children) {
    var n = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) {
      if (k === 'text') n.textContent = attrs[k];
      else if (k.slice(0, 2) === 'on') n.addEventListener(k.slice(2), attrs[k]);
      else n.setAttribute(k, attrs[k]);
    });
    (children || []).forEach(function (c) { if (c) n.appendChild(c); });
    return n;
  }

  function go(id, push) {
    if (push !== false && id !== state.step) state.history.push(state.step);
    state.step = id;
    draw();
  }

  function seg(name, options, current, onPick) {
    return el('div', { class: 'pv__seg', role: 'radiogroup', 'aria-label': name }, options.map(function (o) {
      return el('button', { type: 'button', role: 'radio', 'aria-checked': String(o[0] === current), class: o[0] === current ? 'on' : '', text: o[1], onclick: function () { onPick(o[0]); } });
    }));
  }

  var frame;
  function sendHot() {
    var step = byId[state.step];
    if (frame && frame.contentWindow) frame.contentWindow.postMessage({ type: 'fs-hotspots', show: state.hot, actions: Object.keys(step.on) }, '*');
  }

  window.addEventListener('message', function (e) {
    var d = e.data || {};
    if (d.type === 'fs-ready') sendHot();
    if (d.type === 'fs-action') {
      var t = byId[state.step].on[d.action];
      if (t) go(t.to);
    }
  });

  function draw() {
    var step = byId[state.step];
    var pick = variantFor(step);
    var size = flow.sizes[pick.v.size];
    history.replaceState(null, '', '#step=' + state.step + '&size=' + state.size + '&theme=' + state.theme + (state.hot ? '' : '&hot=0'));
    app.textContent = '';

    var actions = Object.keys(step.on).map(function (a) {
      var t = step.on[a];
      return el('li', {}, [el('button', { type: 'button', class: 'pv__act', onclick: function () { go(t.to); } }, [
        el('span', { class: 'pv__actlabel', text: t.label }),
        el('span', { class: 'pv__actto', text: '→ ' + byId[t.to].n + '. ' + byId[t.to].title }),
      ])]);
    });

    var side = el('aside', { class: 'pv__side' }, [
      el('a', { href: '../../index.html', class: 'pv__home', text: 'Preview home' }),
      el('h1', { text: flow.title }),
      el('p', { class: 'pv__desc', text: flow.description }),
      el('div', { class: 'pv__controls' }, [
        seg('Window size', [['compact', 'Compact'], ['medium', 'Medium'], ['expanded', 'Expanded']], state.size, function (v) { state.size = v; draw(); }),
        seg('Theme', [['light', 'Light'], ['dark', 'Dark']], state.theme, function (v) { state.theme = v; draw(); }),
        el('label', { class: 'pv__check' }, [
          (function () { var c = el('input', { type: 'checkbox', onchange: function (e) { state.hot = e.target.checked; sendHot(); } }); c.checked = state.hot; return c; })(),
          el('span', { text: 'Show tappable controls' }),
        ]),
        el('div', { class: 'pv__nav' }, [
          el('button', { type: 'button', class: 'pv__btn', text: 'Back', onclick: function () { if (state.history.length) go(state.history.pop(), false); } }),
          el('button', { type: 'button', class: 'pv__btn', text: 'Restart', onclick: function () { state.history = []; go(flow.start, false); } }),
          el('a', { class: 'pv__btn', href: 'board.html', text: 'Board' }),
        ]),
      ]),
      el('h2', { text: 'Step ' + step.n + ' of ' + flow.steps.length + ': ' + step.title }),
      step.note ? el('p', { class: 'pv__note', text: step.note }) : null,
      el('h3', { text: actions.length ? 'From here' : 'End of flow' }),
      el('ul', { class: 'pv__acts' }, actions),
      el('h3', { text: 'Steps' }),
      el('ol', { class: 'pv__steps' }, flow.steps.map(function (s) {
        return el('li', {}, [el('button', { type: 'button', class: s.id === state.step ? 'on' : '', 'aria-current': s.id === state.step ? 'step' : 'false', onclick: function () { go(s.id); }, text: s.n + '. ' + s.title })]);
      })),
    ]);

    frame = el('iframe', { class: 'pv__frame', src: pick.v.href, title: step.title, width: String(size.width), height: String(size.height) });
    var avail = Math.max(320, window.innerHeight - 96);
    var scale = Math.min(1, avail / size.height, (window.innerWidth - 400) / size.width);
    var holder = el('div', { class: 'pv__holder', style: 'width:' + Math.round(size.width * scale) + 'px;height:' + Math.round(size.height * scale) + 'px' }, [frame]);
    frame.style.transform = 'scale(' + scale + ')';
    var stage = el('main', { class: 'pv__stage' }, [
      el('p', { class: 'pv__variant', text: pick.key + (pick.exact ? '' : ' (no ' + state.size + '-' + state.theme + ' drawing for this step)') + ' · ' + Math.round(scale * 100) + '%' }),
      holder,
      el('a', { class: 'pv__open', href: pick.v.href, target: '_blank', text: 'Open screen alone' }),
    ]);
    app.appendChild(el('div', { class: 'pv' }, [side, stage]));
  }

  window.addEventListener('resize', draw);
  draw();
})();
