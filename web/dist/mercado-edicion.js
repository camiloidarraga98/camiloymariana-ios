import { aisles as baseAisles } from './productos.js';
import { connectMarket } from './en-vivo.js?v=11';
import { setupPurchases } from './compras.js?v=11';

const storageKey = 'mercado-de-la-casa:lista:v1';
const pending = 'pending';
const bought = 'bought';
const catalog = 'catalog';
const shoppingList = 'list';
const initialAisles = baseAisles.map(({label,categories},i)=>({label,categories:categories.map((category,j)=>({...category,key:`${i}:${j}`}))}));
const categoryKeys = new Set(initialAisles.flatMap(({categories}) => categories.map(category => category.key)));
let aisles = initialAisles;
const baseProducts = getProducts();
let products = baseProducts;
let serverReady = false;
let editing = false;
let refreshPromise;

const byId = (id) => document.getElementById(id);
const ui = {
  market: byId('mercado'),
  mobileAdd: byId('mobile-add'),
  allCategories: byId('all-categories'),
  layouts: byId('layouts'),
  basket: byId('basket-preview'),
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
  clearBought: byId('clear-bought'),
  liveStatus: byId('live-status'),
  connection: byId('connection'),
  noteDialog: byId('note-dialog'),
  note: byId('item-note'),
  resetDialog: byId('reset-dialog'),
  status: byId('status'),
  listMessage: byId('list-message'),
  importList: byId('import-list'),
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

let selections = new Map();
let revision = null;
let listAvailable = false;
let savingList = false;
let listRead;
let legacySelections = readLegacySelections();
let resetRevision;
let resetBoughtOnly;
let originalNoteItem;
let connection = 'connecting';
let undoRemoval;
let lastCategory;
let hideToastTimer;
let view = catalog;
let aisleFilter = 'all';
let statusFilter = 'all';
let layout = 'grid';
let focusedCategory;
let catalogScroll = 0;

function getProducts() {
  const result = new Map();
  for (const {categories} of aisles) {
    for (const {label, items} of categories) {
      for (const [id, name, note] of items) result.set(id, {id, name, note, category: label});
    }
  }
  return result;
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
    if (refreshPromise !== current) return false;
    if (!Array.isArray(incoming) || incoming.length !== initialAisles.length) throw new Error('Catálogo inválido.');
    const changed = JSON.stringify(aisles) !== JSON.stringify(incoming);
    aisles = incoming;
    products = getProducts();
    serverReady = true;
    connectionMessage('');
    if (changed || openKey) rebuildCatalog(openKey);
    else refresh();
    return true;
  }).catch(() => {
    if (refreshPromise !== current) return false;
    serverReady = false;
    connectionMessage('No se pudo cargar el catálogo compartido. Vuelve a abrir o recargar la página para editar.');
    refresh();
    return false;
  }).finally(() => { if (refreshPromise === current) refreshPromise = null; });
  refreshPromise = current;
  return current;
}
function readLegacySelections() {
  try {
    const saved = JSON.parse(localStorage.getItem(storageKey) ?? '{}');
    return new Map(Object.entries(saved).filter(([, status]) => status === pending || status === bought));
  } catch { return new Map(); }
}

function listMessage(message) {
  ui.listMessage.textContent = message;
  ui.listMessage.hidden = !message;
}

async function requestList(method = 'GET', body) {
  const response = await fetch('/api/list', {
    method, cache: 'no-store', credentials: 'omit', signal: AbortSignal.timeout(8000),
    headers: body ? {'Content-Type': 'application/json'} : undefined,
    body: body ? JSON.stringify(body) : undefined,
  });
  if (!response.ok) {
    const error = new Error('No se pudo actualizar la lista compartida.');
    error.status = response.status;
    throw error;
  }
  const snapshot = await response.json();
  if (!Number.isSafeInteger(snapshot.revision) || snapshot.revision < 0 || !Array.isArray(snapshot.items)) {
    throw new Error('Respuesta de lista inválida.');
  }
  return snapshot;
}

