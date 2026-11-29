// Runs inside every generated screen page. Screens know nothing about flows:
// a click on any [data-action] control is reported to the parent preview,
// which looks the action up in the flow data. Pages work standalone too.
(function () {
  var style = document.createElement('style');
  style.textContent = '.fs-hot{outline:3px dashed #d0008f!important;outline-offset:2px!important;}';
  document.head.appendChild(style);

  document.addEventListener('click', function (e) {
    var el = e.target.closest('[data-action]');
    if (!el) return;
    if (el.tagName === 'A' || el.tagName === 'BUTTON') e.preventDefault();
    if (window.parent !== window) window.parent.postMessage({ type: 'fs-action', action: el.getAttribute('data-action') }, '*');
  });

  window.addEventListener('message', function (e) {
    var d = e.data || {};
    if (d.type !== 'fs-hotspots') return;
    var nodes = document.querySelectorAll('[data-action]');
    for (var i = 0; i < nodes.length; i++) {
      var on = d.show && d.actions.indexOf(nodes[i].getAttribute('data-action')) >= 0;
      nodes[i].classList.toggle('fs-hot', on);
    }
  });

  if (window.parent !== window) window.parent.postMessage({ type: 'fs-ready' }, '*');
})();
