import assert from 'node:assert/strict';
import {test} from 'node:test';
import {readFile} from 'node:fs/promises';
import worker from '../dist/server/index.js';
import {localEnv} from './local-db.mjs';
const url='https://camiloymariana.co';
const request=(env,path,method='GET',body,headers={}) => worker.fetch(new Request(url+path,{
 method,headers:body===undefined?headers:{'Content-Type':'application/json',...headers},
 body:body===undefined?undefined:JSON.stringify(body)
}),env);
const items=async(env)=>{const r=await request(env,'/api/catalog');assert.equal(r.headers.get('cache-control'),'no-store');return (await r.json()).aisles.flatMap(a=>a.categories.flatMap(c=>c.items));};
test('112+ products, stable API, edits shared across independent requests',async()=>{
 const env=localEnv();
 const first=await items(env);assert.equal(first.length,118);
 assert(first.every(([id])=>/^[a-zA-Z0-9_-]{1,80}$/.test(id)));
 const p=await request(env,'/api/catalog/products','POST',{name:' Tomates   cherry ',category:'0:0'});
 assert.equal(p.status,201);const {product}=await p.json();assert.equal(product.name,'Tomates cherry');
 assert((await items(env)).some(([id,name])=>id===product.id&&name==='Tomates cherry'));
 const duplicate=await request(env,'/api/catalog/products','POST',{name:'Tómates cherry',category:'0:0'});assert.equal(duplicate.status,409);
 assert.equal((await request(env,'/api/catalog/products/'+product.id,'DELETE')).status,200);
 assert(!(await items(env)).some(([id])=>id===product.id));
 assert.equal((await request(env,'/api/catalog/products/'+product.id+'/restore','POST')).status,200);
 assert((await items(env)).some(([id])=>id===product.id));
});
test('hide and restore original products, reject unknown and invalid inputs',async()=>{
 const env=localEnv();const id=(await items(env))[0][0];
 assert.equal((await request(env,'/api/catalog/products/'+id,'DELETE')).status,200);
 assert.equal((await items(env)).length,117);
 assert.equal((await request(env,'/api/catalog/products/'+id+'/restore','POST')).status,200);
 assert.equal((await items(env)).length,118);
 assert.equal((await request(env,'/api/catalog/products/unknown','DELETE')).status,404);
 assert.equal((await request(env,'/api/catalog/products','POST',{name:'X',category:'99:0'})).status,400);
 assert.equal((await request(env,'/api/catalog/products','POST',{name:'X'.repeat(1100),category:'0:0'})).status,413);
 assert.equal((await request(env,'/api/catalog/products','POST',{name:'X',category:'0:0'},{Origin:'https://other.invalid'})).status,403);
});
test('static pages and module load without credentials',async()=>{
 const r=await request(localEnv(),'/');assert.equal(r.status,200);assert((await r.text()).includes('Añadir producto'));
 const a=await request(localEnv(),'/mercado-edicion.js?v=7');assert.equal(a.status,200);assert.match(a.headers.get('content-type'),/javascript/);
});

test('the two market illustrations are served intact with or without a query string', async () => {
  for (const name of ['mercado', 'categorias']) {
    const path = '/identidad/' + name + '.webp';
    const image = await request(localEnv(),path + '?v=1');
    assert.equal(image.headers.get('Content-Type'), 'image/webp');
    assert.deepEqual(Buffer.from(await image.arrayBuffer()), await readFile(new URL('../dist' + path, import.meta.url)));
    const head = await request(localEnv(),path,'HEAD');
    assert.equal(head.status, 200);
    assert.equal(head.body, null);
  }
});

const lemon = {id: 'limon', name: 'Limón', note: null, category: 'Frutas y verduras', quantity: 1, isBought: false};
const readList = async env => {
  const response = await request(env, '/api/list');
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  return response.json();
};

