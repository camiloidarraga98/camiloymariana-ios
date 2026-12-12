import {$, make, button, uuid, normalized, api, selectionList, reference} from './mercado.js?v=12';
import {connectCatalog} from './en-vivo.js?v=12';
import {settings} from './configuracion.js?v=13';
import {renderHistory, canUndo, nameOf} from './compras.js?v=13';

const shared='/v1/household';
const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
let selectedKey, aisle='', rows=false, catalogRead=0, catalogIssue=false;
let dismissed, catalogNotice, editing=false, checkedOnly=false;
let snapshot,categories=[],products=[],atHome=false,historyOpen=false,preselect,reviewed;
let saving=false,watcher,connected=false;
const stocked=id=>Object.hasOwn(snapshot.inventory.stock,id);
const marked=draft=>draft?.lines.filter(item=>item.checked)??[];

function status(message,ready=false) {
  $('status').textContent=message;
  $('status').dataset.ready=String(ready);
}
function error(message='') {
  $('error').textContent=message;
  $('error').hidden=!message;
}
function accept(next) {
  if (!next || (snapshot && next.revision<=snapshot.revision)) return;
  if (snapshot && next.inventory.reports.at(-1)?.id!==snapshot.inventory.reports.at(-1)?.id) {
    catalogNotice=undefined;
  }
  if (snapshot?.ledger.draft?.id!==next.ledger.draft?.id) {
    $('cart-search').value='';
    checkedOnly=false;
  }
  snapshot=next;
  if ($('review').open && reviewed!==snapshot.revision) {
    $('changed').hidden=false;
    $('finish').disabled=true;
  }
  if ($('start').open && next.ledger.draft) $('start').close();
  render();
}
// Keep catalog edits independent of the cart revision and its long poll.
async function refreshCatalog() {
  const read=++catalogRead;
  try {
    const source=await api('/api/catalog');
    if (read!==catalogRead) return;
    const groups=source.aisles.flatMap((a,index)=>a.categories.map(group=>({
      key:group.key,label:group.label,index,aisle:a.label,
      items:group.items.map(([id,name,note])=>({id:String(id),name,category:group.label,
        ...(note?{note}:{}),quantity:1,checked:false}))
    })));
    if (catalogIssue) error();
    catalogIssue=false;
    if (JSON.stringify(groups)===JSON.stringify(categories)) {
      if (editing) renderMarket();
      return;
    }
    categories=groups;
    products=groups.flatMap(group=>group.items);
    render();
  } catch {
    if (read!==catalogRead) return;
    catalogIssue=true;
    error('No se pudo actualizar el catálogo. Se volverá a intentar.');
    setTimeout(()=>{ if (catalogIssue && read===catalogRead && !document.hidden) void refreshCatalog(); },3000);
  }
}
async function watch() {
  watcher?.abort();
  const controller=new AbortController();
  watcher=controller;
  const {signal}=controller;
  let first=true;
  while (!signal.aborted) {
    try {
      const next=await api(shared,{tag:snapshot?.revision,watch:!first,signal});
      if (signal.aborted) return;
      first=false;
      accept(next);
      if (!connected && !catalogIssue) error();
      connected=true;
      status('En vivo',true);
      if (!next) await pause(180);
    } catch {
      if (signal.aborted) return;
      first=true;
      connected=false;
      status('Reconectando…');
      error('Sin conexión. Se reintentará automáticamente.');
      await pause(2000);
    }
  }
}
async function save(command) {
  if (saving || !snapshot) return;
  if (!connected) return error('Sin conexión. Espera a que se reconecte para guardar.');
  saving=true;
  error();
  $('home').inert=true;
  try {
    const next=await api(shared,{method:'POST',body:{revision:snapshot.revision,...command}});
    accept(next);
    return true;
  } catch (failure) {
    error(failure.status===409 ? 'El carrito cambió. Revisa la selección actual antes de repetir el cambio.'
      : 'No se pudo confirmar el cambio. Revisa el estado compartido.');
    void watch();
  } finally {
    saving=false;
    $('home').inert=false;
  }
}

