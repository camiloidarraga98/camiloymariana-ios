#!/usr/bin/env python3
"""Disposable, loopback-only shared catalog. No production network calls or files are changed."""
import argparse
import copy
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote, urlsplit

FIXTURE = Path(__file__).resolve().parents[1] / "Sources/MercadoCore/Resources/demo-catalog.json"

HTML = r"""<!doctype html><html lang="es"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>C&M · Banco de prueba local</title><style>
body{font:16px system-ui;background:#f6f4ef;color:#1c293c;max-width:720px;margin:32px auto;padding:20px}h1,h2{font-family:Georgia}button,input,select{font:inherit;padding:10px;margin:4px;border:1px solid #b39a68;border-radius:8px;background:white;color:#1c293c}h2{color:#5b6a41}.row{display:flex;justify-content:space-between;align-items:center;border-bottom:1px solid #ddd;padding:8px}small{color:#5e6367}#status{min-height:30px}form{padding:16px;border:1px solid #b39a68;border-radius:12px}
</style><h1>Camilo y Mariana</h1><p>Banco de prueba local · datos descartables. No usa producción.</p>
<form id="add"><input id="name" required maxlength="80" placeholder="Nombre del producto"><select id="category" aria-label="Categoría"></select><button>Añadir</button></form>
<p><button id="refresh">Actualizar catálogo</button><button id="undo" disabled>Deshacer</button></p><p id="status" role="status"></p><main id="catalog"></main>
<script>
const $=id=>document.getElementById(id);let lastHidden=null;
async function api(path,method='GET',body){const r=await fetch(path,{method,headers:{'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});if(!r.ok)throw Error('Respuesta '+r.status);return r.status===204?null:r.json()}
async function refresh(){const data=await api('/api/catalog');const selected=$('category').value;$('category').replaceChildren();$('catalog').replaceChildren();for(const aisle of data.aisles){const h=document.createElement('h2');h.textContent=aisle.label;$('catalog').append(h);for(const cat of aisle.categories){const o=document.createElement('option');o.value=cat.key;o.textContent=aisle.label+' · '+cat.label;$('category').append(o);const title=document.createElement('h3');title.textContent=cat.label;$('catalog').append(title);for(const [id,name,note] of cat.items){const row=document.createElement('div');row.className='row';const label=document.createElement('span');label.textContent=name+' ';const meta=document.createElement('small');meta.textContent='ID '+id+' · categoría '+cat.key;label.append(meta);const details=document.createElement('details');const summary=document.createElement('summary');summary.textContent='···';const button=document.createElement('button');button.textContent='Quitar del catálogo';button.onclick=()=>run(async()=>{await api('/api/catalog/products/'+encodeURIComponent(id),'DELETE');lastHidden=id;$('undo').disabled=false;await refresh();$('status').textContent=name+' oculto'});details.append(summary,button);row.append(label,details);$('catalog').append(row)}}}if([...$('category').options].some(o=>o.value===selected))$('category').value=selected}
async function run(action){try{await action()}catch(e){$('status').textContent=e.message}}
$('add').onsubmit=e=>{e.preventDefault();run(async()=>{await api('/api/catalog/products','POST',{name:$('name').value,category:$('category').value});$('name').value='';await refresh();$('status').textContent='Producto añadido'})};$('refresh').onclick=()=>run(refresh);$('undo').onclick=()=>run(async()=>{await api('/api/catalog/products/'+encodeURIComponent(lastHidden)+'/restore','POST');lastHidden=null;$('undo').disabled=true;await refresh();$('status').textContent='Producto restaurado con el mismo ID y categoría'});run(refresh);
</script></html>"""

class CatalogState:
    def __init__(self):
        self.catalog = json.loads(FIXTURE.read_text())
        self.hidden = {}
        self.next_id = 1
        self.lock = threading.Lock()

    def category(self, key):
        for aisle in self.catalog["aisles"]:
            for cat in aisle["categories"]:
                if cat["key"] == key:
                    return cat
        raise ValueError("Categoría desconocida")

class Handler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        # Paths and methods only; no request bodies or user data in the log.
        pass

    def reply(self, status, value=None, mime="application/json"):
        body = (value.encode() if isinstance(value, str) and mime == "text/html" else
                json.dumps(value, ensure_ascii=False).encode() if value is not None else b"")
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)
        self.close_connection = True

    def do_GET(self):
        path = urlsplit(self.path).path
        if path == "/":
            return self.reply(200, HTML, "text/html")
        if path != "/api/catalog":
            return self.reply(404, {"error": "Ruta desconocida"})
        with self.server.state.lock:
            self.reply(200, copy.deepcopy(self.server.state.catalog))

    def do_POST(self):
        path = urlsplit(self.path).path
        state = self.server.state
        try:
            with state.lock:
                if path == "/api/catalog/products":
                    length = int(self.headers.get("Content-Length", "0"))
                    if not 0 < length <= 2048:
                        return self.reply(400, {"error": "Cuerpo inválido"})
                    data = json.loads(self.rfile.read(length))
                    name, key = data.get("name"), data.get("category")
                    if not isinstance(name, str) or not 1 <= len(name.strip()) <= 80:
                        return self.reply(400, {"error": "Nombre inválido"})
                    category = state.category(key)
                    product = ["local-" + str(state.next_id), name.strip()]
                    state.next_id += 1
                    category["items"].append(product)
                    return self.reply(201, {"id": product[0]})
                parts = path.strip("/").split("/")
                if len(parts) == 5 and parts[:3] == ["api", "catalog", "products"] and parts[-1] == "restore":
                    product_id = unquote(parts[3])
                    if product_id not in state.hidden:
                        return self.reply(404, {"error": "Producto no oculto"})
                    product, key, index = state.hidden.pop(product_id)
                    state.category(key)["items"].insert(index, product)
                    return self.reply(204)
                self.reply(404, {"error": "Ruta desconocida"})
        except (ValueError, TypeError, AttributeError):
            self.reply(400, {"error": "Solicitud inválida"})

    def do_DELETE(self):
        parts = urlsplit(self.path).path.strip("/").split("/")
        if len(parts) != 4 or parts[:3] != ["api", "catalog", "products"]:
            return self.reply(404, {"error": "Ruta desconocida"})
        product_id = unquote(parts[3])
        state = self.server.state
        with state.lock:
            for aisle in state.catalog["aisles"]:
                for category in aisle["categories"]:
                    for index, product in enumerate(category["items"]):
                        if product[0] == product_id:
                            state.hidden[product_id] = (category["items"].pop(index), category["key"], index)
                            return self.reply(204)
            self.reply(404, {"error": "Producto desconocido"})

def make_server(port=8765):
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    server.state = CatalogState()
    return server

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8765)
    server = make_server(parser.parse_args().port)
    print(f"Catálogo de prueba local: http://localhost:{server.server_port} (Ctrl+C para descartar)", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