test('iPhone and web share selections, quantities, purchases and removals', async () => {
  const env = localEnv();
  assert.deepEqual(await readList(env), {revision: 0, items: []});
  const initial = await request(env, '/api/list', 'PUT', {revision: 0, items: [lemon]});
  assert.equal(initial.status, 200);
  assert.deepEqual(await initial.json(), {revision: 1, items: [lemon]});

  const web = await readList(env);
  web.items[0].isBought = true;
  web.items[0].quantity = 4;
  const update = await request(env, '/api/list', 'PUT', web);
  assert.equal(update.status, 200);
  assert.deepEqual(await readList(env), {revision: 2, items: [{...lemon, isBought: true, quantity: 4}]});

  const catalogBeforeRemoval = await items(env);
  assert.equal((await request(env, '/api/list', 'PUT', {revision: 2, items: []})).status, 200);
  assert.deepEqual(await readList(env), {revision: 3, items: []});
  assert.deepEqual(await items(env), catalogBeforeRemoval);
});

test('only one concurrent edit of a revision succeeds and a retry cannot overwrite it', async () => {
  const env = localEnv();
  const clients = [{revision: 0, items: [lemon]}, {revision: 0, items: [{...lemon, quantity: 3}]}];
  const outcomes = await Promise.all(clients.map(body => request(env, '/api/list', 'PUT', body)));
  assert.deepEqual(outcomes.map(result => result.status).sort(), [200, 409]);
  const winner = outcomes.findIndex(result => result.status === 200);
  assert.deepEqual(await readList(env), {revision: 1, items: clients[winner].items});
  assert.equal((await request(env, '/api/list', 'PUT', clients[winner])).status, 409);
});

test('invalid, oversized, cross-origin and paused writes preserve the list', async () => {
  const env = localEnv();
  for (const entry of [
    {...lemon, quantity: 100}, {...lemon, isBought: 1}, {...lemon, id: ''},
    {...lemon, category: ' '}, {...lemon, note: 2},
  ]) {
    assert.equal((await request(env, '/api/list', 'PUT', {revision: 0, items: [entry]})).status, 400);
  }
  assert.equal((await request(env, '/api/list', 'PUT', null)).status, 400);
  assert.equal((await request(env, '/api/list', 'PUT', {revision: -1, items: []})).status, 400);
  assert.equal((await request(env, '/api/list', 'PUT', {revision: 0, items: [lemon, lemon]})).status, 400);
  const data = {revision: 0, items: [lemon]};
  assert.equal((await request(env, '/api/list', 'PUT', data, {'Content-Type': 'text/plain'})).status, 415);
  assert.equal((await request(env, '/api/list', 'PUT', data, {Origin: 'https://other.invalid'})).status, 403);
  assert.equal((await request(env, '/api/list', 'PUT', {...data, padding: 'a'.repeat(1024 * 1024)})).status, 413);
  env.CATALOG_WRITES_PAUSED = '1';
  assert.equal((await request(env, '/api/list', 'PUT', data)).status, 503);
  assert.deepEqual(await readList(env), {revision: 0, items: []});
});

test('the first concurrent clients upgrade a catalog-only database without changing catalog data', async () => {
  const env = localEnv({catalogOnly: true});
  await request(env, '/api/catalog/products', 'POST', {name: 'Producto existente', category: '0:0'});
  await request(env, '/api/catalog/products/limon', 'DELETE');
  const catalogChanges = () => env.DB.prepare('SELECT * FROM catalog_changes ORDER BY id').all().results;
  const saved = catalogChanges();
  assert.equal(saved.length, 2);
  assert.equal(env.DB.prepare("SELECT name FROM sqlite_schema WHERE name = 'shopping_list'").first(), null);

  const initial = await Promise.all([readList(env), readList(env)]);
  assert.deepEqual(initial, [{revision: 0, items: []}, {revision: 0, items: []}]);
  assert.deepEqual(catalogChanges(), saved);
  const body = {revision: 0, items: [lemon]};
  assert.equal((await request(env, '/api/list', 'PUT', body)).status, 200);
  const stored = await readList(env);
  // Running the same migration again (e.g. a second Worker finishing bootstrap) preserves the selection.
  const {readFileSync} = await import('node:fs');
  const migration = readFileSync(new URL('../drizzle/0001_shopping_list.sql', import.meta.url), 'utf8');
  env.DB.batch(migration.split(';').map(sql => sql.trim()).filter(Boolean).map(sql => env.DB.prepare(sql)));
  assert.deepEqual(await readList(env), stored);
  assert.deepEqual(catalogChanges(), saved);
});

