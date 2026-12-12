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
