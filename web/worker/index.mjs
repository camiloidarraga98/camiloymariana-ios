import { staticFiles, baseAisles, listMigration } from './compiled.mjs';

const categoryKeys = new Set();
const baseEntries = new Map();
for (const [i, aisle] of baseAisles.entries()) {
  for (const [j, category] of aisle.categories.entries()) {
    const key = `${i}:${j}`;
    categoryKeys.add(key);
    for (const [id, name] of category.items) baseEntries.set(id, { key, name });
  }
}
const normalized = name => name.normalize('NFD').replace(/\p{M}/gu,'').toLowerCase();
const reply = (body,status=200) => Response.json(body,{status,headers:{'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','X-Mercado-Hosting':'cloudflare-worker'}});
const problem = (error,status) => reply({error},status);

async function readJSON(request, byteLimit) {
  if (request.headers.get('Content-Type')?.split(';')[0].trim().toLowerCase() !== 'application/json') {
    return problem('Envía los datos como JSON.', 415);
  }
  const reader = request.body?.getReader();
  if (!reader) return problem('Solicitud inválida.', 400);
  const decoder = new TextDecoder('utf-8', {fatal: true});
  const fragments = [];
  let bytes = 0;
  try {
    for (;;) {
      const {done, value} = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > byteLimit) {
        await reader.cancel();
        return problem('Solicitud demasiado larga.', 413);
      }
      fragments.push(decoder.decode(value, {stream: true}));
    }
    fragments.push(decoder.decode());
    return JSON.parse(fragments.join(''));
  } catch {
    return problem('Solicitud inválida.', 400);
  } finally {
    reader.releaseLock();
  }
}

function listLabel(value, maxLength) {
  return typeof value === 'string' && value.length <= maxLength && value.trim().length > 0;
}

function listEntryIsValid(item) {
  return typeof item?.id === 'string' && /^[a-zA-Z0-9_-]{1,80}$/.test(item.id)
    && listLabel(item.name, 128) && listLabel(item.category, 128)
    && (item.note == null || (typeof item.note === 'string' && item.note.length <= 512))
    && Number.isInteger(item.quantity) && item.quantity >= 1 && item.quantity <= 99
    && typeof item.isBought === 'boolean';
}

async function withListSchema(db, operation) {
  try {
    const result = await operation();
    if (result !== null) return result;
  } catch (error) {
    const missingList = /\bno such table:\s*(?:main\.)?shopping_list(?=$|[\s:])/i;
    if (!missingList.test(error?.message) && !missingList.test(error?.cause?.message)) throw error;
  }
  // Existing installations initially have only the catalog. Both migration statements are
  // idempotent, and D1 batches are atomic if several clients start at the same time.
  await db.batch(listMigration.map(sql => db.prepare(sql)));
  const result = await operation();
  return result ?? problem('La lista compartida no está disponible.', 503);
}

async function readList(db) {
  const row = await db.prepare('SELECT revision, items_json FROM shopping_list WHERE id = 1').first();
  return row ? {revision: row.revision, items: JSON.parse(row.items_json)} : null;
}

function normalizeEntry({id, name, note, category, quantity, isBought}) {
  return {id, name, note: note ?? null, category, quantity, isBought};
}

async function replaceList(db, revision, items) {
  const json = JSON.stringify(items);
  if (new TextEncoder().encode(json).byteLength > 1024 * 1024 - 128) {
    return problem('La lista es demasiado larga.', 413);
  }
  const result = await db.prepare(
    'UPDATE shopping_list SET revision = revision + 1, items_json = ? WHERE id = 1 AND revision = ?'
  ).bind(json, revision).run();
  return result.meta.changes ? reply({revision: revision + 1, items}) : null;
}

const conflict = () => problem('La lista cambió en otro dispositivo. Revisa el cambio y vuelve a intentar.', 409);

