# Camilo y Mariana · sitio web

Fuente del sitio **https://camiloymariana.co** dentro de `web/` en el mismo repositorio público que la app SwiftUI de iPhone. El proyecto iOS permanece en la raíz; consulta el [README principal](../README.md). Las rutas de este documento son relativas a `web/`. La copia inicial procede del repositorio gestionado de Sites, commit `4b56d55e9af7fe31067f7871dd8cbb6c19899c87`, asociado a la versión publicada 7. `SOURCE_SITE.json` conserva la procedencia.

## Archivos

- `dist/index.html`, `styles.css`, `mercado-edicion.js`, `compras.js`, `mercado.js` y `en-vivo.js` forman la interfaz web actual.
- `dist/productos.js`: catálogo base incluido en la fuente. No es una exportación del estado actual de la base pública.
- `dist/identidad/` e `IDENTIDAD.md`: monograma y diseño aprobado.
- `dist/identidad/mercado.webp` y `categorias.webp` contienen las ilustraciones de la cabecera y del catálogo. La cuadrícula de 4 × 4 sigue el orden de las claves 0:0 a 0:7 y 1:0 a 1:5. Las últimas dos posiciones son la canasta y la lista. El Worker las entrega desde el propio dominio.
- `worker/index.mjs`: API y entrega de archivos mediante Cloudflare Worker.
- `worker/build.mjs`: genera `dist/server/index.js` con API, catálogo base y archivos estáticos.
- `worker/local-db.mjs`, `worker/local-market.mjs`, `preview.mjs` y `test.mjs`: ejecución y pruebas locales con una base en memoria.
- `drizzle/0000_shared_catalog.sql`: definición de la tabla; no ejecutar como una reinicialización de producción.
- `.openai/hosting.json`: identidad de Sites y binding D1 existente.

## Desarrollo local

Usa Node.js 24 con `node:sqlite`. La dependencia de desarrollo `ws` sirve las conexiones WebSocket del servidor local.

Desde la raíz del repositorio:

```sh
cd web
npm ci
node worker/build.mjs
node --test worker/test.mjs
npm run dev
```

El preview usa el puerto indicado al iniciarse y una base local en memoria. Las pruebas llaman al Worker directamente con una DB simulada/local; el dominio que figura en sus Request es una URL del objeto de prueba, no una petición de red a producción.

## Mercado y Compras

La web tiene las mismas dos pestañas que la beta 7 del iPhone. **Mercado** muestra Pendientes y En casa, con búsqueda, categorías, filtros por pasillo y edición del catálogo. **Compras** permite elegir la tienda, cambiar cantidades, revisar los marcados, finalizar y consultar el historial, las marcas y el consumo. Solo finalizar pasa los productos marcados a En casa. Se acabó devuelve un producto a Pendientes y permite deshacer.

El navegador usa `/v1/household` en su mismo origen. El binding de servicio `MERCADO` reenvía exclusivamente esta ruta al Worker público `camiloymariana-hogar`, el mismo que usa iPhone. Las consultas GET llevan la revisión con `If-None-Match` y esperan cambios con `Prefer: wait=8`. Los cambios se envían por POST con revisión. Si otra persona cambia el carrito durante la confirmación, hay que revisarlo de nuevo. No se crean inventarios locales ni se reenvían cookies o credenciales. El acceso es público, incluidos los importes de compra.

El servidor de desarrollo usa una simulación en memoria del binding, aislada de Cloudflare. Reiniciar el proceso la vacía. El Worker publicado requiere el binding real y no usa la simulación.

## Configuración