test('racing first writes keep one winner with either missing schema or a missing initial row', async () => {
  for (const catalogOnly of [true, false]) {
    const env = localEnv({catalogOnly});
    if (!catalogOnly) env.DB.prepare('DELETE FROM shopping_list').run();
    const writes = [1, 2].map(quantity => request(env, '/api/list', 'PUT', {
      revision: 0, items: [{...lemon, quantity}],
    }));
    const results = await Promise.all(writes);
    assert.deepEqual(results.map(result => result.status).sort(), [200, 409]);
    const winner = results.find(result => result.status === 200);
    assert.deepEqual(await readList(env), await winner.json());
  }
});

test('simultaneous purchases merge independent edits, while a conflicting removal is rejected', async () => {
  const env = localEnv({catalogOnly: true});
  const apple = {...lemon, id: 'manzana', name: 'Manzana'};
  const edit = body => request(env, '/api/list', 'PATCH', body);
  const selected = await Promise.all([edit({after: lemon}), edit({after: apple})]);
  assert.deepEqual(selected.map(r => r.status), [200, 200]);
  const changed = await Promise.all([
    edit({before: lemon, after: {...lemon, isBought: true}}),
    edit({before: lemon, after: {...lemon, quantity: 3}}),
    edit({before: lemon, after: {...lemon, note: 'Verdes'}}),
  ]);
  assert.deepEqual(changed.map(r => r.status), [200, 200, 200]);
  const current = await readList(env);
  assert.equal(current.revision, 5);
  const fruit = current.items.find(item => item.id === lemon.id);
  assert.deepEqual(fruit, {...lemon, quantity: 3, isBought: true, note: 'Verdes'});
  assert.equal((await edit({before: lemon, after: {...lemon, note: 'Grandes'}})).status, 409);
  assert.equal((await edit({before: lemon})).status, 409);
  assert.equal((await edit({before: lemon, after: {...lemon, quantity: 2}})).status, 409);
  assert.equal((await edit({before: fruit, after: apple})).status, 400);
  assert.equal((await edit({after: {...apple, quantity: 100}})).status, 400);
  assert.equal((await edit({before: fruit})).status, 200);
  assert.deepEqual(await readList(env), {revision: 6, items: [apple]});
});

test('the shared room only receives confirmed changes and rejects public publishing', async () => {
  const events = [];
  const env = localEnv();
  env.LIVE = {getByName(name) {
    assert.equal(name, 'mercado');
    return {fetch(url, options) {
      events.push(JSON.parse(options.body));
      return new Response(null, {status: 204});
    }};
  }};
  assert.equal((await request(env, '/api/live', 'POST', {type: 'catalog'})).status, 405);
  assert.equal((await request(env, '/api/live', 'GET', undefined, {Origin: 'https://other.invalid'})).status, 403);
  const saved = await request(env, '/api/list', 'PATCH', {after: lemon});
  await request(env, '/api/list', 'PATCH', {after: lemon});
  await request(env, '/api/list', 'PUT', {items: [], revision: 0});
  const cleared = await request(env, '/api/list', 'PUT', {items: [], revision: 1});
  await request(env, '/api/catalog/products/limon', 'DELETE');
  await request(env, '/api/catalog/products/limon/restore', 'POST');
  assert.deepEqual(events, [
    {type: 'list', list: await saved.json()}, {type: 'list', list: await cleared.json()},
    {type: 'catalog'}, {type: 'catalog'},
  ]);
});