function confirmAction(question,explanation,label,action) {
  $('question').textContent=question;
  $('explanation').textContent=explanation;
  $('confirm-yes').textContent=label;
  $('confirm').returnValue='cancel';
  $('confirm').onclose=()=>{ if ($('confirm').returnValue==='yes') action(); };
  $('confirm').showModal();
}
window.addEventListener('pagehide',()=>{ watcher?.abort(); $('home').hidden=true; });
window.addEventListener('pageshow',event=>{ if(event.persisted) location.reload(); });
document.addEventListener('visibilitychange',()=>{
  if (document.hidden) watcher?.abort();
  else void watch();
});
window.addEventListener('online',()=>{ if (!document.hidden) void watch(); });
window.addEventListener('offline',()=>{
  watcher?.abort();
  connected=false;
  status('Sin conexión');
  error('Vuelve a conectarte para hacer cambios.');
});

function newCart(id) {
  preselect=id;
  $('start-form').reset();
  $('custom').hidden=true;
  $('custom').required=false;
  $('start').showModal();
}
$('store').onchange=()=>{
  const custom=$('store').value==='Otra tienda';
  $('custom').hidden=!custom;
  $('custom').required=custom;
};
$('start-form').onsubmit=event=>{
  event.preventDefault();
  const store=$('custom').hidden?$('store').value:$('custom').value.trim();
  if (!store || !snapshot || snapshot.ledger.draft) return;
  const lines=products.filter(p=>!stocked(p.id)).map(p=>({...p,checked:p.id===preselect}));
  const draft={id:uuid(),store,startedAt:Date.now()/1000,lines};
  $('start').close();
  save({kind:'cart',draft,references:snapshot.ledger.references}).then(saved=>{
    if (saved && !preselect) showTab(true);
  });
};
function edit(item,field,after) {
  const draft=snapshot.ledger.draft;
  if (!draft) return newCart(item.id);
  const current=draft.lines.find(row=>row.id===item.id);
  if (!current) {
    const lines=[...draft.lines,{...item,[field]:after}];
    return save({kind:'cart',draft:{...draft,lines},references:snapshot.ledger.references});
  }
  return save({kind:'line',draftID:draft.id,productID:item.id,field,before:current[field],after});
}
function review() {
  reviewed=snapshot.revision;
  $('finish-form').reset();
  $('shop').textContent=snapshot.ledger.draft.store;
  $('selection').replaceChildren(...selectionList(marked(snapshot.ledger.draft)));
  $('changed').hidden=true;
  $('finish').disabled=false;
  $('review').showModal();
}
$('finish-form').onsubmit=event=>{
  event.preventDefault();
  if (!snapshot || reviewed!==snapshot.revision) return;
  const draft=snapshot.ledger.draft;
  const purchase={id:draft.id,store:draft.store,lines:marked(draft)};
  if ($('total').value) purchase.receipt={amount:Number($('total').value.replace(',','.')),currency:$('currency').value};
  $('review').close();
  void save({kind:'finish',serverTime:true,purchase});
};
for (const cancel of document.querySelectorAll('[data-cancel]')) cancel.onclick=()=>cancel.closest('dialog').close();

function productRow(product,draftLine,inCart=false) {
  const item=draftLine??product;
  const row=make('div',undefined,'row'+(item.checked?' selected':''));
  row.dataset.product=product.id;
  const label=make('span',product.name);
  if (item.note) label.append(make('small',item.note));
  for (const ref of item.scanned??[]) label.append(make('small',reference(ref)));
  if (atHome && !inCart) {
    row.append(label,button('Se acabó',()=>save({kind:'empty',eventID:uuid(),productID:item.id,
      purchaseID:snapshot.inventory.stock[item.id]}),'empty'));
    row.classList.add('line');
  } else {
    const select=button('',()=>edit(product,'checked',!item.checked),'item');
    select.setAttribute('aria-pressed',String(item.checked));
    const check=make('span',item.checked?'✓':'','check');
    check.setAttribute('aria-hidden','true');
    select.append(check,label);
    row.append(select);
    if (inCart) {
      const step=make('div',undefined,'step');
      const less=button('−',()=>edit(product,'quantity',item.quantity-1));
      const more=button('+',()=>edit(product,'quantity',item.quantity+1));
      less.disabled=item.quantity<=Math.max(1,item.scanned?.length??0);
      more.disabled=item.quantity>=99;
      less.setAttribute('aria-label','Reducir cantidad de '+product.name);
      more.setAttribute('aria-label','Aumentar cantidad de '+product.name);
      step.append(less,make('span',item.quantity),more);
      row.append(step);
    }
  }
  if (!inCart) {
    const menu=button('···',()=>productOptions(product,draftLine),'more');
    menu.setAttribute('aria-label','Opciones de '+item.name);
    menu.setAttribute('aria-haspopup','dialog');
    row.append(menu);
  }
  return row;
}

