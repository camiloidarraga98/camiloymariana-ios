import assert from 'node:assert/strict';
import {test} from 'node:test';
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