const purchaseURL = '/api/purchases';
const purchaseID = '4C846295-3A8A-4EBD-8384-788BC3D6C8D5';
const barcode = {barcode:'4006381333931',productID:'leche',productName:'Leche',brand:'Marca A',presentation:'1 L'};
const line = {id:'leche',name:'Leche',category:'Lácteos',quantity:2,checked:true,scanned:[barcode]};
const draft = {id:purchaseID,store:'Tienda local',startedAt:1700000000,lines:[line]};
const purchase = {id:purchaseID,store:draft.store,finishedAt:1700000060,lines:[line],receipt:{amount:1234.56,currency:'COP'}};
function putCart(env,revision,cart,history=[],references=[barcode]){
 return request(env,purchaseURL,'PUT',{revision,delta:{draft:cart,references,history}});
}

test('dos clientes comparten el carrito y el historial sin cambiar Mi lista ni duplicar la compra',async()=>{
 const env=localEnv({catalogOnly:true});
 const messages=[];
 env.LIVE={getByName:()=>({fetch:async(_,options)=>{messages.push(JSON.parse(options.body));return new Response(null,{status:204});}})};
 const before=await (await request(env,'/api/list')).json();
 const initial=await (await request(env,purchaseURL)).json();
 assert.deepEqual(initial,{revision:0,ledger:{draft:null,history:[],references:[]}});
 assert.equal((await putCart(env,0,draft)).status,200);
 const other=await (await request(env,purchaseURL)).json();
 assert.deepEqual(other.ledger.draft,draft);
 assert.deepEqual(other.ledger.references,[barcode]);
 const results=await Promise.all([putCart(env,1,null,[purchase]),putCart(env,1,null,[purchase])]);
 assert.deepEqual(results.map(r=>r.status).sort(),[200,409]);
 const completed=await (await request(env,purchaseURL)).json();
 assert.deepEqual(completed,{revision:2,ledger:{draft:null,history:[purchase],references:[barcode]}});
 assert.equal((await putCart(env,2,null,[purchase])).status,409);
 assert.equal((await putCart(env,2,draft)).status,409);
 assert.deepEqual(await (await request(env,purchaseURL)).json(),completed);
 assert.deepEqual(messages,[{type:'purchases'},{type:'purchases'}]);
 assert.deepEqual(await (await request(env,'/api/list')).json(),before);
});

test('la importación agrega recibos por fecha sin sustituir el historial y el lote es atómico',async()=>{
 const env=localEnv();
 const older={...purchase,id:crypto.randomUUID(),finishedAt:1640000000};
 const newer={...purchase,id:crypto.randomUUID(),finishedAt:1750000000};
 assert.equal((await putCart(env,0,null,[purchase])).status,200);
 const duplicate=await putCart(env,1,null,[older,purchase]);
 assert.equal(duplicate.status,409);
 assert.deepEqual((await (await request(env,purchaseURL)).json()).ledger.history,[purchase]);
 const saved=await (await putCart(env,1,null,[older,newer])).json();
 assert.deepEqual(saved.ledger.history,[newer,purchase,older]);
 assert.equal((await putCart(env,1,null)).status,409);
 const next=await (await putCart(env,2,null,[],[])).json();
 assert.deepEqual(next.ledger.history,saved.ledger.history);
});

test('las compras rechazan líneas, fechas, recibos y códigos inválidos y respetan la pausa',async()=>{
 const env=localEnv();
 for(const invalid of [{...line,checked:0},{...line,quantity:0},{...line,scanned:[{...barcode,barcode:"4006381333932"}]},
                         {...line,scanned:[{...barcode,productID:'otro'}]},{...line,scanned:[barcode,barcode]}]){
  assert.equal((await putCart(env,0,{...draft,lines:[invalid]})).status,400);
 }
 for(const bad of [{...purchase,finishedAt:'ayer'},{...purchase,receipt:{currency:'COP',amount:-1}},
                   {...purchase,receipt:{currency:'EUR',amount:10}},{...purchase,lines:[{...line,checked:false}]}]){
  assert.equal((await putCart(env,0,null,[bad])).status,400);
 }
 assert.equal((await putCart(env,0,{...draft,lines:[line,line]})).status,400);
 assert.equal((await putCart(env,0,draft,[],[barcode,barcode])).status,400);
 assert.equal((await request(env,purchaseURL,'PUT',{}, {Origin:'https://external.invalid'})).status,403);
 assert.equal((await request(env,purchaseURL,'DELETE')).status,405);
 env.CATALOG_WRITES_PAUSED='1';
 assert.equal((await putCart(env,0,draft)).status,503);
 assert.equal((await (await request(env,purchaseURL)).json()).revision,0);
});

