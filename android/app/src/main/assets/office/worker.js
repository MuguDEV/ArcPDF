import { Odr } from '/engine/index.js';

let document;
let views;
let expectedType;

function showView(position) {
  const view = views[position];
  if (!view) return;
  const { html } = document.render(view.index);
  self.postMessage({ type: 'rendered', position, view, html });
}

function listViews() {
  if (document.fileType !== expectedType) {
    self.postMessage({ type: 'error', message: 'The file contents do not match its extension.' });
    return;
  }
  views = document.listViews();
  if (views.length === 0) throw new Error('EmptyDocument');
  self.postMessage({ type: 'views', views });
  showView(0);
}

async function open(theme, width) {
  const response = await fetch('/document', { cache: 'no-store' });
  if (!response.ok) {
    self.postMessage({
      type: 'error',
      message: response.status === 413
        ? 'This file exceeds the 32 MB viewing limit.'
        : 'The selected file is unavailable.',
    });
    return;
  }

  const extension = response.headers.get('X-Document-Format');
  const odr = await Odr.load();
  const format = odr.fileTypes().find(type => type.name === extension);
  if (!format) throw new Error('Unsupported file extension');
  expectedType = format.fileType;
  const bytes = new Uint8Array(await response.arrayBuffer());
  document = odr.open(bytes, {
    name: `document.${extension}`,
    fileType: extension === 'txt' ? format.fileType : undefined,
    allowExternalContent: false,
    editable: false,
    colorScheme: theme === 'dark' ? odr.enums.HtmlColorScheme.dark : odr.enums.HtmlColorScheme.light,
    viewportWidth: Math.max(240, width),
    textDocumentPagination: false,
    lazyLayout: false,
    spreadsheetGrid: false,
    spreadsheetCellLimit: 100000,
  });

  // Encrypted OOXML uses a generic container until the contents are decrypted.
  if (document.isPasswordEncrypted()) {
    self.postMessage({ type: 'password' });
  } else {
    listViews();
  }
}

self.onmessage = async ({ data }) => {
  try {
    switch (data.type) {
      case 'open':
        await open(data.theme, data.width);
        break;
      case 'render':
        showView(data.position);
        break;
      case 'unlock':
        try {
          document.decrypt(data.password);
        } catch (error) {
          if (error.name !== 'WrongPassword') throw error;
          self.postMessage({ type: 'password', incorrect: true });
          return;
        }
        listViews();
        break;
    }
  } catch (_) {
    self.postMessage({
      type: 'error',
      message: 'This document could not be opened. It may be damaged or use an unsupported format.',
    });
  }
};