// A single-product edit can commute with edits of other products, and with changes
// to a different field of the same product. A removal requires the exact old entry.
function applyEdit(items, before, after) {
  const id = (before ?? after).id;
  const index = items.findIndex(item => item.id === id);
  if (!before) {
    if (index >= 0 || items.length >= 1000) return false;
    items.push(after);
    return true;
  }
  if (index < 0) return false;
  const current = items[index];
  if (current.name !== before.name || current.category !== before.category) return false;
  if (!after) {
    if (Object.keys(before).some(key => before[key] !== current[key])) return false;
    items.splice(index, 1);
    return true;
  }
  for (const key of ['quantity', 'isBought', 'note']) {
    if (before[key] === after[key]) continue;
    if (before[key] !== current[key]) return false;
    current[key] = after[key];
  }
  return true;
}

async function editProduct(request, db) {
  const input = await readJSON(request, 16 * 1024);
  if (input instanceof Response) return input;
  if ((!input?.before && !input?.after) || [input?.before, input?.after].some(item => item != null && !listEntryIsValid(item))) {
    return problem('Cambio de producto inválido.', 400);
  }
  const before = input.before && normalizeEntry(input.before);
  const after = input.after && normalizeEntry(input.after);
  if (before && after && (['id', 'name', 'category'].some(key => before[key] !== after[key])
      || (before.quantity === after.quantity && before.isBought === after.isBought && before.note === after.note))) {
    return problem('Solo puedes modificar la cantidad, la nota y la marca de comprado.', 400);
  }
  return withListSchema(db, async () => {
    for (let attempt = 0; attempt < 4; attempt++) {
      const list = await readList(db);
      if (!list) return null;
      if (!applyEdit(list.items, before, after)) return conflict();
      const saved = await replaceList(db, list.revision, list.items);
      if (saved) return saved;
    }
    return conflict();
  });
}

async function shoppingList(request, env) {
  if (request.method === 'GET') {
    return withListSchema(env.DB, async () => {
      const saved = await readList(env.DB);
      return saved ? reply(saved) : null;
    });
  }
  if (!['PUT', 'PATCH'].includes(request.method)) return problem('Método no admitido.', 405);
  if (env.CATALOG_WRITES_PAUSED === '1') return problem('La lista está en modo de solo lectura por unos minutos.', 503);
  if (request.method === 'PATCH') return editProduct(request, env.DB);

  const input = await readJSON(request, 1024 * 1024);
  if (input instanceof Response) return input;
  if (!Number.isSafeInteger(input?.revision) || input.revision < 0 || input.revision >= Number.MAX_SAFE_INTEGER
      || !Array.isArray(input.items) || input.items.length > 1000
      || !input.items.every(listEntryIsValid)
      || new Set(input.items.map(item => item.id)).size !== input.items.length) {
    return problem('La lista contiene datos inválidos.', 400);
  }
  const items = input.items.map(normalizeEntry);
  // The revision predicate and update run in one SQLite statement, including the first write.
  return withListSchema(env.DB, async () => {
    const result = await replaceList(env.DB, input.revision, items);
    if (result) return result;
    const saved = await env.DB.prepare('SELECT id FROM shopping_list WHERE id = 1').first();
    return saved ? conflict() : null;
  });
}

function decodeImage(base64) {
  if (Uint8Array.fromBase64) return Uint8Array.fromBase64(base64);
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; ++i) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

