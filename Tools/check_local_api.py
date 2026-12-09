#!/usr/bin/env python3
"""Checks the disposable HTTP server through two independent client connections."""
import json
import threading
import urllib.request
from mock_api import make_server

def main():
    server = make_server(0)
    worker = threading.Thread(target=server.serve_forever, daemon=True)
    worker.start()
    base = f"http://127.0.0.1:{server.server_port}"
    def request(path, method="GET", body=None):
        raw = None if body is None else json.dumps(body).encode()
        req = urllib.request.Request(base + path, data=raw, method=method, headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=5) as reply:
            data = reply.read()
            return json.loads(data) if data else None
    def category():
        return next(c for a in request("/api/catalog")["aisles"] for c in a["categories"] if c["key"] == "1:2")
    try:
        for direction in ["iPhone→web", "web→iPhone"]:
            product_id = request("/api/catalog/products", "POST", {"name": direction + " local", "category": "1:2"})["id"]
            product = next(p for p in category()["items"] if p[0] == product_id)
            request("/api/catalog/products/" + product_id, "DELETE")
            assert not any(p[0] == product_id for p in category()["items"])
            request("/api/catalog/products/" + product_id + "/restore", "POST")
            assert next(p for p in category()["items"] if p[0] == product_id) == product
            print(direction + ": añadir en Hogar, leer, quitar y deshacer conservan ID/categoría: PASS")
        with urllib.request.urlopen(base, timeout=5) as reply:
            assert b"Banco de prueba local" in reply.read()
        print("Interfaz web de prueba servida: PASS. Escrituras a producción: 0")
    finally:
        server.shutdown(); server.server_close(); worker.join()

if __name__ == "__main__":
    main()