function renderCart() {
  const {draft,references}=snapshot.ledger;
  const cart=$('cart');
  const picked=marked(draft);
  $('market-cart').textContent=draft ? draft.store+' · '+picked.length+(picked.length===1?' marcado':' marcados') : 'Nueva compra';
  $('market-cart').onclick=draft ? ()=>showTab(true) : ()=>newCart();
  cart.replaceChildren(make('span','Carrito compartido','eyebrow'));
  if (!draft) {
    cart.append(make('h2','¿Dónde compras hoy?'),make('p','Elige la tienda para empezar a marcar lo que llevas.'),
      button('Nueva compra',()=>newCart(),'primary'));
    return;
  }
  const progress=make('progress');
  progress.setAttribute('aria-label','Progreso de compra');
  progress.max=Math.max(1,draft.lines.length);
  progress.value=picked.length;
  const selected=make('ul');
  selected.append(...selectionList(picked));
  const finish=button(historyOpen?'Finalizar compra':'Ver carrito',historyOpen?review:()=>showTab(true),'primary');
  finish.disabled=historyOpen && !picked.length;
  const revision=snapshot.revision;
  const discard=button('Descartar carrito',()=>confirmAction('¿Descartar el carrito?',
    'Se quitará la selección en todos los dispositivos. Los productos seguirán pendientes.',
    'Descartar',()=>save({kind:'cart',revision,discardID:draft.id,references})));
  cart.append(make('h2',draft.store),make('small',picked.length+' de '+draft.lines.length+' productos'),
    progress,selected,finish);
  if (historyOpen) cart.append(discard);
}

function art(group) {
  const image=make('span',undefined,'art');
  image.dataset.key=group.key;
  image.setAttribute('aria-hidden','true');
  return image;
}
const countText=count=>count+(count===1?' producto':' productos');
function renderMarket() {
  if (!snapshot || !categories.length) return;
  const count=products.filter(p=>stocked(p.id)).length;
  $('stock-total').textContent=count;
  $('pending-total').textContent=products.length-count;
  $('pending').setAttribute('aria-pressed',String(!atHome));
  $('stock').setAttribute('aria-pressed',String(atHome));
  const query=normalized($('search').value);
  const draft=new Map(snapshot.ledger.draft?.lines.map(item=>[item.id,item])??[]);
  const groups=categories.filter(group=>!aisle || String(group.index)===aisle).map(group=>({
    ...group,items:group.items.filter(p=>stocked(p.id)===atHome &&
      normalized([p.name,p.note,group.label].join(' ')).includes(query))
  })).filter(group=>group.items.length);
  if (!query && !groups.some(g=>g.key===selectedKey)) selectedKey=undefined;
  const focus=!query && selectedKey;
  $('all-categories').hidden=!focus;
  $('aisles').hidden=!!focus;
  for (const el of $('aisles').children) el.setAttribute('aria-pressed',String(el.dataset.aisle===aisle));
  $('layout').hidden=!!query;
  $('layout').setAttribute('aria-label',rows?'Ver tarjetas':'Ver filas');
  $('layout').querySelector('use').setAttribute('href',rows?'#i-grid':'#i-rows');
  const blocks=[];
  let shelf;
  for (const group of groups) {
    if (focus && group.key!==focus) continue;
    const tone=group.index===1?' terra':'';
    if (!query && !focus && !rows) {
      if (!shelf || shelf.dataset.aisle!==group.aisle) {
        shelf=make('section',undefined,'shelf'+tone);
        shelf.dataset.aisle=group.aisle;
        const title=make('h2',group.aisle);
        const size=groups.filter(g=>g.index===group.index).reduce((sum,g)=>sum+g.items.length,0);
        title.append(make('small',countText(size)));
        shelf.append(title);
        blocks.push(shelf);
      }
      const tile=button('',()=>{
        selectedKey=group.key;
        renderMarket();
        $('all-categories').focus({preventScroll:true});
        $('filters').scrollIntoView({block:'start'});
      },'tile');
      tile.dataset.category=group.key;
      tile.append(art(group),make('span',group.label),make('small',countText(group.items.length)));
      const picked=group.items.filter(p=>draft.get(p.id)?.checked).length;
      if (picked) tile.append(make('b',picked+' en carrito'));
      shelf.append(tile);
    } else {
      const section=make('section',undefined,'block'+tone);
      const header=make('div',undefined,'section-title');
      header.append(art(group),make('h3',group.label),make('b',group.items.length));
      section.append(header,...group.items.map(p=>productRow(p,draft.get(p.id))),
        button('+ Añadir producto',()=>addProduct(group.key),'add-group'));
      blocks.push(section);
    }
  }
  if (!blocks.length) {
    const empty=make('div',undefined,'no-results');
    empty.append(make('h2',query?'Sin coincidencias':atHome?'Nada en casa en esta sección':'Sin pendientes en esta sección'));
    if (query || aisle) empty.append(button('Quitar filtros',()=>{
      $('search').value='';
      aisle='';
      selectedKey=undefined;
      renderMarket();
    }));
    blocks.push(empty);
  }
  $('products').replaceChildren(...blocks);
}