function applyList(snapshot) {
  if (revision !== null && snapshot.revision < revision) return;
  listAvailable = true;
  if (revision === snapshot.revision) return;
  if (undoRemoval?.list) dismissCatalogFeedback();
  const next = new Map(snapshot.items.map(item => [item.id, item]));
  const sameRows = next.size === selections.size && [...next].every(([id, item]) => {
    const old = selections.get(id);
    return old && old.name === item.name && old.category === item.category
      && old.note === item.note;
  });
  revision = snapshot.revision;
  selections = next;
  if (!sameRows) rebuildList();
  rebuildBasket();
}

// Keep the newest selections within reach while browsing the catalog.
function rebuildBasket() {
  const active = document.activeElement;
  const focused = ui.basket.contains(active) ? active.dataset.id : null;
  ui.basket.replaceChildren();
  for (const item of [...selections.values()].slice(-5).reverse()) {
    const row = element('li');
    const control = element('label');
    const check = element('input', 'buy-check');
    check.type = 'checkbox';
    check.checked = item.isBought;
    check.dataset.id = item.id;
    check.addEventListener('change', async () => {
      await changeSelection(item.id, check.checked ? bought : pending,
        item.name + (check.checked ? ' en comprados' : ' por comprar'));
      if (check.isConnected) check.checked = selections.get(item.id)?.isBought ?? false;
    });
    control.append(check, element('span', '', item.name), element('small', '', '×' + item.quantity));
    row.append(control);
    ui.basket.append(row);
    if (focused === item.id) check.focus({preventScroll: true});
  }
}

function syncList(force = false) {
  if (savingList || (listRead && !force)) return;
  const current = requestList().then(snapshot => {
    if (listRead !== current) return;
    if (!listAvailable) listMessage('');
    applyList(snapshot);
  }).catch(() => {
    if (listRead !== current) return;
    listAvailable = false;
    listMessage('No se pudo cargar la lista compartida. Vuelve a conectar para editar.');
  }).finally(() => {
    if (listRead === current) { listRead = null; refresh(); }
  });
  listRead = current;
}

async function saveList(next, announcement, {edit, allowUndo = false} = {}) {
  if (savingList || !listAvailable) return false;
  const previous = {revision, items: [...selections.values()]};
  savingList = true;
  listRead = null;
  listMessage('');
  refresh();
  try {
    const saved = edit
      ? await requestList('PATCH', edit)
      : await requestList('PUT', {revision, items: [...next.values()]});
    applyList(saved);
    if (allowUndo && saved.revision === previous.revision + 1 && revision === saved.revision) {
      showCatalogFeedback(announcement, {list: previous.items, revision});
    }
    ui.status.textContent = announcement;
    return true;
  } catch (error) {
    let message = error.status === 409
      ? 'La lista cambió en otro dispositivo. Revisa los productos antes de repetir la acción.'
      : 'No pudimos confirmar el cambio. Revisa la lista antes de repetir la acción.';
    try { applyList(await requestList()); }
    catch { listAvailable = false; message += ' Vuelve a conectar para actualizarla.'; }
    listMessage(message);
    return false;
  } finally {
    savingList = false;
    refresh();
  }
}

function importableEntries() {
  return [...legacySelections].filter(([id]) => products.has(id) || baseProducts.has(id) || selections.has(id));
}

async function importLegacyList() {
  if (!serverReady || !listAvailable || savingList) return;
  const next = new Map(selections);
  const imported = importableEntries();
  for (const [id, status] of imported) {
    if (!next.has(id)) {
      const product = products.get(id) ?? baseProducts.get(id);
      next.set(id, {...product, isBought: status === bought, quantity: 1});
    }
  }
  if (!imported.length) return;
  if (!await saveList(next, 'Lista anterior incorporada.')) return;

  const remaining = readLegacySelections();
  for (const [id, status] of imported) {
    if (remaining.get(id) === status) remaining.delete(id);
  }
  try {
    if (remaining.size) localStorage.setItem(storageKey, JSON.stringify(Object.fromEntries(remaining)));
    else localStorage.removeItem(storageKey);
  } catch { /* The confirmed shared list remains usable without browser storage. */ }
  legacySelections = remaining;
  ui.status.textContent = 'Lista anterior incorporada.';
  refresh();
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
  const before = selections.get(id);
  const entry = before ?? {...products.get(id), quantity: 1};
  const after = status ? {...entry, isBought: status === bought} : null;
  return saveList(null, announcement, {edit: {before, after}, allowUndo: !after});
}

