const $=id=>document.getElementById(id);
const make=(tag,text,css)=>{
  const el=document.createElement(tag);
  if (text!==undefined) el.textContent=text;
  if (css) el.className=css;
  return el;
};
function button(text,click,css) {
  const el=make('button',text,css);
  el.type='button';
  el.addEventListener('click',click);
  return el;
}
function line(label,detail) {
  const el=make('div',undefined,'line');
  el.append(make('span',label),make('span',detail));
  return el;
}
const uuid=()=>crypto.randomUUID().toUpperCase();
const normalized=s=>s.normalize('NFD').replace(/\p{M}/gu,'').toLowerCase().trim();
const date=t=>new Date(t*1000).toLocaleString('es-CO',{dateStyle:'medium',timeStyle:'short'});
const reference=r=>[r.brand,r.presentation,r.barcode].filter(Boolean).join(' · ');
const money=r=>r.amount.toLocaleString('es-CO',{style:'currency',currency:r.currency});
async function api(path,{method='GET',body,tag,watch,signal}={}) {
  const headers={Accept:'application/json'};
  if (body) headers['Content-Type']='application/json';
  if (tag!==undefined) headers['If-None-Match']='"'+tag+'"';
  if (watch) headers.Prefer='wait=8';
  const pending=new AbortController();
  const stop=()=>pending.abort();
  const timer=setTimeout(stop,14000);
  signal?.addEventListener('abort',stop,{once:true});
  try {
    const response=await fetch(path,{
      method,headers,body:body && JSON.stringify(body),credentials:'omit',
      redirect:'error',cache:'no-store',signal:pending.signal
    });
    if (response.status===304 || response.status===204) return;
    if (!response.ok) {
      const data=await response.json().catch(()=>({}));
      throw Object.assign(new Error(data.error || 'No se pudo confirmar la operación.'),{status:response.status});
    }
    return await response.json();
  } finally {
    clearTimeout(timer);
    signal?.removeEventListener('abort',stop);
  }
}
function selectionList(lines) {
  return lines.map(item=>{
    const element=make('li',undefined,'line');
    const label=make('span',item.name);
    if (item.note) label.append(make('small',item.note));
    for (const r of item.scanned??[]) label.append(make('small',reference(r)));
    element.append(label,make('span','× '+item.quantity));
    return element;
  });
}

export {$, make, button, line, uuid, normalized, date, reference, money, api, selectionList};
