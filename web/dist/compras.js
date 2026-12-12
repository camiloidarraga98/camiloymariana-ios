// This dialog reads the same public cart as the iPhone. Keep private browser
// storage and the shared shopping list independent from checkout.
const dateText = new Intl.DateTimeFormat('es-CO', {dateStyle:'medium', timeStyle:'short'});
const time = () => Date.now()/1000;
function money(receipt) {
  return new Intl.NumberFormat('es-CO', {style:'currency',currency:receipt.currency,
    currencyDisplay:'code',minimumFractionDigits:Number.isInteger(receipt.amount)?0:2,maximumFractionDigits:2}).format(receipt.amount);
}
function element(tag, text, classes) {
  const el = document.createElement(tag);
  if (text != null) el.textContent = text;
  if (classes) el.className = classes;
  return el;
}
function button(title, action, classes = 'secondary-button') {
  const btn = element('button',title,classes);
  btn.type = 'button';
  btn.addEventListener('click',action);
  return btn;
}
function field(title, control) {
  const label = element('label',title);
  label.append(control);
  return label;
}
function description(item) {
  const name = element('span',item.name,'purchase-name');
  if (item.note) name.append(element('small',item.note));
  for (const ref of item.scanned ?? []) {
    name.append(element('small',[ref.brand,ref.presentation].filter(Boolean).join(' · ') || ref.barcode));
  }
  return name;
}
function checkbox(item, checked, onClick) {
  const label = element('label',null,'purchase-choice');
  const check = element('input');
  check.type = 'checkbox';
  check.checked = checked;
  check.addEventListener('change',() => onClick(check.checked));
  label.append(check,description(item));
  return label;
}
function historyView(records, expanded) {
  const section = element('section',null,'receipts');
  const heading = element('h3','Historial');
  heading.append(element('span',records.length,'count'));
  section.append(heading);
  if (!records.length) section.append(element('p','Al finalizar tu primera compra aparecerá aquí el recibo.'));
  for (const item of records) {
    const row = element('details');
    row.dataset.id = item.id;
    row.open = expanded.has(item.id);
    const summary = element('summary');
    const place = element('strong',item.store);
    place.append(element('small',dateText.format(item.finishedAt*1000)));
    const total = item.lines.reduce((n,line)=>n+line.quantity,0);
    summary.append(place,element('span',item.receipt ? money(item.receipt) : total + (total===1?' unidad':' unidades')));
    const products = element('ul');
    for (const line of item.lines) {
      const li = element('li');
      li.append(description(line),element('span','× '+line.quantity));
      products.append(li);
    }
    row.append(summary,products);
    section.append(row);
  }
  return section;
}
async function request(change) {
  const options = change ? {
    method:'PUT', headers:{'Content-Type':'application/json'}, body:JSON.stringify(change)
  } : {};
  const result = await fetch('/api/purchases',{...options,cache:'no-store',signal:AbortSignal.timeout(18000)});
  if (!result.ok) {
    const error = new Error('No pudimos conectar con las compras.');
    error.status = result.status;
    throw error;
  }
  const snapshot = await result.json();
  if (!Number.isSafeInteger(snapshot.revision) || !Array.isArray(snapshot.ledger?.history)
      || !Array.isArray(snapshot.ledger.references)) throw new Error('Respuesta de compras inválida.');
  return snapshot;
}

