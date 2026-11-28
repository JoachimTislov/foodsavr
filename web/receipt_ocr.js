// Reads receipt photos in the browser. The photo never leaves the device; only
// the pinned reader engine and its Norwegian language data are downloaded.
(function () {
  const CDN = 'https://cdn.jsdelivr.net/npm/';
  const LIBRARY = CDN + 'tesseract.js@7.0.0/dist/tesseract.min.js';
  const LIBRARY_INTEGRITY =
    'sha384-2BQ3U3OdKOb0Uczxqr41I9UvZkzr4V9Hv8uSzMMZAlmhsFClvdZX5wi5fDCzG+tM';
  // Large enough to read small receipt print, small enough for a phone.
  const MAX_SIDE = 2400;

  let worker = null;
  let onProgress = null;

  function loadLibrary() {
    if (window.Tesseract) return Promise.resolve();
    return new Promise((resolve, reject) => {
      const script = document.createElement('script');
      script.src = LIBRARY;
      script.integrity = LIBRARY_INTEGRITY;
      script.crossOrigin = 'anonymous';
      script.onload = () => resolve();
      script.onerror = () => {
        script.remove();
        reject(new Error('The receipt reader could not be downloaded.'));
      };
      document.head.appendChild(script);
    });
  }

  function getWorker() {
    if (!worker) {
      worker = loadLibrary()
        .then(() =>
          window.Tesseract.createWorker('nor', 1, {
            workerPath: CDN + 'tesseract.js@7.0.0/dist/worker.min.js',
            corePath: CDN + 'tesseract.js-core@7.0.0',
            langPath: CDN + '@tesseract.js-data/nor@1.0.0/4.0.0_best_int',
            logger: (message) => {
              if (message.status === 'recognizing text' && onProgress) {
                onProgress(message.progress);
              }
            },
          }),
        )
        .catch((error) => {
          // A later attempt, for example back online, starts over.
          worker = null;
          throw error;
        });
    }
    return worker;
  }

  // Opens the camera app or the picture picker. It must run inside the user's
  // tap, so nothing may be awaited before the click.
  function pickImage(useCamera) {
    return new Promise((resolve) => {
      const input = document.createElement('input');
      input.type = 'file';
      input.accept = 'image/*';
      // The attribute, not the property, which not every browser reflects.
      if (useCamera) input.setAttribute('capture', 'environment');
      input.style.display = 'none';
      const done = (file) => {
        input.remove();
        resolve(file);
      };
      input.addEventListener('change', () => done(input.files[0] || null));
      input.addEventListener('cancel', () => done(null));
      document.body.appendChild(input);
      input.click();
    });
  }

  // Applies the photo's orientation and limits its size.
  async function toCanvas(file) {
    const bitmap = await createImageBitmap(file, {
      imageOrientation: 'from-image',
    });
    const scale = Math.min(1, MAX_SIDE / Math.max(bitmap.width, bitmap.height));
    const canvas = document.createElement('canvas');
    canvas.width = Math.round(bitmap.width * scale);
    canvas.height = Math.round(bitmap.height * scale);
    canvas.getContext('2d').drawImage(bitmap, 0, 0, canvas.width, canvas.height);
    bitmap.close();
    return canvas;
  }

  // Resolves with the rows of words as JSON, or null when no photo was chosen.
  async function read(source, progress) {
    const file = await pickImage(source === 'camera');
    if (!file) return null;
    onProgress = progress;
    try {
      const reader = await getWorker();
      const { data } = await reader.recognize(
        await toCanvas(file),
        {},
        { blocks: true },
      );
      const lines = [];
      for (const block of data.blocks || []) {
        for (const paragraph of block.paragraphs) {
          for (const line of paragraph.lines) {
            lines.push({
              words: line.words.map((word) => ({
                text: word.text,
                box: [word.bbox.x0, word.bbox.y0, word.bbox.x1, word.bbox.y1],
              })),
            });
          }
        }
      }
      return JSON.stringify({ lines });
    } finally {
      onProgress = null;
    }
  }

  window.lettmatReceiptOcr = { read };
})();
