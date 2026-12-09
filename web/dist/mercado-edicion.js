import { aisles as baseAisles } from './productos.js';

const storageKey = 'mercado-de-la-casa:lista:v1';
const pending = 'pending';
const bought = 'bought';
const catalog = 'catalog';
const shoppingList = 'list';
const initialAisles = baseAisles.map(({label,categories},i)=>({label,categories:categories.map((category,j)=>({...category,key:`${i}:${j}`}))}));
const categoryKeys = new Set(initialAisles.flatMap(({categories}) => categories.map(category => category.key)));
let aisles = initialAisles;
let products = getProducts();
let serverReady = false;
let editing = false;
let refreshPromise;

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
  add: byId('new-product'),
  editor: byId('product-dialog'),
  form: byId('product-form'),
  name: byId('product-name'),
  category: byId('product-category'),
  error: byId('product-error'),
  connectionError: byId('catalog-error'),
  toast: byId('catalog-toast'),
  feedback: byId('catalog-feedback'),
  undo: byId('undo-product'),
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
let undoRemoval;
let lastCategory;
let hideToastTimer;
let view = catalog;
let aisleFilter = 'all';
let statusFilter = 'all';

function getProducts() {
  return new Set(aisles.flatMap(({categories}) => categories.flatMap(({items}) => items.map(([id]) => id))));
}

async function api(path='', method='GET', body) {
  const response = await fetch('/api/catalog'+path,{
    method, cache:'no-store', credentials:'omit',
    headers: body ? {'Content-Type':'application/json'} : undefined,
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(8000),
  });
  const payload = await response.json();
  if (!response.ok) throw new Error(payload.error || 'No se pudo actualizar el catálogo.');
  return payload;
}

function connectionMessage(message) {
  ui.connectionError.hidden = !message;
  ui.connectionError.textContent = message || '';
}

function syncPublicCatalog(openKey, skipQueue=false) {
  if (refreshPromise && !skipQueue) return refreshPromise;
  const current = api().then(({aisles:incoming}) => {
    if (!Array.isArray(incoming) || incoming.length !== initialAisles.length) throw new Error('Catálogo inválido.');
    const changed = JSON.stringify(aisles) !== JSON.stringify(incoming);
    aisles = incoming;
    products = getProducts();
    if (canSave) selections = readSelections();
    else selections = new Map([...selections].filter(([id])=>products.has(id)));
    serverReady = true;
    connectionMessage('');
    if (changed || openKey) rebuildCatalog(openKey);
    else refresh();
    return true;
  }).catch(() => {
    serverReady = false;
    connectionMessage('No se pudo cargar el catálogo compartido. Vuelve a abrir o recargar la página para editar.');
    refresh();
    return false;
  }).finally(() => { if (refreshPromise === current) refreshPromise = null; });
  refreshPromise = current;
  return current;
}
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
  row.dataset.product = id;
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
    const menu = element('details', 'product-options');
    const dots = element('summary', 'product-dots', '···');
    dots.setAttribute('aria-label', `Opciones de ${name}`);
    dots.addEventListener('click', () => closeProductMenus(menu));
    const removeCatalog = element('button', 'product-remove', 'Quitar del catálogo');
    removeCatalog.type = 'button';
    removeCatalog.addEventListener('click', () => {
      const groupKey = row.closest('.category').dataset.category;
      removeFromCatalog(id, name, groupKey);
    });
    menu.append(dots, removeCatalog);
    row.append(toggle, menu);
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
      details.dataset.category = category.key;
      details.open = mode === shoppingList;
      const summary = element('summary');
      summary.addEventListener('click', () => { if (mode === catalog) lastCategory = category.key; });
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

let panes = {
  [catalog]: createView(ui.catalog, catalog),
  [shoppingList]: createView(ui.list, shoppingList),
};

function rebuildCatalog(openKey) {
  const openKeys = new Set([...ui.catalog.querySelectorAll('.category[open]')].map(group => group.dataset.category));
  if (openKey) openKeys.add(openKey);
  ui.catalog.replaceChildren();
  ui.list.replaceChildren();
  panes = { [catalog]: createView(ui.catalog, catalog), [shoppingList]: createView(ui.list, shoppingList) };
  for (const group of ui.catalog.querySelectorAll('.category')) group.open = openKeys.has(group.dataset.category);
  refresh();
}

function closeProductMenus(except) {
  for (const menu of ui.catalog.querySelectorAll('.product-options[open]')) {
    if (menu !== except) menu.open = false;
  }
}

function dismissCatalogFeedback() {
  clearTimeout(hideToastTimer);
  ui.toast.hidden = true;
  undoRemoval = null;
}

function showCatalogFeedback(message, removal) {
  clearTimeout(hideToastTimer);
  undoRemoval = removal ?? null;
  ui.undo.hidden = !undoRemoval;
  ui.toast.hidden = false;
  ui.feedback.textContent = message;
  if (!undoRemoval) hideToastTimer = setTimeout(dismissCatalogFeedback, 5200);
}