function quantityControl(id, name) {
  const control = element('div', 'quantity');
  const count = element('span', 'amount');
  const button = (increment, label) => {
    const step = element('button', '', increment > 0 ? '+' : '−');
    step.type = 'button';
    step.setAttribute('aria-label', label + ' cantidad de ' + name);
    step.addEventListener('click', () => {
      const before = selections.get(id);
      if (!before) return;
      const quantity = before.quantity + increment;
      if (quantity < 1 || quantity > 99) return;
      const after = {...before, quantity};
      saveList(null, name + ', cantidad ' + quantity, {edit: {before, after}});
    });
    return step;
  };
  control.append(button(-1, 'Disminuir'), count, button(1, 'Aumentar'));
  return control;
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
    toggle.addEventListener('change', async () => {
      const newStatus = toggle.checked ? bought : pending;
      await changeSelection(id, newStatus, `${name} ${toggle.checked ? 'en comprados' : 'por comprar'}.`);
      if (!row.isConnected || row.hidden || row.closest('.category').hidden) {
        const next = ui.list.querySelector('.category:not([hidden]) .product:not([hidden]) .buy-check');
        (next ?? ui.statusButtons.find(button => button.dataset.status === statusFilter) ?? ui.listButton).focus();
      }
    });

    const control = element('label', 'product-control');
    control.append(toggle, label);
    const menu = element('details', 'product-options');
    const dots = element('summary', 'product-dots', '···');
    dots.setAttribute('aria-label', 'Opciones de ' + name);
    dots.addEventListener('click', () => closeProductMenus(menu));
    const options = element('div', 'item-actions');
    const editNote = element('button', 'edit-note', note ? 'Editar nota' : 'Añadir nota');
    editNote.type = 'button';
    editNote.addEventListener('click', () => {
      menu.open = false;
      originalNoteItem = selections.get(id);
      if (!originalNoteItem) return;
      byId('note-title').textContent = name;
      ui.note.value = originalNoteItem.note ?? '';
      ui.noteDialog.showModal();
      ui.note.focus();
    });
    const remove = element('button', 'remove', 'Retirar de mi lista');
    remove.type = 'button';
    remove.setAttribute('aria-label', `Quitar ${name} de mi lista`);
    remove.addEventListener('click', async () => {
      menu.open = false;
      if (!await changeSelection(id, null, `${name} retirado de tu lista.`)) return;
      const category = ui.list.querySelector('.category:not([hidden])');
      const remainingCheckbox = category?.querySelector('.product:not([hidden]) .buy-check');
      const nextControl = remainingCheckbox ?? ui.list.querySelector('.category:not([hidden]) summary');
      (nextControl ?? ui.browseCatalog).focus();
    });
    options.append(editNote, remove);
    menu.append(dots, options);
    row.append(control, quantityControl(id, name), menu);
  }

  return { id, row, toggle, searchText: normalize(`${name} ${categoryLabel} ${note ?? ''}`) };
}

// The illustration sheet has four rows and four columns, in catalog order.
function categoryIcon(index) {
  const icon = element('span', 'illustration');
  icon.setAttribute('aria-hidden', 'true');
  const tile = Math.min(index, 14);
  icon.style.backgroundPosition = (tile % 4) * 100 / 3 + '% ' + Math.floor(tile / 4) * 100 / 3 + '%';
  return icon;
}

function shoppingAisles() {
  const sections = aisles.map(({label, categories}) => ({
    label, categories: categories.map(({key, label}) => ({key, label, items: []})),
  }));
  const groups = new Map(sections.flatMap(({categories}) => categories.map(group => [group.label, group])));
  const other = {label: 'Otros productos', categories: []};
  for (const item of selections.values()) {
    let group = groups.get(item.category);
    if (!group) {
      group = {key: 'other-' + other.categories.length, label: item.category, items: []};
      groups.set(item.category, group);
      other.categories.push(group);
    }
    group.items.push([item.id, item.name, item.note]);
  }
  return other.categories.length ? [...sections, other] : sections;
}