test('navegación única en escritorio y móvil, con los estados del iPhone dentro de Mercado',async()=>{
  const env=localEnv();
  const html=await (await request(env,'/')).text();
  assert.equal((html.match(/<nav\b/g)??[]).length,1);
  const nav=html.match(/<nav\b[^>]*>([\s\S]*?)<\/nav>/)[1];
  assert.deepEqual(Array.from(nav.matchAll(/<button[^>]*>(.*?)<\/button>/g),m=>m[1].replace(/<[^>]+>/g,'')),['Mercado','Compras']);
  assert.doesNotMatch(html,/Mi lista|shopping-list|mobile-list|open-list|list-button|Vaciar lista/i);
  for (const text of ['Pendientes','En casa','Buscar producto','Nueva compra','Historial','Añadir producto']) {
    assert.ok(html.includes(text),text);
  }
  for (const match of html.matchAll(/(?:href|src)="(\/[^"]+)"/g)) {
    assert.equal((await request(env,match[1])).status,200,match[1]);
  }
});

test('Mercado conserva la revisión y conecta solo el estado público sin reenviar credenciales',async()=>{
  const seen=[];
  const env={MERCADO:{async fetch(req){
    seen.push({path:req.url,headers:Object.fromEntries(req.headers),body:await req.text()});
    if (req.headers.has('if-none-match')) return new Response(null,{status:304});
    if (req.method==='POST') return Response.json({},{status:409});
    return Response.json({revision:4},{headers:{ETag:'"4"','Set-Cookie':'session=example'}});
  }}};
  const path='/v1/household';
  const result=await request(env,path,'GET',undefined,{'Cookie':'session=example',Origin:url});
  assert.equal(result.status,200);
  assert.equal(result.headers.get('etag'),'"4"');
  assert.equal(result.headers.has('set-cookie'),false);
  assert.match(result.headers.get('cache-control'),/no-store/);
  assert.deepEqual(await result.json(),{revision:4});
  const waiting=await request(env,path,'GET',undefined,{'If-None-Match':'"4"',Prefer:'wait=8'});
  assert.equal(waiting.status,304);
  assert.equal(waiting.body,null);
  assert.equal(seen[1].headers['if-none-match'],'"4"');
  assert.equal(seen[1].headers.prefer,'wait=8');
  const changed=await request(env,path,'POST',{revision:3},{Origin:url,'Sec-Fetch-Site':'same-origin'});
  assert.equal(changed.status,409);
  assert.deepEqual(JSON.parse(seen[2].body),{revision:3});
  for (const call of seen) {
    assert.equal(call.path,'https://camiloymariana-hogar.jacmusic.workers.dev/v1/household');
    assert.equal(call.headers.cookie,undefined);
    assert.equal(call.headers.authorization,undefined);
    assert.equal(call.headers.origin,undefined);
  }
  for (const headers of [{Origin:'https://otro.invalid'},{'Sec-Fetch-Site':'cross-site'},{Authorization:'test'},{'X-CM-Hogar':'1'}]) {
    assert.equal((await request(env,path,'POST',{},headers)).status,403);
  }
  assert.equal((await request(env,path+'?room=otro')).status,404);
  assert.equal((await request(env,path,'PUT',{})).status,405);
  assert.equal((await request(env,'/v1/link')).status,404);
  assert.equal((await request(localEnv(),path)).status,503);
  assert.equal(seen.length,3);
  const wrangler=JSON.parse(await readFile(new URL('../wrangler.ensayo.jsonc',import.meta.url),'utf8'));
  assert.deepEqual(wrangler.services,[{binding:'MERCADO',service:'camiloymariana-hogar'}]);
});

