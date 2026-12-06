const theme = new URLSearchParams(location.search).get('theme');
const frame = document.getElementById('document');

window.addEventListener('message', function connect(event) {
  if (event.data !== 'office-viewer' || event.ports.length !== 1) return;
  window.removeEventListener('message', connect);
  const port = event.ports[0];
  let worker;
  let timer;

  function report(state) {
    port.postMessage(JSON.stringify(state));
  }

  function fail(message) {
    clearTimeout(timer);
    worker?.terminate();
    worker = null;
    report({ type: 'error', message });
  }

  function request(data) {
    if (!worker) return;
    clearTimeout(timer);
    timer = setTimeout(() => fail('This document took too long to open.'), 30000);
    worker.postMessage(data);
  }

  try {
    worker = new Worker('/worker.js', { type: 'module' });
    worker.onerror = () => fail('Update Android System WebView and reopen the document.');
    worker.onmessage = ({ data }) => {
      switch (data.type) {
        case 'rendered':
          frame.onload = () => {
            frame.onload = null;
            clearTimeout(timer);
            report({
              type: 'rendered',
              position: data.position,
              partial: Boolean(data.view.sheetCut),
            });
          };
          frame.srcdoc = data.html;
          break;
        case 'views':
          report({ type: 'views', names: data.views.map(view => view.name) });
          break;
        case 'password':
          clearTimeout(timer);
          report({ type: 'password', incorrect: data.incorrect === true });
          break;
        case 'error':
          fail(data.message);
          break;
      }
    };
    port.onmessage = message => request(JSON.parse(message.data));
    request({ type: 'open', theme, width: document.documentElement.clientWidth });
  } catch (_) {
    fail('Update Android System WebView and reopen the document.');
  }
});