const market = {
  async fetch(request, env) {
    const { pathname, origin } = new URL(request.url);
    const method = request.method;
    if (!pathname.startsWith('/api/')) {
      if (method !== 'GET' && method !== 'HEAD') return new Response('Method not allowed',{status:405});
      const asset = staticFiles[pathname === '/' ? '/index.html' : pathname];
      if (!asset) return new Response('No encontrado',{status:404});
      const image = asset[0] === 'image/webp';
      const body = method === 'HEAD' ? null : image ? decodeImage(asset[1]) : asset[1];
      return new Response(body, {headers:{
        'Content-Type': asset[0], 'Cache-Control': image ? 'public, max-age=86400' : 'no-cache', 'X-Mercado-Hosting':'cloudflare-worker',
        'X-Content-Type-Options':'nosniff', 'Referrer-Policy':'no-referrer',
        'Content-Security-Policy':`default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self'; connect-src 'self' ${origin.replace(/^http/, 'ws')}; object-src 'none'; base-uri 'none'; form-action 'self'`,
      }});
    }
    if (!env?.DB) return problem('El catálogo compartido no está disponible.',503);
    if (env.CATALOG_WRITES_PAUSED === '1' && (pathname === '/api/catalog' || pathname.startsWith('/api/catalog/')) && !['GET', 'HEAD', 'OPTIONS'].includes(method)) {
      return problem('El catálogo está en modo de solo lectura por unos minutos.', 503);
    }
    const source = request.headers.get('Origin');
    if (method !== 'GET' && source && source !== origin) return problem('Origen no admitido.',403);
    const route = pathname.match(/^\/api\/catalog\/products\/([a-zA-Z0-9_-]{1,80})(\/restore)?$/);
    try {
      if (pathname === '/api/list') return await shoppingList(request, env);
      if (pathname === '/api/catalog' && method === 'GET') {
        const rows = (await env.DB.prepare('SELECT id, category, name, hidden FROM catalog_changes ORDER BY rowid').all()).results ?? [];
        const hidden = new Set(rows.filter(row=>row.hidden).map(row=>row.id));
        const added = rows.filter(row=>!row.hidden && row.name && categoryKeys.has(row.category));
        const aisles = baseAisles.map(({label,categories},i)=>({label,categories:categories.map(({label,items},j)=>{
          const key = `${i}:${j}`;
          return {key,label,items:[...items.filter(([id])=>!hidden.has(id)),...added.filter(row=>row.category===key).map(row=>[row.id,row.name])]};
        })}));
        return reply({aisles});
      }
      if (pathname === '/api/catalog/products' && method === 'POST') {
        const input = await readJSON(request, 1024);
        if (input instanceof Response) return input;
        const name = typeof input?.name === 'string' ? input.name.trim().replace(/\s+/g,' ') : '';
        const cat = input?.category;
        if (!name || name.length>70 || !categoryKeys.has(cat)) return problem('Escribe un nombre de hasta 70 caracteres y elige una categoría.',400);
        const nameKey = normalized(name);
        const base = [...baseEntries].find(([,item])=>item.key===cat && normalized(item.name) === nameKey);
        if (base) {
          const saved = await env.DB.prepare('SELECT hidden FROM catalog_changes WHERE id = ?').bind(base[0]).first();
          if (!saved?.hidden) return problem('Ese producto ya está en esta categoría.',409);
          await env.DB.prepare('DELETE FROM catalog_changes WHERE id = ? AND name IS NULL').bind(base[0]).run();
          return reply({product:{id:base[0],name:base[1].name,category:cat}},200);
        }
        const existing = await env.DB.prepare('SELECT id, hidden FROM catalog_changes WHERE category=? AND name_key=?').bind(cat,nameKey).first();
        if (existing) {
          if (!existing.hidden) return problem('Ese producto ya está en esta categoría.',409);
          await env.DB.prepare('UPDATE catalog_changes SET hidden=0,name=? WHERE id=?').bind(name,existing.id).run();
          return reply({product:{id:existing.id,name,category:cat}},200);
        }
        const id = 'custom-' + crypto.randomUUID();
        const result = await env.DB.prepare('INSERT OR IGNORE INTO catalog_changes (id,category,name,name_key,hidden) SELECT ?,?,?,?,0 WHERE (SELECT count(*) FROM catalog_changes WHERE name IS NOT NULL) < 500').bind(id,cat,name,nameKey).run();
        if (!result.meta?.changes) {
          const duplicate = await env.DB.prepare('SELECT id FROM catalog_changes WHERE category=? AND name_key=?').bind(cat,nameKey).first();
          return duplicate ? problem('Ese producto ya está en esta categoría.',409) : problem('El catálogo alcanzó su límite de productos personalizados.',409);
        }
        return reply({product:{id,name,category:cat}},201);
      }
      if (route && ((method==='DELETE'&&!route[2])||(method==='POST'&&route[2]))) {
        const id=route[1], hide=method==='DELETE';
        if(baseEntries.has(id)) {
          if(hide) await env.DB.prepare('INSERT INTO catalog_changes (id,hidden) VALUES (?,1) ON CONFLICT(id) DO UPDATE SET hidden=1').bind(id).run();
          else await env.DB.prepare('DELETE FROM catalog_changes WHERE id=? AND name IS NULL').bind(id).run();
        } else {
          const item = await env.DB.prepare('UPDATE catalog_changes SET hidden=? WHERE id=? AND name IS NOT NULL').bind(hide?1:0,id).run();
          if (!item.meta?.changes) return problem('Producto no encontrado.',404);
        }
        return reply({ok:true});
      }
      return problem('Ruta no encontrada.',404);
    } catch (error) {
      if (pathname === '/api/list') {
        console.error('Operación de la lista fallida', error?.name);
        return problem('No se pudo guardar o cargar la lista. Intenta de nuevo.', 503);
      }
      console.error('Operación del catálogo fallida', error?.name);
      return problem('No se pudo guardar o cargar el catálogo. Intenta de nuevo.',503);
    }
  }
};