function createView(pane, mode) {
  let iconIndex = 0;
  const source = mode === shoppingList ? shoppingAisles() : aisles;
  const sections = source.map(({ label, categories }, aisleIndex) => {
    const section = element('section', 'aisle');
    section.dataset.aisleIndex = aisleIndex;
    const title = element('h2', 'aisle-title', label);
    const total = element('span', 'aisle-total');
    title.append(total);
    section.append(title);
    const groups = categories.map((category) => {
      const details = element('details', 'category');
      details.dataset.category = category.key;
      details.open = mode === shoppingList;
      const summary = element('summary');
      summary.addEventListener('click', event => {
        if (mode !== catalog) return;
        lastCategory = category.key;
        if (layout !== 'grid' || normalize(ui.search.value)) return;
        event.preventDefault();
        if (focusedCategory) return leaveCategory();
        catalogScroll = window.scrollY;
        focusedCategory = category.key;
        refresh();
        byId('actions').scrollIntoView({block: 'nearest'});
        summary.focus({preventScroll: true});
      });
      const count = element('span', 'category-count');
      const selected = element('span', 'category-selected');
      selected.hidden = true;
      const text = element('span', 'category-copy');
      text.append(element('span', 'category-name', category.label), count);
      summary.append(categoryIcon(iconIndex++), text, selected);
      const list = element('ul', 'products');
      const rows = category.items.map((item) => createRow(item, category.label, mode));
      list.append(...rows.map(({ row }) => row));
      details.append(summary, list);
      if (mode === catalog) {
        const add = element('button', 'category-add', '+ Añadir producto');
        add.type = 'button';
        add.setAttribute('aria-label', 'Añadir producto a ' + category.label);
        add.addEventListener('click', () => {
          lastCategory = category.key;
          ui.add.click();
        });
        details.append(add);
      }
      section.append(details);
      return { details, count, selected, rows, openBeforeSearch: false };
    });
    pane.append(section);
    return { section, total, groups };
  });
  return { sections, wasSearching: false };
}

let panes = {
  [catalog]: createView(ui.catalog, catalog),
  [shoppingList]: createView(ui.list, shoppingList),
};

function rebuildList() {
  const priorGroups = new Map([...ui.list.querySelectorAll('.category')].map(group => [group.dataset.category, group]));
  const active = document.activeElement;
  const activeId = active.closest('.product')?.dataset.product;
  ui.list.replaceChildren();
  panes[shoppingList] = createView(ui.list, shoppingList);
  for (const group of ui.list.querySelectorAll('.category')) {
    const prior = priorGroups.get(group.dataset.category);
    if (prior && !prior.hidden) group.open = prior.open;
  }
  if (activeId && !active.isConnected) {
    const match = [...ui.list.querySelectorAll('.product')].find(row => row.dataset.product === activeId);
    (match?.querySelector('.buy-check') ?? ui.listButton).focus();
  }
}

function rebuildCatalog(openKey) {
  const openKeys = new Set([...ui.catalog.querySelectorAll('.category[open]')].map(group => group.dataset.category));
  if (openKey) {
    openKeys.add(openKey);
    if (layout === 'grid') focusedCategory = openKey;
  }
  ui.catalog.replaceChildren();
  panes[catalog] = createView(ui.catalog, catalog);
  for (const group of ui.catalog.querySelectorAll('.category')) group.open = openKeys.has(group.dataset.category);
  refresh();
}

