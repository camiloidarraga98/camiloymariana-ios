import { aisles } from './productos.js';

const storageKey = 'mercado-de-la-casa:lista:v1';
const pending = 'pending';
const bought = 'bought';
const catalog = 'catalog';
const shoppingList = 'list';
const products = new Set(aisles.flatMap(({ categories }) => categories.flatMap(({ items }) => items.map(([id]) => id))));

const byId = (id) => document.getElementById(id);
const ui = {
  catalogBadge: byId('catalog-total'),
  listBadge: byId('list-total'),
  pendingTotal: byId('pending-total'),
  boughtTotal: byId('bought-total'),
  catalogButton: byId('catalog-button'),
  listButton: byId('list-button'),
  catalog: byId('catalog'),
  list: byId('shopping-list'),
  search: byId('search'),
  clearSearch: byId('clear-search'),
  resetSearch: byId('reset-search'),
  emptyList: byId('empty-list'),
  emptySearch: byId('empty-search'),
  browseCatalog: byId('browse-catalog'),
  resetList: byId('reset-list'),
  resetDialog: byId('reset-dialog'),
  status: byId('status'),
  storageMessage: byId('storage-message'),
  progress: byId('purchase-progress'),
  listFilters: byId('list-filters'),
  mobileCatalog: byId('mobile-catalog'),
  mobileList: byId('mobile-list'),
  mobileCount: byId('mobile-count'),
  aisleButtons: [...document.querySelectorAll('[data-aisle]')],
  statusButtons: [...document.querySelectorAll('[data-status]')],
};

let canSave = true;
let selections = readSelections();
let view = catalog;
let aisleFilter = 'all';
let statusFilter = 'all';

function readSelections() {
  let raw;
  try {
    raw = localStorage.getItem(storageKey);
  } catch {
    canSave = false;
    return new Map();
  }

  try {
    const stored = JSON.parse(raw ?? '{}');
    return new Map(Object.entries(stored).filter(([id, status]) =>
      products.has(id) && (status === pending || status === bought),
    ));
  } catch {
    return new Map();
  }
}

function saveSelections() {
  if (!canSave) return;
  try {
    if (selections.size > 0) {
      localStorage.setItem(storageKey, JSON.stringify(Object.fromEntries(selections)));
    } else {
      localStorage.removeItem(storageKey);
    }
  } catch {
    canSave = false;
  }
}

function normalize(value) {
  return value.toLowerCase().normalize('NFD').replace(/\p{M}/gu, '').trim();
}

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text) node.textContent = text;
  return node;
}

function changeSelection(id, status, announcement) {
  if (status) selections.set(id, status);
  else selections.delete(id);
  saveSelections();
  refresh();
  ui.status.textContent = announcement;
}

function createRow([id, name, note], categoryLabel, mode) {
  const row = element('li', 'product');
  const label = element('span', 'product-label');
  label.append(element('span', 'product-name', name));
  if (note) label.append(element('span', 'product-note', note));

  let toggle;
  if (mode === catalog) {
    toggle = element('button', 'product-control');
    toggle.type = 'button';
    const mark = element('span', 'add-mark');
    mark.setAttribute('aria-hidden', 'true');
    toggle.append(mark, label);
    toggle.addEventListener('click', () => {
      if (canSave) selections = readSelections();
      if (selections.has(id)) {
        changeSelection(id, null, `${name} retirado de tu lista.`);
      } else {
        changeSelection(id, pending, `${name} en tu lista.`);
      }
    });
    row.append(toggle);
  } else {
    toggle = element('input', 'buy-check');
    toggle.type = 'checkbox';
    toggle.addEventListener('change', () => {
      if (canSave) selections = readSelections();
      const newStatus = toggle.checked ? bought : pending;
      changeSelection(id, newStatus, `${name} ${toggle.checked ? 'en comprados' : 'por comprar'}.`);
      if (row.hidden || row.closest('.category').hidden) {
        const next = ui.list.querySelector('.category:not([hidden]) .product:not([hidden]) .buy-check');
        (next ?? ui.statusButtons.find(button => button.dataset.status === statusFilter) ?? ui.listButton).focus();
      }
    });

    const control = element('label', 'product-control');
    control.append(toggle, label);
    const remove = element('button', 'icon-button remove', '×');
    remove.type = 'button';
    remove.setAttribute('aria-label', `Quitar ${name} de mi lista`);
    remove.addEventListener('click', () => {
      if (canSave) selections = readSelections();
      changeSelection(id, null, `${name} retirado de tu lista.`);
      const category = row.closest('.category');
      const remainingCheckbox = category.querySelector('.product:not([hidden]) .buy-check');
      const nextControl = remainingCheckbox ?? ui.list.querySelector('.category:not([hidden]) summary');
      (nextControl ?? ui.browseCatalog).focus();
    });
    row.append(control, remove);
  }

  return { id, row, toggle, searchText: normalize(`${name} ${categoryLabel}`) };
}

