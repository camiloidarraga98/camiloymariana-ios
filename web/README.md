# Camilo y Mariana · sitio web

Fuente del sitio **https://camiloymariana.co** dentro de `web/` en el mismo repositorio privado que la app SwiftUI de iPhone. El proyecto iOS permanece en la raíz; consulta el [README principal](../README.md). Las rutas de este documento son relativas a `web/`. La copia inicial procede del repositorio gestionado de Sites, commit `4b56d55e9af7fe31067f7871dd8cbb6c19899c87`, asociado a la versión publicada 7. `SOURCE_SITE.json` conserva la procedencia.

## Archivos

- `dist/index.html`, `styles.css`, `mercado.js` y `mercado-edicion.js`: interfaz web.
- `dist/productos.js`: catálogo base incluido en la fuente. No es una exportación del estado actual de la base pública.
- `dist/identidad/` e `IDENTIDAD.md`: monograma y diseño aprobado.
- `worker/index.mjs`: API y entrega de archivos mediante Cloudflare Worker.
- `worker/build.mjs`: genera `dist/server/index.js` con API, catálogo base y archivos estáticos.
- `worker/local-db.mjs`, `preview.mjs` y `test.mjs`: ejecución y pruebas locales con una base en memoria.
- `drizzle/0000_shared_catalog.sql`: definición de la tabla; no ejecutar como una reinicialización de producción.
- `.openai/hosting.json`: identidad de Sites y binding D1 existente.

## Desarrollo local

Usa Node.js con `node:sqlite` disponible. No se requieren paquetes de terceros.

Desde la raíz del repositorio:

```sh
cd web
node worker/build.mjs
node --test worker/test.mjs
npm run dev
```

El preview usa el puerto indicado al iniciarse y una base local en memoria. Las pruebas llaman al Worker directamente con una DB simulada/local; el dominio que figura en sus Request es una URL del objeto de prueba, no una petición de red a producción.

## Datos y contrato compartido

La web y la app iPhone comparten estas rutas del dominio:

- `GET /api/catalog`: devuelve pasillos, categorías con sus claves e items `[id,nombre,notaOpcional]`.
- `POST /api/catalog/products`: JSON `{name, category}`.
- `DELETE /api/catalog/products/{id}`: ocultar.
- `POST /api/catalog/products/{id}/restore`: restaurar.

El catálogo es público y editable sin contraseña por decisión del usuario. Mi lista y comprado/pendiente permanecen en el navegador. Conservar la clave local existente y la compatibilidad de claves/IDs con iPhone.

La producción usa el binding D1 `DB`, tabla `catalog_changes`. No se copió ninguna fila de esa base a este repositorio. Preservar sus datos y el catálogo de cambios al publicar. Para probar escrituras, usar exclusivamente la DB local.

## Ensayo en Cloudflare Workers

La rama `web/cloudflare-ensayo` incluye el cambio del buscador y una configuración para el Worker de prueba `camiloymariana-mercado-ensayo`. El destino es su dirección de `workers.dev`. El Worker sirve tanto el HTML como la API desde `dist/server/index.js`.

La fuente de partida es la versión 7 de Sites identificada en [SOURCE_SITE.json](SOURCE_SITE.json). El propietario confirmó dos lecturas completas de `catalog_changes` con cero filas el 9 de diciembre de 2026. Para reproducir ese estado basta el [esquema SQL](drizzle/0000_shared_catalog.sql) sobre una D1 nueva. El catálogo base ya viene incluido en el Worker.

**Preparar el esquema de ensayo.** El binding `DB` de [wrangler.ensayo.jsonc](wrangler.ensayo.jsonc) contiene el UUID facilitado para `camiloymariana-mercado-ensayo`. En Cloudflare, abrir esa D1, comprobar que el Database ID coincide y ejecutar el [esquema SQL](drizzle/0000_shared_catalog.sql) desde la pestaña **Console**. Ejecutar después `SELECT COUNT(*) AS cambios FROM catalog_changes;`. Para el ensayo inicial, el resultado esperado es cero.

**Conectar el repositorio privado.** En Workers Builds, seleccionar este repositorio, la rama `web/cloudflare-ensayo`, el directorio raíz `web/` y el nombre de Worker `camiloymariana-mercado-ensayo`. Comprobar primero los límites del plan. Como comprobación de build usar `node worker/build.mjs && node --test worker/test.mjs`. Para el despliegue de ensayo usar `npx wrangler@4.172.1 deploy --config wrangler.ensayo.jsonc`. Esta configuración se selecciona explícitamente y solo declara el destino `workers.dev`. Esa URL es pública y sus escrituras usan la D1 de ensayo.

**Disparar el primer build.** Si el asistente inicial de Workers toma `main`, impedir que ese build publique y fijar `web/cloudflare-ensayo` en **Settings → Builds → Production branch**. Los nuevos commits de esa rama disparan el build de ensayo; reintentar un build de `main` no cambia su rama.

**Verificar.** En la URL devuelta por Cloudflare, comprobar el texto «Buscar producto, p. ej. limón», que la búsqueda de `limon` encuentra «Limón» y que `GET /api/catalog` coincide con el catálogo esperado (IDs, claves de categoría, notas y orden). Usar la base local en memoria para las pruebas de escritura.

**Antes de conectar el dominio.** Reconfirmar el commit vigente de Sites y las filas de producción justo antes del corte. Coordinar las escrituras durante el traspaso para recoger los últimos cambios. Si aparecen filas, conservarlas todas, incluidas las ocultas, y validar la copia antes de dirigir tráfico a Cloudflare. Mantener Sites disponible para poder volver atrás y reconciliar cualquier escritura recibida después del cambio. El registro del dominio puede seguir en GoDaddy.

## Publicación en Sites

El sitio continúa alojado en Sites, con el Project ID de `.openai/hosting.json` y el dominio/SSL actuales. Este repositorio no cambia el alojamiento y **un push a GitHub no publica el sitio**. No hay un workflow de despliegue automático.

Para publicar cambios solicitados:

1. Leer la habilidad actual de Sites y consultar el Site existente.
2. Obtener un checkout actualizado de su repositorio gestionado usando la credencial temporal y el helper oficial de Sites.
3. Comparar la procedencia de esta copia con el HEAD actual de Sites e incorporar allí únicamente los cambios revisados desde `web/` en GitHub. El contenido de `web/` corresponde a la raíz del checkout gestionado de Sites; no añadir la carpeta contenedora ni los archivos iOS a ese checkout. Son repositorios distintos; no sobrescribir cambios de Sites ni forzar historiales.
4. Conservar el Project ID y el binding `DB`, construir el Worker y comprobarlo con la base local.
5. Guardar/publicar mediante Sites y verificar el despliegue. Conservar la audiencia pública, dominio y SSL.
6. Registrar después la procedencia de la nueva versión y mantener la copia GitHub coherente.

No guardar tokens, credenciales de publicación, `.env`, bases locales ni archivos de firma. La credencial usada para leer la fuente de Sites no está incluida. No ejecutar pruebas destructivas sobre el catálogo público ni cambiar el contrato compartido por una modificación visual.

El diseño vigente se describe en `IDENTIDAD.md`: azul noche, marfil, latón, oliva para Alimentos y terracota para Hogar, con buscador al entrar y navegación inferior móvil.
