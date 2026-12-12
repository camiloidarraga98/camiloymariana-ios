import {$,make,button,date,money,normalized,api} from './mercado.js?v=12';
import {noticePanel} from './avisos.js?v=13';

const path='/api/configuracion';
const pages={menu:'Configuración',avisos:'Nuevo aviso',tiendas:'Tiendas',compras:'Historial de compras'};
const defaults=['PriceSmart','Carulla','Éxito','Costco'];

export function settings({snapshot,render,confirmAction}) {
  const dialog=$('settings');
  const notices=noticePanel();
  let data,offline=false,pending=false,current='menu',trash=false,renaming;
  let deleted=new Set();
  const removed=p=>deleted.has(p.id.toLowerCase());
  const info=(message='',bad=false)=>{
    $('settings-info').hidden=!message;
    $('settings-info').textContent=message;
    $('settings-info').dataset.warning=String(bad);
  };
  function stores() {
    const select=$('store'), value=select.value;
    const options=data?.stores??defaults;
    select.replaceChildren(new Option('Elige una tienda','',true),...options.map(name=>new Option(name)),new Option('Otra tienda'));
    select.value=options.includes(value) || value==='Otra tienda'?value:'';
    const rows=options.map((name,i)=>{
      const row=make('div',undefined,'setting-row');
      const edit=button('Editar',()=>{
        renaming={i,revision:data.revision};
        $('store-name').value=name;
        $('shop-label').textContent='Editar tienda';
        $('store-save').textContent='Guardar';
        $('stop-rename').hidden=false;
        $('store-name').focus();
        info();
      });
      const revision=data?.revision;
      const remove=button('Quitar',()=>confirmAction('¿Quitar '+name+'?',
        'Dejará de aparecer en Nueva compra para todos. Las compras guardadas no cambiarán.',
        'Quitar',()=>save({kind:'stores',stores:options.filter((_,j)=>j!==i),revision},'Tienda eliminada.')),'danger');
      edit.setAttribute('aria-label','Editar '+name);
      remove.setAttribute('aria-label','Quitar '+name);
      row.append(make('span',name),edit,remove);
      return row;
    });
    $('stores').replaceChildren(...(rows.length?rows:[make('p','Puedes seguir usando «Otra tienda».')]));
  }
  function orders() {
    if (current!=='compras') return;
    const list=snapshot()?.ledger.history;
    $('show-active').setAttribute('aria-pressed',String(!trash));
    $('show-trash').setAttribute('aria-pressed',String(trash));
    if (!list || !data) { $('saved-orders').textContent='Consultando compras…'; return; }
    const rows=list.filter(p=>removed(p)===trash).map(p=>{
      const row=make('div',undefined,'setting-row');
      const label=make('span',p.store);
      label.append(make('small',date(p.finishedAt)),make('small',p.lines.length+(p.lines.length===1?' producto':' productos')+
        (p.receipt?' · '+money(p.receipt):'')));
      const action=trash?'Recuperar':'Borrar';
      const cmd={kind:trash?'restore':'trash',revision:data.revision,confirmed:true,id:p.id};
      const change=button(action,()=>{
        if (cmd.kind==='restore') return save(cmd,'Compra recuperada.');
        confirmAction('¿Borrar la compra en '+p.store+'?',date(p.finishedAt)+'. Se moverá a la papelera compartida. No cambiará lo que tienes en casa.',
          'Borrar',()=>save(cmd,'Compra en la papelera. Puedes recuperarla allí.'));
      },trash?'':'danger');
      change.setAttribute('aria-label',action+' compra en '+p.store+' del '+date(p.finishedAt));
      row.append(label,change);
      return row;
    });
    $('saved-orders').replaceChildren(...(rows.length?rows:[make('p',trash?'La papelera está vacía.':'No hay compras guardadas.')]));
  }
  function stopEditing() {
    renaming=undefined;
    $('store-form').reset();
    $('stop-rename').hidden=true;
    $('shop-label').textContent='Nueva tienda';
    $('store-save').textContent='Añadir';
  }
  function availability() {
    const blocked=!data || pending || offline;
    for (const id of ['stores','store-form','saved-orders']) $(id).inert=blocked;
    if (['tiendas','compras'].includes(current) && offline) info('Sin conexión. Volveremos a consultar los cambios.',true);
  }
  function accept(next) {
    if (offline && current!=='avisos') info();
    offline=false;
    if (!data || next.revision>data.revision) {
      data=next;
      deleted=new Set(data.trash);
      if (renaming && renaming.revision!==data.revision) {
        stopEditing();
        info('Las opciones cambiaron en otro dispositivo. Vuelve a elegir la tienda.',true);
      }
      stores();
      render();
    }
    availability();
  }
  async function refresh() {
    try { accept(await api(path)); }
    catch { offline=true; availability(); }
  }
  async function save(cmd,message) {
    if (pending || !data || offline) return;
    pending=true;
    availability();
    info('Guardando…');
    try {
      const next=await api(path,{method:'POST',body:cmd});
      if (cmd.kind==='stores') stopEditing();
      accept(next);
      if (current===(cmd.kind==='stores'?'tiendas':'compras')) info(message);
    } catch (e) {
      await refresh();
      if (current===(cmd.kind==='stores'?'tiendas':'compras')) info(e.status?e.message:'No se pudo confirmar el cambio. Revisa el estado antes de repetirlo.',true);
    } finally { pending=false; availability(); }
  }
  $('store-form').onsubmit=event=>{
    event.preventDefault();
    const name=$('store-name').value.trim().replace(/\s+/gu,' ');
    if (!data || !name) return info('Escribe el nombre de la tienda.',true);
    const stores=[...data.stores];
    if (stores.some((s,i)=>i!==renaming?.i && normalized(s)===normalized(name)))
      return info('Esa tienda ya está en el listado.',true);
    if (renaming) stores[renaming.i]=name;
    else stores.push(name);
    void save({kind:'stores',stores,revision:renaming?.revision??data.revision},renaming?'Nombre actualizado.':'Tienda añadida.');
  };
  $('stop-rename').onclick=stopEditing;
  $('show-active').onclick=()=>{trash=false; info(); orders();};
  $('show-trash').onclick=()=>{trash=true; info(); orders();};
  function page(key) {
    if (!Object.hasOwn(pages,key)) return;
    current=key;
    info();
    stopEditing();
    trash=false;
    for (const section of Object.keys(pages)) $('settings-'+section).hidden=section!==key;
    $('settings-title').textContent=pages[key];
    $('settings-back').hidden=key==='menu';
    if (!dialog.open) dialog.showModal();
    dialog.scrollTop=0;
    $('settings-title').focus();
    if (key==='avisos') notices.open();
    else {
      notices.close();
      availability();
      orders();
      void refresh();
    }
  }
  function openLink() {
    const key=location.hash.slice(1);
    if (key==='configuracion') page('menu');
    else if (key==='avisos' || key==='tiendas') page(key);
  }
  $('open-settings').onclick=()=>page('menu');
  $('settings-back').onclick=()=>page('menu');
  for (const el of dialog.querySelectorAll('[data-page]')) el.onclick=()=>page(el.dataset.page);
  dialog.onclose=()=>{
    notices.close();
    current='menu';
    if (['#avisos','#configuracion','#tiendas'].includes(location.hash))
      history.replaceState(null,'',location.pathname+location.search);
  };
  window.addEventListener('hashchange',openLink);
  stores();
  openLink();
  return {refresh,orders,removed};
}