// One hibernating room across both hostnames. Only the Worker can publish.
// D1 remains the authority even if the room is temporarily unavailable.
export class MercadoLive {
  constructor(state) {
    this.state = state;
    state.setWebSocketAutoResponse(new WebSocketRequestResponsePair('ping', 'pong'));
  }

  async fetch(request) {
    if (request.method === 'POST') {
      const message = await request.text();
      for (const socket of this.state.getWebSockets()) {
        try { socket.send(message); }
        catch { /* A peer may have already disconnected during delivery. */ }
      }
      return new Response(null, {status: 204});
    }
    if (request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') {
      return reply({transport: 'websocket', room: this.state.id.toString().slice(0, 12)});
    }
    const [client, server] = Object.values(new WebSocketPair());
    this.state.acceptWebSocket(server);
    server.send('{"type":"ready"}');
    return new Response(null, {status: 101, webSocket: client});
  }

  webSocketMessage(socket) {
    socket.close(1008, 'Usa la API para editar');
  }
}

async function publish(env, path, response) {
  const message = path === '/api/list'
    ? {type: 'list', list: await response.json()}
    : {type: 'catalog'};
  const result = await env.LIVE.getByName('mercado').fetch('https://live.internal/notify', {
    method: 'POST', body: JSON.stringify(message),
  });
  if (!result.ok) throw new Error('Aviso rechazado');
}

export default {
  async fetch(request, env, context) {
    const {pathname, origin} = new URL(request.url);
    if (pathname === '/api/live') {
      if (request.method !== 'GET') return problem('Método no admitido.', 405);
      const source = request.headers.get('Origin');
      if (source && source !== origin) return problem('Origen no admitido.', 403);
      if (!env.LIVE) return problem('Canal en vivo no disponible.', 503);
      return env.LIVE.getByName('mercado').fetch(request);
    }
    const response = await market.fetch(request, env);
    if (env.LIVE && response.ok && ['POST', 'PUT', 'PATCH', 'DELETE'].includes(request.method)) {
      const delivery = publish(env, pathname, response.clone()).catch(() => {
        console.error('Falló el aviso de mercado en vivo.');
      });
      if (context) context.waitUntil(delivery);
      else await delivery;
    }
    return response;
  }
};