async function removeFromCatalog(id, name, groupKey) {
  if (!products.has(id) || editing || !serverReady) return;
  editing = true;
  refresh();
  if (canSave) selections = readSelections();
  const previous = selections.get(id);
  try {
    await api('/products/'+encodeURIComponent(id), 'DELETE');
    selections.delete(id);
    saveSelections();
    const synced = await syncPublicCatalog(groupKey,true);
    if (synced) {
      const group = [...ui.catalog.querySelectorAll('.category')].find(g => g.dataset.category === groupKey && !g.hidden);
      (group?.querySelector('summary') ?? ui.add).focus();
    }
    showCatalogFeedback(`${name} se quitó del catálogo.`, {id,name,groupKey,previous});
  } catch(err) {
    showCatalogFeedback(err.message || 'No se pudo quitar el producto.');
  } finally { editing=false; refresh(); }
}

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

  ui.catalogBadge.textContent = products.size;
  ui.add.hidden = !isCatalog;
  ui.add.disabled = !serverReady || editing;
  ui.form.querySelector('[type=submit]').disabled = editing;
  ui.undo.disabled = editing;
  for (const button of ui.catalog.querySelectorAll('.product-remove')) button.disabled = !serverReady || editing;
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
  closeProductMenus();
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
ui.search.addEventListener('input', () => { closeProductMenus(); refresh(); });
ui.clearSearch.addEventListener('click', clearSearch);
ui.resetSearch.addEventListener('click', () => {
  aisleFilter = 'all';
  statusFilter = 'all';
  clearSearch();
});
ui.aisleButtons.forEach(button => button.addEventListener('click', () => {
  closeProductMenus();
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
const refreshWhenVisible = () => {
  if (document.visibilityState === 'visible' && !editing && !ui.editor.open) syncPublicCatalog();
};
window.addEventListener('focus', refreshWhenVisible);
document.addEventListener('visibilitychange', refreshWhenVisible);
setInterval(refreshWhenVisible, 30000);

for (const [i, {label,categories}] of baseAisles.entries()) {
  const group = element('optgroup');
  group.label = label;
  categories.forEach(({label}, j) => {
    const option = element('option', '', label);
    option.value = `${i}:${j}`;
    group.append(option);
  });
  ui.category.append(group);
}
ui.add.addEventListener('click', () => {
  closeProductMenus();
  ui.form.reset();
  ui.error.hidden = true;
  ui.category.value = (lastCategory && (aisleFilter === 'all' || lastCategory.startsWith(aisleFilter + ':'))) ?
    lastCategory : aisleFilter === 'all' ? '0:0' : aisleFilter + ':0';
  ui.editor.showModal();
});
byId('cancel-product').addEventListener('click', () => ui.editor.close());
ui.name.addEventListener('input', () => { ui.error.hidden = true; });
ui.category.addEventListener('change', () => { ui.error.hidden = true; });
ui.form.addEventListener('submit', async event => {
  event.preventDefault();
  if (editing || !serverReady) return;
  const name = ui.name.value.trim().replace(/\s+/g, ' ');
  const category = ui.category.value;
  if (!name || !categoryKeys.has(category)) {
    ui.error.hidden = false;
    ui.error.textContent = 'Escribe el nombre del producto y elige una categoría.';
    ui.name.focus();
    return;
  }
  editing = true;
  refresh();
  try {
    const {product} = await api('/products', 'POST', {name,category});
    lastCategory = category;
    ui.search.value = '';
    aisleFilter = 'all';
    ui.editor.close();
    const synced = await syncPublicCatalog(category,true);
    if (synced) {
      const group = [...ui.catalog.querySelectorAll('.category')].find(g => g.dataset.category === category);
      if (group) group.open = true;
      [...ui.catalog.querySelectorAll('.product')].find(row => row.dataset.product === product.id)?.querySelector('.product-control')?.focus();
    }
    showCatalogFeedback(`${product.name} se añadió al catálogo.`);
  } catch (err) {
    ui.error.hidden = false;
    ui.error.textContent = err.message || 'No se pudo añadir el producto.';
    ui.name.focus();
  } finally { editing=false; refresh(); }
});
ui.undo.addEventListener('click', async () => {
  if (!undoRemoval || editing) return;
  const {id, name, groupKey, previous} = undoRemoval;
  editing = true;
  refresh();
  try {
    await api('/products/'+encodeURIComponent(id)+'/restore','POST');
    const synced = await syncPublicCatalog(groupKey,true);
    if (synced && previous) {
      selections.set(id,previous);
      saveSelections();
    }
    const group = [...ui.catalog.querySelectorAll('.category')].find(g => g.dataset.category === groupKey && !g.hidden);
    (group?.querySelector('summary') ?? ui.add).focus();
    showCatalogFeedback(`${name} volvió al catálogo.`);
  } catch(err) {
    showCatalogFeedback(err.message || 'No se pudo restaurar el producto.', {id,name,groupKey,previous});
  } finally { editing=false; refresh(); }
});
byId('dismiss-feedback').addEventListener('click', dismissCatalogFeedback);
document.addEventListener('click', event => {
  if (!event.target.closest('.product-options')) closeProductMenus();
});
document.addEventListener('keydown', event => {
  if (event.key !== 'Escape') return;
  const opened = event.target.closest('.product-options[open]');
  if (opened) {
    opened.open = false;
    opened.querySelector('summary').focus();
  }
});

refresh();
syncPublicCatalog();