const categoryPaths = [
  'M12 8c-2-4-6-4-8-1-3 4 1 12 4 12 2 0 2-1 4-1s2 1 4 1c3 0 7-8 4-12-2-3-6-3-8 1m0 0c0-4 2-6 5-6',
  'M5 16c-4-6 3-12 9-12 5 0 7 3 6 7-1 5-6 8-10 8-2 0-4-1-5-3Zm3-2c-1-2 2-4 4-3s1 3-1 4c-1 1-2 0-3-1Z',
  'M8 3h8v3l3 4v10H5V10l3-4Zm0 3h8M5 10h14m-7 2v6',
  'M6 18c-3 0-4-2-4-4 0-6 6-9 12-9 5 0 8 2 8 6 0 6-8 7-16 7Zm3-9 2 3m3-4 2 3',
  'M12 2v20M3 7l18 10M3 17 21 7M8 4l4 4 4-4M8 20l4-4 4 4',
  'M12 21V4m0 7c-4 0-6-2-6-5 4 0 6 2 6 5Zm0 5c5 0 7-3 7-6-4 0-7 3-7 6Zm0 4c-5 0-8-2-8-6 4 0 8 2 8 6Z',
  'M10 3h4m-3 0v5l-5 4v8h12v-8l-5-4V3M6 15h12',
  'M5 7h14l-2 13H7L5 7Zm-1 0h16m-7 0 2-5h4',
  'M9 8h8v12H6V11l3-3Zm2 0V4h7m-5 0h5M5 16h12',
  'M4 4h16v16H4zM4 8h16m-4-2h1m-8 8a3 3 0 1 0 6 0 3 3 0 1 0-6 0',
  'M9 8h7l3 4v8H6V12l3-4Zm1 0V4h7l2 2h-6m-4 9h10',
  'M4 8h16v11H4zM3 8l2-3h14l2 3M9 11h6',
  'M7 14c2-3 3-4 5-4s3 1 5 4c2 3-1 5-5 3-4 2-7 0-5-3ZM5 10l-2-2m6-1-1-3m7 3 1-3m3 6 2-2',
  'M9 4h6v5h5v6h-5v5H9v-5H4V9h5Z',
];
function categoryIcon(index) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('class', 'icon category-icon');
  svg.setAttribute('aria-hidden', 'true');
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('d', categoryPaths[index]);
  svg.append(path);
  return svg;
}
function createView(pane, mode) {
  let iconIndex = 0;
  const sections = aisles.map(({ label, categories }, aisleIndex) => {
    const section = element('section', 'aisle');
    section.dataset.aisleIndex = aisleIndex;
    section.append(element('h2', '', label));
    const groups = categories.map((category) => {
      const details = element('details', 'category');
      details.open = mode === shoppingList;
      const summary = element('summary');
      const count = element('span', 'count category-count');
      summary.append(categoryIcon(iconIndex++), element('span', 'category-name', category.label), count);
      const list = element('ul', 'products');
      const rows = category.items.map((item) => createRow(item, category.label, mode));
      list.append(...rows.map(({ row }) => row));
      details.append(summary, list);
      section.append(details);
      return { details, count, rows, openBeforeSearch: false };
    });
    pane.append(section);
    return { section, groups };
  });
  return { sections, wasSearching: false };
}

const panes = {
  [catalog]: createView(ui.catalog, catalog),
  [shoppingList]: createView(ui.list, shoppingList),
};