export function setupPurchases({list,browse}) {
  const dialog = document.getElementById('compras');
  const content = document.getElementById('purchase-content');
  const message = document.getElementById('purchase-message');
  let state;
  let saving = false;
  let reading = false;
  let requested = false;
  let editing = false;

  function notice(text, retry = false) {
    message.hidden = !text;
    message.textContent = text;
    if (retry) message.append(button('Actualizar',refresh,'text-button'));
  }
  async function refresh() {
    if (!dialog.open) return;
    if (saving || reading) { requested = true; return; }
    reading = true;
    try {
      const next = await request();
      if (saving) { requested = true; return; }
      if (!state || next.revision > state.revision) {
        state = next;
        if (editing) {
          content.querySelector('[type="submit"]').disabled = true;
          notice('El carrito cambió en otro dispositivo. Revisa la nueva versión.');
          message.append(button('Ver carrito',home,'text-button'));
        } else home();
      } else if (message.querySelector('button') && !editing) notice('');
    } catch { notice('No se pudieron actualizar las compras.',true); }
    finally {
      reading = false;
      if (requested && !saving) { requested=false; refresh(); }
    }
  }

  async function save(draft, history = [], editedID = null) {
    if (!state || saving) return;
    saving = true;
    const {revision,ledger} = state;
    content.inert = true;
    notice('Guardando…');
    try {
      const next = await request({revision,delta:{draft,history,references:ledger.references}});
      state = next;
      home();
      if (history.length) notice('Compra guardada en el historial.');
    } catch (error) {
      // Do not retry a possibly committed checkout. Reconcile by receipt ID.
      let current;
      try { current = await request(); } catch { /* show a retry for GET only */ }
      if (current) {
        state = current;
        // A confirmed conflict can be retried once if another product changed.
        // Apply only our line to the latest snapshot, preserving references.
        if (editedID && error.status === 409 && current.ledger.draft?.id === draft.id) {
          const latest = structuredClone(current.ledger.draft);
          const index = latest.lines.findIndex(row=>row.id===editedID);
          const previous = ledger.draft.lines.find(row=>row.id===editedID);
          if (index >= 0 && JSON.stringify(latest.lines[index]) === JSON.stringify(previous)) {
            const replacement = draft.lines.find(row=>row.id===editedID);
            latest.lines.splice(index,1,...(replacement ? [replacement] : []));
            saving = false;
            await save(latest);
            return;
          }
        }
        home();
      }
      const recorded = history.length && current?.ledger.history.some(row=>row.id===history[0].id);
      notice(recorded ? 'Compra guardada en el historial.'
        : error.status === 409 ? 'Otro dispositivo cambió la compra. Revisa el carrito antes de repetir.'
        : error.status === 400 ? 'Revisa los datos de la compra, la fecha y el importe.'
        : 'No se pudo confirmar el cambio. Actualiza las compras antes de repetir.',!current);
    } finally {
      saving = false;
      content.inert = false;
      if (requested) { requested=false; refresh(); }
    }
  }

  function home() {
    editing = false;
    notice('');
    const expanded = new Set([...content.querySelectorAll('details[open]')].map(row=>row.dataset.id));
    content.replaceChildren();
    const {draft,history} = state.ledger;
    const cart = element('section',null,'purchase-cart');
    const add = button('Importar de Mi lista',importList,draft ? 'secondary-button' : 'primary-button');
    const go = button('Ir al catálogo',()=>{ dialog.close(); browse(); });
    if (!draft) {
      cart.append(element('h3','Nueva compra'),
        element('p','Elige productos de Mi lista y registra la tienda. Puedes importar solo los que ya marcaste.'));
      const actions = element('div',null,'purchase-actions');
      actions.append(add,go);
      cart.append(actions);
    } else {
      const checked = draft.lines.filter(line=>line.checked).length;
      cart.append(element('span','Compra en curso','purchase-kicker'),element('h3',draft.store),
        element('p',checked+' de '+draft.lines.length+' productos marcados'));
      const rows = element('ul',null,'purchase-rows');
      draft.lines.forEach((line,index)=>{
        const li = element('li');
        const update = change => {
          const next = structuredClone(draft);
          change(next.lines,index);
          save(next, [], line.id);
        };
        const qty = element('div',null,'purchase-quantity');
        for (const amount of [-1,1]) {
          const action = amount < 0 ? 'Restar' : 'Sumar';
          const control = button(amount < 0 ? '−' : '+',()=>update(lines=>lines[index].quantity+=amount),'');
          control.setAttribute('aria-label',action+' una unidad de '+line.name);
          control.disabled = amount < 0 ? line.quantity <= Math.max(1,line.scanned?.length??0) : line.quantity>=99;
          if (amount > 0) qty.append(element('span',line.quantity));
          qty.append(control);
        }
        const remove = button('×',()=>update(lines=>lines.splice(index,1)),'purchase-remove');
        remove.setAttribute('aria-label','Retirar '+line.name+' de la compra');
        li.append(checkbox(line,line.checked,value=>update(lines=>lines[index].checked=value)),qty,remove);
        rows.append(li);
      });
      const controls = element('div',null,'purchase-actions');
      const finish = button('Finalizar compra',checkout,'primary-button');
      finish.disabled = !checked;
      controls.append(add,finish);
      const discard = button('Descartar carrito',()=>{
        if (window.confirm('¿Descartar este carrito en todos los dispositivos? Se conservarán Mi lista y el historial.')) save(null);
      },'text-button');
      cart.append(rows,controls,discard);
    }
    content.append(cart,historyView(history,expanded));
  }

  function begin(title) {
    editing = true;
    notice('');
    const form = element('form',null,'purchase-form');
    form.append(element('h3',title));
    content.replaceChildren(form);
    dialog.scrollTop = 0;
    return form;
  }
  function confirmForm(form,title,submit) {
    const controls = element('div',null,'purchase-actions');
    const saveButton = element('button',title,'primary-button');
    saveButton.type = 'submit';
    controls.append(button('Volver',home),saveButton);
    form.append(controls);
    const revision = state.revision;
    form.addEventListener('submit',event=>{
      event.preventDefault();
      if (state.revision !== revision || saving || saveButton.disabled) return;
      submit();
    });
    return saveButton;
  }

  function importList() {
    const items = list();
    if (!items) return notice('Espera a que se actualice Mi lista e inténtalo de nuevo.');
    const {draft,history} = state.ledger;
    const form = begin('Importar de Mi lista');
    const place = element('input');
    place.required = true;
    place.maxLength = 60;
    place.placeholder = 'Nombre de la tienda';
    place.value = draft?.store ?? history[0]?.store ?? '';
    place.setAttribute('list','purchase-stores');
    const suggestions = element('datalist');
    suggestions.id = 'purchase-stores';
    for (const store of new Set(['Carulla','Costco','Éxito',...history.slice(0,10).map(p=>p.store)])) {
      const option = element('option');
      option.value = store;
      suggestions.append(option);
    }
    form.append(field('Tienda',place),suggestions);
    const all = element('div',null,'purchase-filters');
    const rows = element('ul',null,'purchase-rows');
    const inputs = [];
    const someBought = items.some(line=>line.isBought);
    for (const item of items) {
      const li = element('li');
      const choice = checkbox(item,!someBought || item.isBought,update);
      inputs.push(choice.querySelector('input'));
      li.append(choice,element('span','× '+item.quantity));
      if (item.isBought) li.append(element('span','Comprado','purchase-kicker'));
      rows.append(li);
    }
    for (const [name,test] of [['Todos',()=>true],['Comprados',i=>i.isBought],['Pendientes',i=>!i.isBought],['Ninguno',()=>false]]) {
      all.append(button(name,()=>{
        inputs.forEach((input,i)=>input.checked=test(items[i]));
        update();
      },''));
    }
    if (items.length) form.append(all,rows);
    else form.append(element('p','Tu lista está vacía. Añade productos desde el catálogo para importarlos.'),
      button('Ir al catálogo',()=>{dialog.close();browse();}));
    const count = element('p');
    form.append(count);
    const confirm = confirmForm(form,'Importar a la compra',()=>{
      const next = draft ? structuredClone(draft) : {id:crypto.randomUUID().toUpperCase(),startedAt:time(),lines:[]};
      next.store = place.value.trim();
      items.forEach((item,i)=>{
        if (!inputs[i].checked) return;
        const current = next.lines.find(line=>line.id===item.id);
        if (current) { if (item.isBought) current.checked = true; }
        else {
          const {id,name,note,category,quantity,isBought} = item;
          next.lines.push({id,name,category,note,quantity,checked:isBought});
        }
      });
      save(next);
    });
    function update() {
      const selected = inputs.filter(c=>c.checked).length;
      count.textContent = selected+' de '+items.length+' seleccionados. Mi lista se conservará.';
      confirm.disabled = !selected || !place.value.trim();
    }
    place.addEventListener('input',update);
    update();
  }

  function checkout() {
    const {draft} = state.ledger;
    const lines = draft.lines.filter(row=>row.checked);
    const form = begin('Finalizar compra');
    form.append(element('p',draft.store+' · '+lines.length+(lines.length===1?' producto marcado':' productos marcados')));
    const amount = element('input');
    amount.inputMode = 'decimal';
    amount.placeholder='0,00';
    amount.pattern = '[0-9]{1,12}([.,][0-9]{1,2})?';
    amount.title = 'Sin separadores de miles y con máximo dos decimales';
    const currency = element('select');
    currency.append(element('option','COP'),element('option','USD'));
    const fields = element('div',null,'purchase-fields');
    fields.append(field('Total (opcional)',amount),field('Moneda',currency));
    const when = element('input');
    when.type = 'datetime-local';
    when.max = new Date(Date.now()-new Date().getTimezoneOffset()*60000).toISOString().slice(0,16);
    form.append(fields,field('Fecha y hora (opcional)',when),
      element('p','Deja la fecha en blanco para guardar la hora actual. La tienda, el importe y los productos marcados serán públicos. Mi lista seguirá igual.'));
    confirmForm(form,'Guardar compra',()=>{
      const finishedAt = when.value ? new Date(when.value).getTime()/1000 : time();
      if (!Number.isFinite(finishedAt) || finishedAt>time()) return notice('Selecciona una fecha y hora anteriores.');
      const record = {id:draft.id,store:draft.store,finishedAt,lines};
      if (amount.value) record.receipt={amount:Number(amount.value.replace(',','.')),currency:currency.value};
      save(null,[record]);
    });
  }

  for (const id of ['purchases-button','mobile-purchases']) {
    document.getElementById(id).addEventListener('click',()=>{
      dialog.showModal();
      dialog.scrollTop = 0;
      if (state) home();
      else notice('Cargando compras…');
      refresh();
    });
  }
  document.getElementById('purchase-close').addEventListener('click',()=>dialog.close());
  dialog.addEventListener('close',()=>{ editing=false; });
  return {refresh};
}
