// This lives on the existing MercadoLive object. Store only preferences and
// reversible deletion markers. Stock and depletion reports still need the
// original receipt IDs and the source ledger is shared with earlier releases.
const settingsPath='/api/configuracion';
const defaultStores=['PriceSmart','Carulla','Éxito','Costco'];
const storeKey=s=>normalized(s).replace(/\s+/gu,' ').trim();
const receiptID=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
function validateStores(list) {
  if (!Array.isArray(list) || list.length>40 || list.some(name=>typeof name!=='string' ||
      /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u.test(name) || [...name].length>60)) return null;
  const stores=list.map(s=>s.trim().replace(/\s+/gu,' ').normalize('NFC'));
  const keys=stores.map(storeKey);
  if (new Set(keys).size!==keys.length || keys.some(k=>['','otra tienda','elige una tienda','—'].includes(k))) return null;
  return stores;
}
async function marketSettings(request,env) {
  const {method,headers}=request;
  const url=new URL(request.url);
  if (url.search) return problem('Ruta no encontrada.',404);
  if (!['POST','GET'].includes(method)) return problem('Método no admitido.',405);
  if (headers.has('Authorization') || headers.has('X-CM-Hogar') ||
      (headers.has('Origin') && headers.get('Origin')!==url.origin) ||
      (method==='POST' && headers.has('Sec-Fetch-Site') && headers.get('Sec-Fetch-Site')!=='same-origin'))
    return problem('Origen no admitido.',403);
  try {
    const room=env.LIVE.getByName('mercado');
    let body;
    if (method==='POST') {
      const input=await readJSON(request,12288);
      if (input instanceof Response) return input;
      if (!Number.isSafeInteger(input?.revision) || input.revision<0) return problem('Revisa la versión.',400);
      const {kind,revision}=input;
      if (kind==='stores') {
        const stores=validateStores(input.stores);
        if (!stores) return problem('Usa hasta 40 tiendas distintas, de 1 a 60 caracteres.',400);
        body={kind,revision,stores};
      } else if (['trash','restore'].includes(kind) && input.confirmed===true &&
                 typeof input.id==='string' && receiptID.test(input.id)) {
        // No client can plant a deletion marker for a draft or future purchase.
        const state=await sharedMarket(new Request(url.origin+'/v1/household'),env);
        if (!state.ok) return problem('No se pudo comprobar la compra.',503);
        const id=input.id.toLowerCase();
        if (!(await state.json()).ledger.history.some(p=>p.id.toLowerCase()===id))
          return problem('La compra no está en el historial.',404);
        body={kind,revision,id};
      } else return problem('Operación inválida.',400);
    }
    return await room.fetch('https://live.internal/settings',{
      method,body:body && JSON.stringify(body)
    });
  } catch { return problem('Configuración no disponible.',503); }
}

export function settingsStorage(storage) {
  const sql=(...args)=>storage.sql.exec(...args);
  sql('CREATE TABLE IF NOT EXISTS market_config (id INTEGER PRIMARY KEY, revision INTEGER NOT NULL, stores TEXT NOT NULL)');
  sql('CREATE TABLE IF NOT EXISTS deleted_receipts (id TEXT PRIMARY KEY)');
  return command=>storage.transactionSync(()=>{
    const current=sql('SELECT revision,stores FROM market_config WHERE id=1').toArray()[0];
    let revision=current?.revision??0;
    let stores=current?JSON.parse(current.stores):defaultStores;
    if (command) {
      if (command.revision!==revision) return problem('La configuración cambió. Revisa la última versión.',409);
      if (command.kind==='stores') stores=command.stores;
      else {
        const deleted=sql('SELECT id FROM deleted_receipts WHERE id=?',command.id).toArray().length>0;
        if (deleted===(command.kind==='trash')) return problem('La compra ya cambió de estado.',409);
        if (deleted) sql('DELETE FROM deleted_receipts WHERE id=?',command.id);
        else sql('INSERT INTO deleted_receipts VALUES (?)',command.id);
      }
      sql('INSERT OR REPLACE INTO market_config VALUES(1,?,?)',++revision,JSON.stringify(stores));
    }
    return reply({revision,stores,trash:sql('SELECT id FROM deleted_receipts ORDER BY id').toArray().map(r=>r.id)});
  });
}