function filterView(tokens) {
  const pane = panes[view];
  const searching = tokens.length > 0;
  let matches = 0;

  for (const [index, { section, groups }] of pane.sections.entries()) {
    const aisleMatches = aisleFilter === 'all' || aisleFilter === String(index);
    let sectionCount = 0;
    for (const group of groups) {
      let groupCount = 0;

      for (const { id, row, toggle, searchText } of group.rows) {
        const status = selections.get(id);
        const statusMatches = view === catalog || (Boolean(status) && (statusFilter === 'all' || status === statusFilter));
        const visible = aisleMatches && statusMatches && tokens.every((word) => searchText.includes(word));
        row.hidden = !visible;
        if (visible) groupCount += 1;

        if (view === catalog) {
          toggle.setAttribute('aria-pressed', String(Boolean(status)));
        } else {
          toggle.checked = status === bought;
          row.dataset.bought = String(toggle.checked);
        }
      }

      group.details.hidden = groupCount === 0;
      group.count.textContent = groupCount;
      if (searching && !pane.wasSearching) group.openBeforeSearch = group.details.open;
      if (!searching && pane.wasSearching) group.details.open = group.openBeforeSearch;
      if (searching && groupCount > 0) group.details.open = true;
      sectionCount += groupCount;
    }
    section.hidden = sectionCount === 0;
    matches += sectionCount;
  }

  const shownSections = pane.sections.filter(({section}) => !section.hidden);
  pane.sections.forEach(({section}) => section.classList.toggle('single-aisle', shownSections.length === 1 && !section.hidden));
  pane.wasSearching = searching;
  return matches;
}

function refresh() {
  const isCatalog = view === catalog;
  const query = normalize(ui.search.value);
  const tokens = query ? query.split(/\s+/) : [];
  const matches = filterView(tokens);
  const emptyList = !isCatalog && selections.size === 0;
  const numberBought = [...selections.values()].filter((status) => status === bought).length;

  ui.catalog.hidden = !isCatalog;
  ui.list.hidden = isCatalog;
  ui.catalogButton.setAttribute('aria-pressed', String(isCatalog));
  ui.listButton.setAttribute('aria-pressed', String(!isCatalog));
  ui.clearSearch.hidden = ui.search.value.length === 0;
  ui.emptyList.hidden = !emptyList;
  ui.emptySearch.hidden = matches > 0 || emptyList;
  ui.resetList.hidden = isCatalog || emptyList || Boolean(query);
  ui.listBadge.textContent = selections.size;
  ui.mobileCount.textContent = selections.size;
  ui.mobileCatalog.setAttribute('aria-pressed', String(isCatalog));
  ui.mobileList.setAttribute('aria-pressed', String(!isCatalog));
  const numberPending = selections.size - numberBought;
  ui.pendingTotal.textContent = numberPending;
  ui.listFilters.hidden = isCatalog || emptyList;
  ui.aisleButtons.forEach(button => button.setAttribute('aria-pressed', String(button.dataset.aisle === aisleFilter)));
  ui.statusButtons.forEach(button => button.setAttribute('aria-pressed', String(button.dataset.status === statusFilter)));
  ui.progress.max = Math.max(selections.size, 1);
  ui.progress.value = numberBought;
  ui.boughtTotal.textContent = numberBought;
  ui.storageMessage.hidden = canSave;
}

function switchView(next) {
  if (view === next) return;
  view = next;
  aisleFilter = 'all';
  statusFilter = 'all';
  ui.search.value = '';
  refresh();
  const market = byId('mercado');
  if (market.getBoundingClientRect().top < 0) market.scrollIntoView({ block: 'start' });
}

function clearSearch() {
  ui.search.value = '';
  refresh();
  ui.search.focus();
}

ui.catalogBadge.textContent = products.size;
ui.catalogButton.addEventListener('click', () => switchView(catalog));
ui.listButton.addEventListener('click', () => switchView(shoppingList));
ui.search.addEventListener('input', refresh);
ui.clearSearch.addEventListener('click', clearSearch);
ui.resetSearch.addEventListener('click', () => {
  aisleFilter = 'all';
  statusFilter = 'all';
  clearSearch();
});
ui.aisleButtons.forEach(button => button.addEventListener('click', () => {
  aisleFilter = button.dataset.aisle;
  refresh();
}));
ui.statusButtons.forEach(button => button.addEventListener('click', () => {
  statusFilter = button.dataset.status;
  refresh();
}));
ui.mobileCatalog.addEventListener('click', () => switchView(catalog));
ui.mobileList.addEventListener('click', () => switchView(shoppingList));
ui.browseCatalog.addEventListener('click', () => {
  switchView(catalog);
  (ui.catalogButton.getClientRects().length ? ui.catalogButton : ui.mobileCatalog).focus();
});
ui.resetList.addEventListener('click', () => {
  ui.resetDialog.returnValue = '';
  ui.resetDialog.showModal();
});
ui.resetDialog.addEventListener('close', () => {
  if (ui.resetDialog.returnValue !== 'reset') return;
  selections.clear();
  saveSelections();
  refresh();
  ui.browseCatalog.focus();
  ui.status.textContent = 'La lista está vacía.';
});
window.addEventListener('storage', (event) => {
  if (canSave && (event.key === storageKey || event.key === null)) {
    selections = readSelections();
    refresh();
  }
});

refresh();