test('la selección anterior sigue intacta al compartir una compra en dos navegadores locales',async()=>{
  const {localMarket}=await import('./local-market.mjs');
  const env={...localEnv(),MERCADO:localMarket()};
  const other={MERCADO:env.MERCADO};
  const path='/v1/household';
  assert.equal((await request(env,'/api/list','PATCH',{after:lemon})).status,200);
  const previous=await readList(env);
  const draft={id:crypto.randomUUID(),startedAt:Date.now()/1000,store:'Tienda local',
    lines:[{id:'limon',name:'Limón',category:'Frutas y verduras',quantity:1,checked:false}]};
  const send=async(client,body)=>{
    const response=await request(client,path,'POST',body,{Origin:url});
    assert.equal(response.status,200);
    return response.json();
  };
  const first=await send(env,{kind:'cart',revision:0,draft,references:[]});
  const waiting=request(other,path,'GET',undefined,{'If-None-Match':'"1"',Prefer:'wait=8'});
  const marked=await send(env,{kind:'line',revision:first.revision,draftID:draft.id,productID:'limon',field:'checked',before:false,after:true});
  assert.deepEqual(await (await waiting).json(),marked);
  assert.deepEqual(marked.inventory.stock,{});
  const {id,store,lines}=marked.ledger.draft;
  const finished=await send(other,{kind:'finish',serverTime:true,revision:marked.revision,purchase:{id,store,lines}});
  assert.equal(finished.inventory.stock.limon,id);
  assert.equal(finished.ledger.history.length,1);
  assert.deepEqual(await (await request(env,path)).json(),finished);
  assert.deepEqual(await readList(env),previous);
});

import {PushHub,settingsStorage} from '../dist/server/index.js';
import {localStorageSQL} from './local-db.mjs';
import {localMarket} from './local-market.mjs';

function settingsEnv() {
  const storage=localStorageSQL();
  const changes=[];
  const settings=settingsStorage(storage);
  const LIVE={getByName:()=>({async fetch(url,options) {
    if (url==='https://live.internal/settings') return settings(options.body && JSON.parse(options.body));
    changes.push(JSON.parse(options.body));
    return new Response(null,{status:204});
  }})};
  return {LIVE,MERCADO:localMarket(),storage,changes};
}
const settingsPath='/api/configuracion';
test('tiendas compartidas con revisiones, validación y persistencia',async()=>{
  const env=settingsEnv();
  const initial=await (await request(env,settingsPath)).json();
  assert.deepEqual(initial,{revision:0,stores:['PriceSmart','Carulla','Éxito','Costco'],trash:[]});
  const save=(stores,headers)=>request(env,settingsPath,'POST',{kind:'stores',revision:0,stores},headers);
  for (const options of [['  '],['ÉXITO','exito'],['Otra tienda'],['—'],['a\nb'],['a'.repeat(61)],[9],null]) {
    assert.equal((await save(options)).status,400);
  }
  assert.equal((await save(['Uno'],{Origin:'https://otro.invalid'})).status,403);
  const outcomes=await Promise.all([save(['  Tienda  A ']),save(['  Tienda  A '])]);
  assert.deepEqual(outcomes.map(r=>r.status).sort(),[200,409]);
  const stored=await (await request(env,settingsPath)).json();
  assert.deepEqual(stored,{revision:1,stores:['Tienda A'],trash:[]});
  assert.deepEqual(await settingsStorage(env.storage)().json(),stored);
  assert.deepEqual(env.changes,[{type:'catalog'}]);
});