El engranaje abre [Configuración](https://camiloymariana.co/#configuracion) desde cualquiera de las dos pestañas. El menú es público. Las tiendas y la papelera son compartidas. Recibir avisos es opcional en cada iPhone.

- **Tiendas** permite añadir, renombrar y quitar hasta 40 sugerencias. Se mantiene «Otra tienda». Los cambios solo afectan a la próxima selección, sin reescribir el carrito ni las compras finalizadas.
- **Historial de compras** permite enviar una compra finalizada a la papelera y recuperarla. Es un borrado reversible. El historial y las estadísticas excluyen las compras borradas. El registro original sigue en el servicio de Mercado y es visible en su API pública y en clientes antiguos. Se conservan las relaciones con «En casa», los informes de consumo y Deshacer.
- **Avisos** permite redactar, previsualizar y confirmar un mensaje para los iPhone suscritos. El panel funciona como vista previa si Apple no está configurado. El contenido de los avisos puede aparecer en la pantalla bloqueada.

El archivo `worker/settings.mjs` gestiona `GET` y `POST /api/configuracion`. La sala pública de `LIVE` almacena la revisión, las tiendas y solo los identificadores de las compras enviadas a la papelera. Antes de cambiar la papelera se comprueba la compra por ID en el servicio de Mercado. Un cambio simultáneo devuelve 409 y exige revisar las opciones actuales. El aviso de cambio viaja por el WebSocket existente. Los clientes vuelven a leer los datos del servidor al reconectar.

### Activación de avisos de iPhone

1. Habilita Push Notifications para el identificador de la app de Mercado en Apple Developer. La beta debe incluir el permiso de producción de APNs. Los recordatorios de Carulla son independientes.
2. En el Worker `camiloymariana-mercado-ensayo`, configura como secretos de Cloudflare `APNS_KEY_ID` y `APNS_PRIVATE_KEY` con el ID y el contenido completo de la clave .p8 de producción de APNs. Usa una clave restringida a la app cuando esté disponible. Mantén ambos valores fuera del proyecto y del chat. El Worker fija el equipo, el identificador de Mercado y el servidor de Apple.
3. La nueva versión de iPhone necesita permiso explícito en Configuración → Avisos de Mercado. La beta 7 carece del registro APNs. El panel exige al menos una suscripción. La aceptación de Apple no acredita que iOS mostrara el aviso.

Las rutas de avisos usan un Durable Object SQLite separado, `PUSH`. El registro y la baja usan `POST` y `DELETE /api/avisos/registro`. Se conserva el token del dispositivo y un hash de la clave aleatoria de instalación. La web no recibe esas credenciales. La baja retira los envíos pendientes. Una respuesta de token caducado de Apple retira el destinatario. El estado público indica disponibilidad, existencia de suscriptores y espera.

El panel envía a `POST /api/avisos` con ID único y confirmación. Se admite un aviso cada dos minutos y un máximo de 12 en 24 horas para todo el sitio. Un texto idéntico requiere diez minutos. Una alarma procesa lotes de 16 con reintentos limitados y elimina el texto al terminar. `POST /api/avisos/resultado` solo devuelve recuentos del envío indicado. Las pruebas locales generan una clave efímera y simulan Apple sin enviar avisos reales.

## Catálogo compartido

La web y la app iPhone comparten estas rutas del dominio:

- `GET /api/catalog`: devuelve pasillos, categorías con sus claves e items `[id,nombre,notaOpcional]`.
- `POST /api/catalog/products`: JSON `{name, category}`.
- `DELETE /api/catalog/products/{id}`: ocultar.
- `POST /api/catalog/products/{id}/restore`: restaurar.

## Compatibilidad con versiones anteriores

La D1 vinculada como `DB` conserva los cambios del catálogo en `catalog_changes` y la selección anterior en `shopping_list`. **Compras → Archivo de la web** permite leer esta selección bajo demanda. No se importa al carrito ni se deduce el inventario a partir de ella. Las rutas de lista y compras D1 siguen disponibles para clientes anteriores.

- `GET /api/list` devuelve `{revision,items}`. Cada entrada guarda `id`, `name`, `category` (etiqueta), `note` opcional, `quantity` (1–99) e `isBought`. Una lista nueva comienza en la revisión 0 con cero entradas.
- `PATCH /api/list` recibe `{before,after}` con el producto antes y después de la edición. Para seleccionar se omite `before` y para retirar se omite `after`. El Worker combina cambios en distintos productos o campos. Si alguien ya modificó el mismo campo o intentas retirar un producto que cambió, responde HTTP 409 y el cliente vuelve a leer la lista.
- `PUT /api/list` recibe la revisión leída y la lista editada. Devuelve la revisión guardada. Si otro cliente ya cambió la lista, responde HTTP 409. El cliente vuelve a leer y muestra el cambio antes de permitir otro intento.

### Compras de versiones anteriores

- `GET /api/purchases` entrega `{revision, ledger:{draft,history,references}}`. Las fechas son segundos Unix y las cantidades son enteros de 1 a 99.
- `PUT /api/purchases` recibe `{revision,delta:{draft,history,references}}`. El borrador ausente o nulo indica que no queda un carrito activo. El historial de la petición contiene únicamente recibos nuevos. No se borran ni sustituyen recibos anteriores.
- La migración [0002_purchases.sql](drizzle/0002_purchases.sql) añade un carrito y un historial independientes de la lista y el catálogo. Se aplica de forma idempotente en la primera consulta. D1 guarda los nuevos recibos y modifica el carrito en una misma transacción. La revisión y los UUID evitan sobrescrituras y finales duplicados.
- El canal en vivo avisa con `{"type":"purchases"}`. El cliente vuelve a leer el estado confirmado. Si dos personas editan la misma línea, se muestra el estado actual antes de volver a intentarlo. Una respuesta perdida se comprueba por lectura.

## Actualizaciones en vivo

El navegador usa `/api/live` para recibir los avisos del catálogo y vuelve a pedir `/api/catalog` tras reconectar. El canal `MercadoLive` sigue atendiendo a los clientes anteriores. La sincronización del carrito actual y de las compras usa exclusivamente `/v1/household`.

Una petición HTTPS normal a `/api/live` devuelve el transporte y una referencia de la sala que permite comparar ambos dominios. Para probar cambios inicia el servidor local y abre dos navegadores independientes en la URL del preview. Para incluir el simulador de iOS usa `node worker/preview.mjs --port 8765 --host 127.0.0.1` y el esquema **CamiloMariana Local**.

## Despliegue en Cloudflare

El dominio `camiloymariana.co` y la URL de `workers.dev` sirven el Worker `camiloymariana-mercado-ensayo`. Workers Builds sigue la rama `web/cloudflare-ensayo` de este repositorio con directorio raíz `web/`. El archivo `wrangler.ensayo.jsonc` identifica el Worker, la base D1, el canal `LIVE` y el servicio `MERCADO`. El nombre «ensayo» se conservó al conectar el dominio de producción.

El esquema aditivo de la lista está en [0001_shopping_list.sql](drizzle/0001_shopping_list.sql). Al consultar o guardar la lista por primera vez, el Worker crea la tabla y su fila inicial si hacen falta. Las pruebas de escritura se ejecutan con SQLite en memoria. Después de un despliegue, comprueba con GET que el dominio sirve la página, el catálogo y el mismo estado de `/v1/household` que el Worker de iPhone. Los archivos de Sites documentan el origen de la copia.

El diseño vigente se describe en `IDENTIDAD.md`: azul noche, marfil, latón, oliva para Alimentos y terracota para Hogar, con buscador al entrar y navegación inferior móvil.
