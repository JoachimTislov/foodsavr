// Records the page height once fonts are ready, for the renderer
// (tools/render.mjs reads it from --dump-dom output). Generated pages only.
(function () {
  function record() {
    var h = Math.ceil(Math.max(document.documentElement.scrollHeight, document.body.scrollHeight));
    document.documentElement.setAttribute('data-render-height', String(h));
  }
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(function () { setTimeout(record, 50); });
  else window.addEventListener('load', record);
})();