function closeProductMenus(except) {
  for (const menu of document.querySelectorAll('.product-options[open]')) {
    if (menu !== except) menu.open = false;
  }
  if (except) {
    const bottom = document.querySelector('.dock').getBoundingClientRect().top || window.innerHeight;
    const rect = except.getBoundingClientRect();
    except.classList.toggle('above', bottom - rect.bottom < 115 && rect.top >= 115);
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
  try {
    await api('/products/'+encodeURIComponent(id), 'DELETE');
    const synced = await syncPublicCatalog(groupKey,true);
    if (synced) {
      const group = [...ui.catalog.querySelectorAll('.category')].find(g => g.dataset.category === groupKey && !g.hidden);
      (group?.querySelector('summary') ?? ui.add).focus();
    }
    showCatalogFeedback(`${name} se quitó del catálogo.`, {id,name,groupKey});
  } catch(err) {
    showCatalogFeedback(err.message || 'No se pudo quitar el producto.');
  } finally { editing=false; refresh(); }
}

function filterView(tokens) {
  const pane = panes[view];
  const searching = tokens.length > 0;
  const cards = view === catalog && !searching && layout === 'grid';
  if (cards && focusedCategory && !aisles.some(aisle =>
    aisle.categories.some(group => group.key === focusedCategory && group.items.length))) {
    focusedCategory = null;
  }
  ui.allCategories.hidden = !cards || !focusedCategory;
  ui.layouts.hidden = view !== catalog || searching;
  ui.catalog.classList.toggle('cards', cards && !focusedCategory);
  ui.catalog.classList.toggle('focused', cards && Boolean(focusedCategory));
  let matches = 0;

  for (const [index, { section, total, groups }] of pane.sections.entries()) {
    const aisleMatches = aisleFilter === 'all' || aisleFilter === String(index);
    let sectionCount = 0;
    for (const group of groups) {
      let groupCount = 0;
      let selectedCount = 0;

      for (const { id, row, toggle, searchText } of group.rows) {
        const item = selections.get(id);
        const status = item ? (item.isBought ? bought : pending) : null;
        toggle.disabled = savingList || !listAvailable || (view === catalog && !serverReady);
        const statusMatches = view === catalog || (Boolean(status) && (statusFilter === 'all' || status === statusFilter));
        const visible = aisleMatches && statusMatches && tokens.every((word) => searchText.includes(word));
        row.hidden = !visible;
        if (visible) {
          groupCount += 1;
          if (item) selectedCount += 1;
        }

        if (view === catalog) {
          toggle.setAttribute('aria-pressed', String(Boolean(status)));
        } else {
          if (!savingList) toggle.checked = status === bought;
          row.dataset.bought = String(toggle.checked);
          const quantity = row.querySelector('.quantity');
          quantity.firstElementChild.disabled = toggle.disabled || item.quantity === 1;
          quantity.lastElementChild.disabled = toggle.disabled || item.quantity === 99;
          quantity.querySelector('.amount').textContent = item.quantity;
          row.querySelector('.remove').disabled = toggle.disabled;
          row.querySelector('.edit-note').disabled = toggle.disabled;
        }
      }

      group.details.hidden = groupCount === 0 || (cards && !!focusedCategory && focusedCategory !== group.details.dataset.category);
      group.count.textContent = groupCount + (groupCount === 1 ? ' producto' : ' productos');
      group.selected.hidden = !selectedCount || view !== catalog;
      group.selected.textContent = '✓ ' + selectedCount;
      group.selected.setAttribute('aria-label', selectedCount + ' en la lista');
      if (searching && !pane.wasSearching) group.openBeforeSearch = group.details.open;
      if (!searching && pane.wasSearching) group.details.open = group.openBeforeSearch;
      if (searching && groupCount > 0) group.details.open = true;
      if (cards) group.details.open = group.details.dataset.category === focusedCategory;
      if (!group.details.hidden) sectionCount += groupCount;
    }
    total.textContent = sectionCount + (sectionCount === 1 ? ' producto' : ' productos');
    section.hidden = sectionCount === 0;
    matches += sectionCount;
  }

  const shownSections = pane.sections.filter(({section}) => !section.hidden);
  pane.sections.forEach(({section}) => section.classList.toggle('single-aisle', shownSections.length === 1 && !section.hidden));
  pane.wasSearching = searching;
  return matches;
}

function refresh() {
  let state = savingList ? 'saving' : connection;
  if (state === 'live' && (!listAvailable || !serverReady)) state = 'connecting';
  const labels = {live: 'En vivo', offline: 'Sin conexión', polling: 'Reconectando…',
    connecting: 'Conectando…', saving: 'Guardando…'};
  ui.liveStatus.dataset.state = state;
  ui.connection.textContent = labels[state];
  const isCatalog = view === catalog;
  const query = normalize(ui.search.value);
  const tokens = query ? query.split(/\s+/) : [];
  const matches = filterView(tokens);
  const emptyList = !isCatalog && revision !== null && selections.size === 0;
  const numberBought = [...selections.values()].filter(item => item.isBought).length;

  ui.market.dataset.view = view;
  byId('catalog-total').textContent = products.size;
  byId('ticket-title').textContent = isCatalog ? 'Mi lista' : 'Progreso';
  byId('ticket-count').textContent = selections.size;
  byId('basket-empty').hidden = !isCatalog || selections.size > 0 || revision === null;
  byId('actions').hidden = emptyList;
  ui.market.classList.toggle('is-empty', emptyList);
  ui.mobileAdd.setAttribute('aria-label', isCatalog ? 'Añadir producto' : 'Añadir desde el catálogo');
  ui.mobileAdd.disabled = isCatalog && (!serverReady || editing);
  for (const toggle of ui.basket.querySelectorAll('input')) toggle.disabled = savingList || !listAvailable;
  for (const button of ui.catalog.querySelectorAll('.category-add')) button.disabled = !serverReady || editing;
  ui.add.hidden = !isCatalog;
  ui.add.disabled = !serverReady || editing;
  ui.form.querySelector('[type=submit]').disabled = editing;
  ui.undo.disabled = editing || savingList;
  for (const button of ui.catalog.querySelectorAll('.product-remove')) button.disabled = !serverReady || editing;
  ui.catalog.hidden = !isCatalog;
  ui.list.hidden = isCatalog;
  ui.catalogButton.setAttribute('aria-pressed', String(isCatalog));
  ui.listButton.setAttribute('aria-pressed', String(!isCatalog));
  ui.clearSearch.hidden = ui.search.value.length === 0;
  ui.emptyList.hidden = !emptyList;
  ui.emptySearch.hidden = matches > 0 || emptyList || (!isCatalog && revision === null);
  if (!ui.emptySearch.hidden) {
    let title = 'Sin resultados';
    if (!isCatalog && !query && aisleFilter === 'all') {
      if (statusFilter === pending) title = '¡Todo comprado!';
      if (statusFilter === bought) title = 'Aún no hay productos comprados';
    }
    ui.emptySearch.querySelector('h2').textContent = title;
  }
  ui.resetList.hidden = isCatalog || !selections.size || Boolean(query);
  ui.resetList.disabled = savingList || !listAvailable;
  ui.clearBought.hidden = ui.resetList.hidden || numberBought === 0;
  ui.clearBought.disabled = ui.resetList.disabled;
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
  ui.importList.hidden = isCatalog || !importableEntries().length;
  ui.importList.disabled = !serverReady || !listAvailable || savingList;
}

function switchView(next) {
  if (view === next) {
    if (view === catalog && focusedCategory && !normalize(ui.search.value)) return leaveCategory();
    window.scrollTo(0, 0);
    return;
  }
  closeProductMenus();
  view = next;
  focusedCategory = null;
  byId('headline').innerHTML = view === catalog ? 'Mercado <em>de la casa</em>' : 'Mi <em>lista</em>';
  ui.search.placeholder = view === catalog ? 'Buscar producto, p. ej. limón' : 'Buscar en mi lista';
  aisleFilter = 'all';
  statusFilter = 'all';
  ui.search.value = '';
  refresh();
  if (view === shoppingList) syncList();
  window.scrollTo(0, 0);
}

function clearSearch() {
  ui.search.value = '';
  refresh();
  ui.search.focus();
}

function leaveCategory() {
  const target = [...ui.catalog.querySelectorAll('.category')].find(group => group.dataset.category === focusedCategory);
  focusedCategory = null;
  refresh();
  target?.querySelector('summary').focus({preventScroll: true});
  window.scrollTo(0, catalogScroll);
  target?.scrollIntoView({block: 'nearest'});
}

ui.allCategories.addEventListener('click', leaveCategory);
for (const button of ui.layouts.querySelectorAll('button')) {
  button.addEventListener('click', () => {
    layout = button.dataset.layout;
    focusedCategory = null;
    for (const other of ui.layouts.querySelectorAll('button')) other.setAttribute('aria-pressed', String(other === button));
    for (const group of ui.catalog.querySelectorAll('.category')) group.open = layout === 'rows';
    refresh();
  });
}
ui.mobileAdd.addEventListener('click', () => view === catalog ? ui.add.click() : switchView(catalog));
byId('open-list').addEventListener('click', () => switchView(shoppingList));
byId('add-more').addEventListener('click', () => switchView(catalog));
ui.catalogButton.addEventListener('click', () => switchView(catalog));
ui.listButton.addEventListener('click', () => switchView(shoppingList));
for (const filter of [pending, bought]) {
  byId('show-' + filter).addEventListener('click', () => {
    switchView(shoppingList);
    ui.search.value = '';
    aisleFilter = 'all';
    statusFilter = filter;
    refresh();
  });
}
ui.search.addEventListener('input', () => { closeProductMenus(); refresh(); });
ui.clearSearch.addEventListener('click', clearSearch);
ui.resetSearch.addEventListener('click', () => {
  focusedCategory = null;
  aisleFilter = 'all';
  statusFilter = 'all';
  clearSearch();
});
ui.aisleButtons.forEach(button => button.addEventListener('click', () => {
  closeProductMenus();
  focusedCategory = null;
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
ui.importList.addEventListener('click', importLegacyList);
byId('cancel-note').addEventListener('click', () => ui.noteDialog.close());
byId('note-form').addEventListener('submit', async event => {
  event.preventDefault();
  const before = originalNoteItem;
  const note = ui.note.value.trim() || null;
  if (note === (before.note ?? null)) return ui.noteDialog.close();
  ui.noteDialog.close();
  await saveList(null, 'Nota actualizada.', {edit: {before, after: {...before, note}}});
});
function confirmRemoval(boughtOnly) {
  resetBoughtOnly = boughtOnly;
  resetRevision = revision;
  byId('reset-title').textContent = boughtOnly ? '¿Retirar los comprados?' : '¿Vaciar la lista?';
  byId('reset-description').textContent = boughtOnly
    ? 'Se retirarán los productos comprados para todos. Los pendientes seguirán en la lista.'
    : 'Se retirarán todos los productos de la lista compartida en la web y en el iPhone.';
  byId('confirm-reset').textContent = boughtOnly ? 'Retirar comprados' : 'Vaciar lista';
  ui.resetDialog.returnValue = '';
  ui.resetDialog.showModal();
}
ui.resetList.addEventListener('click', () => confirmRemoval(false));
ui.clearBought.addEventListener('click', () => confirmRemoval(true));
ui.resetDialog.addEventListener('close', async () => {
  if (ui.resetDialog.returnValue !== 'reset') return;
  if (revision !== resetRevision) {
    listMessage('La lista cambió mientras estaba abierta la confirmación. Revísala antes de vaciarla.');
    return;
  }
  const next = resetBoughtOnly ? new Map([...selections].filter(([,item]) => !item.isBought)) : new Map();
  const message = resetBoughtOnly ? 'Comprados retirados.' : 'La lista compartida está vacía.';
  if (await saveList(next, message, {allowUndo: true})) {
    statusFilter = 'all';
    refresh();
    if (!selections.size) ui.browseCatalog.focus();
  }
});
window.addEventListener('storage', event => {
  if (event.key === storageKey || event.key === null) {
    legacySelections = readLegacySelections();
    refresh();
  }
});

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
    catalogScroll = window.scrollY;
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
  if (undoRemoval.list) {
    if (revision !== undoRemoval.revision) return dismissCatalogFeedback();
    const previous = new Map(undoRemoval.list.map(item => [item.id, item]));
    await saveList(previous, 'Lista recuperada.');
    return;
  }
  const {id, name, groupKey} = undoRemoval;
  editing = true;
  refresh();
  try {
    await api('/products/'+encodeURIComponent(id)+'/restore','POST');
    await syncPublicCatalog(groupKey,true);
    const group = [...ui.catalog.querySelectorAll('.category')].find(g => g.dataset.category === groupKey && !g.hidden);
    (group?.querySelector('summary') ?? ui.add).focus();
    showCatalogFeedback(`${name} volvió al catálogo.`);
  } catch(err) {
    showCatalogFeedback(err.message || 'No se pudo restaurar el producto.', {id,name,groupKey});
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

const purchases = setupPurchases({
  list: () => listAvailable && !savingList ? [...selections.values()] : null,
  browse: () => switchView(catalog),
});
refresh();
connectMarket({
  status(state) {
    connection = state;
    if (state === 'offline') {
      listAvailable = false;
      serverReady = false;
    }
    refresh();
  },
  updateList(snapshot) {
    if (!Number.isSafeInteger(snapshot?.revision) || !Array.isArray(snapshot.items)) return;
    if (revision !== null && snapshot.revision <= revision) return;
    listRead = null;
    listMessage('');
    applyList(snapshot);
    refresh();
  },
  updateCatalog() { syncPublicCatalog(null, true); },
  updatePurchases: purchases.refresh,
  refresh(subscribed) {
    purchases.refresh();
    syncList(subscribed);
    if (!editing) syncPublicCatalog(null, subscribed);
  },
});