test('papelera compartida solo para compras finalizadas, sin tocar carrito, consumos ni existencias',async()=>{
  const env=settingsEnv(), path='/v1/household';
  const id=crypto.randomUUID().toUpperCase(),line={id:'fruta',name:'Fruta',category:'Alimentos',quantity:1,checked:true};
  const draft={store:'Local',id,lines:[line],startedAt:Date.now()/1000};
  const move=(kind,revision,confirmed=true)=>request(env,settingsPath,'POST',{id,kind,revision,confirmed});
  await request(env,path,'POST',{kind:'cart',revision:0,draft,references:[]});
  assert.equal((await move('trash',0)).status,404);
  await request(env,path,'POST',{kind:'finish',revision:1,purchase:{id,store:draft.store,lines:[line]}});
  const snapshot=async()=>await (await request(env,path)).json();
  const before=await snapshot();
  assert.equal(before.inventory.stock.fruta,id);
  assert.equal((await move('trash',0,false)).status,400);
  assert.deepEqual((await (await move('trash',0)).json()).trash,[id.toLowerCase()]);
  assert.deepEqual((await (await request(env,settingsPath)).json()).trash,[id.toLowerCase()]);
  assert.equal((await move('restore',0)).status,409);
  assert.deepEqual(await snapshot(),before);
  await request(env,path,'POST',{kind:'empty',revision:2,productID:'fruta',purchaseID:id,eventID:crypto.randomUUID()});
  const emptied=await snapshot();
  assert.equal(emptied.inventory.reports.length,1);
  assert.deepEqual((await (await move('restore',1)).json()).trash,[]);
  assert.deepEqual(await snapshot(),emptied);
});

const alerts='/api/avisos', enroll=alerts+'/registro', outcome=alerts+'/resultado';
const broadcast=(env,notice)=>request(env,alerts,'POST',notice,{Origin:url});
const registration=(digit='a')=>({key:digit.repeat(64),token:digit.repeat(66)});
const notice=()=>({id:crypto.randomUUID(),title:'Mercado',message:'Prueba local',confirmed:true});

async function pushEnv(t) {
  const calls=[],responses=[];
  // All outbound traffic is intercepted, including code paths that fail tests.
  t.mock.method(globalThis,'fetch',async(path,options)=>{
    calls.push({path,options});
    return responses.shift()??new Response(null,{status:200});
  });
  const pair=await crypto.subtle.generateKey({name:'ECDSA',namedCurve:'P-256'},true,['sign','verify']);
  const material=Buffer.from(await crypto.subtle.exportKey('pkcs8',pair.privateKey)).toString('base64');
  const env={APNS_KEY_ID:'LOCALKEY01',APNS_PRIVATE_KEY:'-----BEGIN PRIVATE KEY-----\n'+material+'\n-----END PRIVATE KEY-----'};
  const storage=localStorageSQL();
  const hub=new PushHub({storage},env);
  env.PUSH={getByName:()=>hub};
  return {env,storage,hub,calls,responses,publicKey:pair.publicKey};
}

test('sin APNs permite consultar el panel pero no intenta enviar ni registra destinatarios',async()=>{
  const env={};
  assert.deepEqual(await (await request(env,alerts)).json(),{ready:false,subscribed:false,retryAfter:0});
  assert.equal((await broadcast(env,notice())).status,503);
  assert.equal((await request(env,enroll,'POST',registration())).status,503);
  assert.equal((await request(env,alerts,'POST',notice())).status,403);
  assert.equal((await request(env,alerts,'POST',notice(),{Origin:'https://otro.invalid'})).status,403);
  assert.equal((await request(env,enroll,'GET')).status,405);
  assert.equal((await request(env,enroll,'POST',registration(),{Origin:url})).status,403);
  assert.equal((await request(env,alerts+'?token=test')).status,404);
});

