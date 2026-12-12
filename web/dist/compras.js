import {$, make, button, line, date, money, reference, selectionList, api} from './mercado.js?v=12';

export function canUndo(snapshot, report) {
  const latest=snapshot.inventory.reports.findLast(r=>r.productID===report.productID);
  const item=snapshot.ledger.draft?.lines.find(p=>p.id===report.productID);
  return !report.undoneAt && latest?.id===report.id && !Object.hasOwn(snapshot.inventory.stock, report.productID)
    && (!item || (!item.checked && item.quantity===1 && !item.scanned?.length));
}
export function nameOf(snapshot, report) {
  return snapshot.ledger.history.find(p=>p.id===report.purchaseID)?.lines.find(l=>l.id===report.productID)?.name??report.productID;
}
export function renderHistory(snapshot, undo, removed) {
  const {references}=snapshot.ledger;
  const history=snapshot.ledger.history.filter(p=>!removed(p));
  const {reports}=snapshot.inventory;
  const opened=new Set([...$('receipts').querySelectorAll('details[open]')].map(d=>d.dataset.id));
  const receipts=history.map(p=>{
    const details=make('details',undefined,'block');
    details.dataset.id=p.id;
    details.open=opened.has(p.id);
    const summary=make('summary',p.store+(p.receipt?' · '+money(p.receipt):''));
    summary.append(make('small',date(p.finishedAt)+' · '+p.lines.length+(p.lines.length===1?' producto':' productos')));
    const list=make('ul');
    list.append(...selectionList(p.lines));
    details.append(summary,list);
    return details;
  });
  $('receipts').replaceChildren(...(receipts.length?receipts:[make('p','Aún no hay compras finalizadas.')]));
  const consumption=make('div',undefined,'block');
  const intervals=new Map();
  for (const purchase of history) {
    for (const item of purchase.lines) {
      const entry=intervals.get(item.id)??{name:item.name,dates:[],durations:[]};
      entry.dates.push(purchase.finishedAt);
      const report=reports.find(r=>r.purchaseID===purchase.id && r.productID===item.id && !r.undoneAt);
      if (report) entry.durations.push(report.reportedAt-purchase.finishedAt);
      intervals.set(item.id,entry);
    }
  }
  function avg(times) {
    if (!times.length) return 'Sin datos';
    const days=times.reduce((a,b)=>a+b,0)/times.length/86400;
    if (days<0.1) return 'Menos de 0,1 días';
    return days.toLocaleString('es-CO',{maximumFractionDigits:1})+(days===1?' día':' días');
  }
  for (const item of intervals.values()) {
    const gaps=item.dates.slice(1).map((time,i)=>item.dates[i]-time);
    if (!gaps.length && !item.durations.length) continue;
    const el=make('div',item.name);
    el.append(make('small','Entre compras · '+avg(gaps)+'  /  Hasta el aviso · '+avg(item.durations)));
    consumption.append(el);
  }
  for (const report of [...reports].reverse()) {
    const entry=line(nameOf(snapshot, report),report.undoneAt?'Deshecho':'Se acabó');
    entry.firstChild.append(make('small',date(report.reportedAt)));
    if (canUndo(snapshot, report)) entry.append(button('Deshacer',()=>undo(report)));
    consumption.append(entry);
  }
  if (!consumption.childElementCount) consumption.append(make('p','Aún no hay intervalos ni avisos de consumo.'));
  $('reports').replaceChildren(consumption);
  const brands=make('div',undefined,'block');
  brands.append(...references.map(r=>line(r.productName,reference(r))));
  if (!references.length) brands.append(make('p','Las marcas que vincules en el iPhone aparecerán aquí.'));
  $('brands').replaceChildren(brands);
}

// This optional read-only archive is never used to build a cart or infer stock.
$('archive').ontoggle=async()=>{
  if (!$('archive').open) return;
  const container=$('previous');
  container.textContent='Cargando…';
  try {
    const {items}=await api('/api/list');
    container.replaceChildren(...items.map(item=>{
      const row=line(item.name,(item.isBought?'Comprado':'Pendiente')+' · × '+item.quantity);
      if (item.note) row.firstChild.append(make('small',item.note));
      return row;
    }));
    if (!items.length) container.textContent='No hay selecciones anteriores.';
  } catch {
    container.textContent='No se pudo leer el archivo. Vuelve a abrirlo para reintentar.';
  }
};
