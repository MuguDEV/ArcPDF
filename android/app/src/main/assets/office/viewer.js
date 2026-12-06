const theme = new URLSearchParams(location.search).get('theme');
document.documentElement.classList.toggle('dark', theme === 'dark');

const navigation = document.getElementById('navigation');
const previous = document.getElementById('previous');
const next = document.getElementById('next');
const views = document.getElementById('views');
const notice = document.getElementById('notice');
const status = document.getElementById('status');
const unlock = document.getElementById('unlock');
const password = document.getElementById('password');
const frame = document.getElementById('document');
let position = 0;
let worker;
let timer;
let pending = false;

function updateNavigation() {
  previous.disabled = pending || position === 0;
  next.disabled = pending || position >= views.options.length - 1;
  views.disabled = pending;
}

function fail(message) {
  clearTimeout(timer);
  worker?.terminate();
  frame.hidden = navigation.hidden = unlock.hidden = notice.hidden = true;
  status.textContent = message;
  status.hidden = false;
}

function request(data) {
  pending = true;
  updateNavigation();
  clearTimeout(timer);
  timer = setTimeout(() => fail('This document took too long to open.'), 30000);
  worker.postMessage(data);
}

function render(position) {
  request({ type: 'render', position });
}

previous.addEventListener('click', () => render(position - 1));
next.addEventListener('click', () => render(position + 1));
views.addEventListener('change', () => render(views.selectedIndex));
unlock.addEventListener('submit', event => {
  event.preventDefault();
  request({ type: 'unlock', password: password.value });
  password.value = '';
  unlock.hidden = true;
  status.textContent = 'Unlocking document…';
});

try {
  worker = new Worker('/worker.js', { type: 'module' });
  worker.onerror = () => fail('Update Android System WebView and reopen the document.');
  worker.onmessage = ({ data }) => {
    switch (data.type) {
      case 'views':
        views.replaceChildren(...data.views.map((view, index) =>
          new Option(view.name || `Page ${index + 1}`, String(index))));
        navigation.hidden = data.views.length < 2;
        updateNavigation();
        break;
      case 'rendered':
        clearTimeout(timer);
        position = views.selectedIndex = data.position;
        frame.srcdoc = data.html;
        frame.hidden = false;
        status.hidden = true;
        notice.hidden = !data.view.sheetCut;
        notice.textContent = data.view.sheetCut
          ? 'This sheet is too large to display in full.'
          : '';
        pending = false;
        updateNavigation();
        break;
      case 'password':
        clearTimeout(timer);
        pending = false;
        unlock.hidden = false;
        status.textContent = data.incorrect
          ? 'Incorrect password. Try again.'
          : 'Enter the password to open this document.';
        password.focus();
        break;
      case 'error':
        fail(data.message);
        break;
    }
  };
  request({ type: 'open', theme, width: document.documentElement.clientWidth });
} catch (_) {
  fail('Update Android System WebView and reopen the document.');
}