function renderDraft() {
  const draft=snapshot.ledger.draft;
  $('draft').hidden=!draft;
  if (!draft) return $('lines').replaceChildren();
  const query=normalized($('cart-search').value);
  const items=draft.lines.filter(p=>(!checkedOnly || p.checked) &&
    normalized([p.name,p.note,p.category].join(' ')).includes(query));
  $('checked').setAttribute('aria-pressed',String(checkedOnly));
  $('lines').replaceChildren(...items.map(p=>productRow(p,p,true)));
  if (!items.length) $('lines').append(make('p',checkedOnly && !query?'No hay productos marcados.':'Sin coincidencias.'));
}
const undo=report=>save({kind:'undo',eventID:report.id});
function renderNotice() {
  const last=snapshot.inventory.reports.at(-1);
  const depletion=last && last.id!==dismissed && canUndo(snapshot,last);
  const notice=catalogNotice || (depletion && {
    label:'Se acabó · '+nameOf(snapshot,last),action:()=>undo(last)
  });
  $('notice').hidden=historyOpen || !notice;
  if (!notice) return;
  $('notice').querySelector('span').textContent=notice.label;
  $('undo').onclick=notice.action;
  $('dismiss').onclick=()=>{
    if (catalogNotice) catalogNotice=undefined;
    else dismissed=last.id;
    renderNotice();
  };
}
function render() {
  $('market-tab').setAttribute('aria-pressed',String(!historyOpen));
  $('history-tab').setAttribute('aria-pressed',String(historyOpen));
  preferences.orders();
  if (!snapshot || !categories.length) return;
  $('home').hidden=false;
  $('market').hidden=$('hero').hidden=historyOpen;
  $('history').hidden=!historyOpen;
  renderCart();
  if (historyOpen) {
    renderDraft();
    renderHistory(snapshot,undo,preferences.removed);
  } else renderMarket();
  renderNotice();
}
function showTab(purchases) {
  if (!purchases && !historyOpen) {
    selectedKey=undefined;
    $('search').value='';
  }
  historyOpen=purchases;
  render();
  window.scrollTo(0,0);
}