test('avisos requieren confirmación y destinatarios, respetan límites y no exponen identificadores',async t=>{
  const {env,calls}=await pushEnv(t);
  const payload=notice();
  assert.equal((await broadcast(env,payload)).status,409);
  assert.equal((await request(env,enroll,'POST',{key:'bad',token:'bad'})).status,400);
  assert.equal((await request(env,enroll,'POST',registration())).status,204);
  for (const edit of [{title:'a'.repeat(61)},{message:' '},{message:'z'.repeat(241)},{title:'a\nb'},
      {confirmed:false},{id:'bad'},{tokens:['x']}]) {
    assert.equal((await broadcast(env,{...payload,...edit})).status,400);
  }
  const responses=await Promise.all([broadcast(env,payload),broadcast(env,payload)]);
  assert.deepEqual(responses.map(r=>r.status).sort(),[200,202]);
  assert.equal((await broadcast(env,{...payload,title:'Otra'})).status,409);
  assert.equal((await broadcast(env,notice())).status,429);
  assert.equal((await broadcast(env,{...notice(),title:'Distinto'})).status,429);
  const status=await (await request(env,alerts)).json();
  assert.deepEqual(Object.keys(status).sort(),['ready','retryAfter','subscribed']);
  assert.ok(status.retryAfter>0 && status.subscribed);
  assert.equal(calls.length,0);
});

test('APNs simulado firma, rota tokens, excluye bajas y retira solo tokens expirados',async t=>{
  const {env,storage,hub,calls,responses,publicKey}=await pushEnv(t);
  for (const device of [registration(),registration('b'),registration('c'),{...registration(),token:'d'.repeat(68)}])
    assert.equal((await request(env,enroll,'POST',device)).status,204);
  const data=notice();
  assert.deepEqual(await (await broadcast(env,data)).json(),{accepted:0,pending:3,failed:0});
  assert.equal((await request(env,enroll,'DELETE',{key:registration('c').key})).status,204);
  responses.push(Response.json({reason:'Unregistered'},{status:410}));
  await hub.alarm();
  assert.equal(calls.length,2);
  assert.deepEqual(calls.map(c=>c.path.split('/').at(-1)).sort(),['b'.repeat(66),'d'.repeat(68)]);
  const {path,options}=calls[0];
  assert.equal(new URL(path).origin,'https://api.push.apple.com');
  assert.equal(options.redirect,'manual');
  assert.equal(options.headers['apns-topic'],'co.camiloymariana.mercado.private');
  assert.equal(options.headers['apns-push-type'],'alert');
  assert.equal(options.headers['apns-collapse-id'],data.id);
  const [head,body,sig]=options.headers.authorization.slice(7).split('.');
  assert.equal(JSON.parse(Buffer.from(head,'base64url')).alg,'ES256');
  assert.equal(JSON.parse(Buffer.from(body,'base64url')).iss,'AYHVYN8BJF');
  assert.equal(await crypto.subtle.verify({name:'ECDSA',hash:'SHA-256'},publicKey,
    Buffer.from(sig,'base64url'),Buffer.from(head+'.'+body)),true);
  assert.deepEqual(JSON.parse(options.body).aps.alert,{title:data.title,subtitle:'Aviso público de Mercado',body:data.message});
  assert.equal(storage.sql.exec('SELECT * FROM devices').toArray().length,1);
  assert.equal(storage.sql.exec('SELECT message FROM alerts').toArray()[0].message,null);
  const r=await request(env,outcome,'POST',{id:data.id},{Origin:url});
  assert.deepEqual(await r.json(),{accepted:1,pending:0,failed:2});
  await broadcast(env,data);
  await hub.alarm();
  assert.equal(calls.length,2);
});

test('un fallo temporal se reintenta sin repetir los destinos ya aceptados',async t=>{
  const {env,storage,hub,calls,responses}=await pushEnv(t);
  for (const device of [registration(),registration('b')]) await request(env,enroll,'POST',device);
  responses.push(new Response(null,{status:503}));
  const data=notice();
  await broadcast(env,data);
  await hub.alarm();
  assert.equal(calls.length,2);
  assert.equal(storage.sql.exec('SELECT attempts FROM deliveries').toArray()[0].attempts,1);
  storage.sql.exec('UPDATE deliveries SET due=0');
  await new PushHub({storage},env).alarm();
  assert.equal(calls.length,3);
  assert.equal(calls[0].path,calls[2].path);
  assert.deepEqual(await (await broadcast(env,data)).json(),{accepted:2,pending:0,failed:0});
});