function addProduct(key) {
  $('product-form').reset();
  $('product-error').hidden=true;
  const groups=categories.map(g=>new Option(g.label,g.key));
  $('product-category').replaceChildren(...groups);
  $('product-category').value=key??selectedKey??categories.find(g=>String(g.index)===aisle)?.key??categories[0].key;
  $('product-dialog').showModal();
}
async function changeCatalog(path,method,body) {
  if (editing) return;
  editing=true;
  error();
  $('home').inert=true;
  $('product-form').querySelector('.primary').disabled=true;
  try {
    const result=await api('/api/catalog/products'+path,{method,body});
    if (body) {
      $('product-dialog').close();
      selectedKey=body.category;
      aisle='';
      $('search').value='';
      atHome=stocked(result.product.id);
    }
    await refreshCatalog();
    return result;
  } catch (failure) {
    // A dropped response may follow a committed edit. Never replay the write.
    await refreshCatalog();
    const target=body && $('product-dialog').open ? $('product-error') : $('error');
    target.textContent=failure.status?failure.message:'Revisa el catálogo antes de volver a intentarlo.';
    target.hidden=false;
  } finally {
    editing=false;
    $('home').inert=false;
    $('product-form').querySelector('.primary').disabled=false;
  }
}
async function setHidden(product,hidden) {
  const path='/'+encodeURIComponent(product.id)+(hidden?'':'/restore');
  if (!await changeCatalog(path,hidden?'DELETE':'POST')) return;
  catalogNotice=hidden ? {label:'Se quitó '+product.name,action:()=>setHidden(product,false)} : undefined;
  renderNotice();
}
function productOptions(product,draftLine) {
  $('options-title').textContent=product.name;
  $('hide-product').onclick=()=>{
    $('options').close();
    confirmAction('¿Quitar '+product.name+' del catálogo?',
      'Se ocultará para todos. Se conservarán las compras registradas.',
      'Quitar del catálogo',()=>setHidden(product,true));
  };
  $('edit-note').hidden=!draftLine;
  $('edit-note').onclick=()=>{
    $('options').close();
    const {revision,ledger:{draft,references}}=snapshot;
    if (!draft?.lines.includes(draftLine)) return error('El carrito cambió. Vuelve a elegir el producto.');
    $('note').value=draftLine.note??'';
    $('note-form').onsubmit=event=>{
      event.preventDefault();
      const lines=draft.lines.map(row=>row===draftLine?{...row,note:$('note').value.trim() || null}:row);
      $('note-dialog').close();
      void save({kind:'cart',revision,draft:{...draft,lines},references});
    };
    $('note-dialog').showModal();
  };
  $('options').showModal();
}

$('new-product').onclick=()=>addProduct();
$('product-form').onsubmit=async event=>{
  event.preventDefault();
  const name=$('product-name').value.trim();
  const category=$('product-category').value;
  if (!name) return $('product-name').focus();
  const result=await changeCatalog('','POST',{name,category});
  if (!result) return;
  catalogNotice={label:'Se añadió '+result.product.name,action:async()=>{
    if (await changeCatalog('/'+encodeURIComponent(result.product.id),'DELETE')) {
      catalogNotice=undefined;
      renderNotice();
    }
  }};
  renderMarket();
  renderNotice();
};
$('stock').onclick=()=>{ atHome=true; selectedKey=undefined; renderMarket(); };
$('pending').onclick=()=>{ atHome=false; selectedKey=undefined; renderMarket(); };
$('search').oninput=renderMarket;
for (const el of $('aisles').children) el.onclick=()=>{
  aisle=el.dataset.aisle;
  selectedKey=undefined;
  renderMarket();
};
$('layout').onclick=()=>{ rows=!rows; selectedKey=undefined; renderMarket(); };
$('all-categories').onclick=()=>{
  const key=selectedKey;
  selectedKey=undefined;
  renderMarket();
  document.querySelector('[data-category="'+CSS.escape(key)+'"]')?.focus();
};
$('cart-search').oninput=renderDraft;
$('checked').onclick=()=>{ checkedOnly=!checkedOnly; renderDraft(); };
$('market-tab').onclick=()=>showTab(false);
$('history-tab').onclick=()=>showTab(true);
const narrow=matchMedia('(max-width: 360px)');
function adjustSearch() {
  $('search').placeholder=narrow.matches?'Buscar producto':'Buscar producto, p. ej. limón';
  $('cart-search').placeholder=narrow.matches?'Buscar producto':'Buscar en el carrito';
}
narrow.addEventListener('change',adjustSearch);
adjustSearch();
const preferences=settings({snapshot:()=>snapshot,render,confirmAction});
connectCatalog(()=>{ void refreshCatalog(); void preferences.refresh(); });
void watch();
