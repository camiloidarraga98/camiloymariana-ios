# Camilo y Mariana · iPhone y web

La app de iPhone y el sitio **https://camiloymariana.co** comparten este repositorio. El código es público y la distribución de iPhone sigue limitada a TestFlight interno.

- **iPhone:** `App/`, `Sources/`, `Tests/` y `CamiloMariana.xcodeproj` permanecen en la raíz.
- **Web y API compartida:** [`web/`](web/) contiene la fuente de Sites, la identidad visual y las pruebas locales. Empieza por [web/README.md](web/README.md).
- **Procedencia web:** copia de Sites versión 7, commit `4b56d55e9af7fe31067f7871dd8cbb6c19899c87`, importada desde `camiloymariana-web` commit `680949437b8e34f903b216aed9f3522d3ec079c7`. [web/SOURCE_SITE.json](web/SOURCE_SITE.json) conserva los datos del sitio.
- La web se aloja en Cloudflare Workers. Workers Builds despliega la rama `web/cloudflare-ensayo`. Los workflows de distribución de iOS son manuales.

Para trabajar con la web desde Codex Cloud, selecciona este repositorio y usa `web/` como directorio de trabajo. Ejecuta las pruebas con la base local y conserva el contrato que consume iPhone.

## Proyecto iPhone

MVP privado nativo en SwiftUI para iPhone (iOS 17 o posterior). Abre **CamiloMariana.xcodeproj**, no Package.swift, para ejecutar la app. El paquete Swift contiene el núcleo y sus pruebas; por sí solo no es una app de iPhone.

La app tiene dos pestañas, **Mercado** y **Compras**. El engranaje de **Configuración** está en ambas. El sitio publicado se mantiene en la rama de Cloudflare.

### Configuración compartida y avisos

- **Tiendas** permite añadir, renombrar o quitar opciones para Nueva compra. «Otra tienda» sigue disponible. El nombre de los carritos iniciados y las compras guardadas se conserva.
- **Historial de compras** permite borrar una compra confirmada y recuperarla de la papelera. Se excluye de las estadísticas. El registro sigue en la API de Mercado y los clientes antiguos pueden verlo. Así siguen funcionando las relaciones con En casa, Se acabó y Deshacer.
- **Avisos de Mercado** permite suscribirse en este iPhone y abrir el panel de envío de la web. Cualquier visitante puede enviar un mensaje a los suscriptores. El usuario decide si quiere recibirlos. Los avisos locales de Carulla se gestionan por separado.
- Las opciones y la papelera se consultan en /api/configuracion del dominio público. Un aviso de cambio por WebSocket solicita una nueva lectura. Las escrituras usan la revisión vigente y rechazan ediciones simultáneas incompatibles. Los dispositivos no crean perfiles de compra.

Para una beta con avisos se debe habilitar Push Notifications en el identificador de Mercado, incluir el permiso de APNs de producción en el perfil firmado y configurar los secretos de APNs en el Worker de la web. El registro y la baja usan /api/avisos/registro. En el dispositivo solo se guarda la preferencia y una clave de instalación aleatoria, en un archivo protegido excluido de copias de seguridad. La beta 7 y los simuladores no registran dispositivos para estos avisos. No guardes claves de Apple ni tokens de dispositivo en GitHub.

Para verificar en un iPhone físico, instala la nueva compilación interna, activa los avisos en Configuración y comprueba que indique que el iPhone está suscrito. Una notificación real desde el panel llega a todos los suscriptores y exige autorización de envío. Verifica también la baja y que se mantengan los recordatorios de Carulla.

## Preparación de TestFlight · 9 de diciembre

Identidad independiente: **co.camiloymariana.mercado.private**, equipo verificado **AYHVYN8BJF**, ficha de App Store Connect **6844799990**. El último estado confirmado de distribución es la beta **0.1.0 (2)**, subida y disponible en TestFlight interno para el grupo **Tester**. La autorización de esa única subida ya se consumió y su llave temporal se revocó. No lanzar otra subida sin una autorización nueva.

Esta incorporación de la web no modifica el proyecto, la versión, la firma ni los workflows de iOS. El HEAD de `main` anterior a la incorporación era `d1af2a70625c72b36b4270c7e1c2411567ce8530`; este dato no prueba qué commit generó la beta. Verificar las evidencias del build antes de cualquier distribución posterior. Ya hay icono, manifiesto de privacidad, esquema **CamiloMariana TestFlight** y configuración Release separada de Debug.

Los documentos de [Distribution/](Distribution/) y [Validation/](Validation/) conservan la preparación y las comprobaciones originales; sus menciones de subida pendiente describen aquella copia y no el estado confirmado de TestFlight. Antes de distribuir, verificar en Apple la versión procesada, el nuevo número de build y los requisitos vigentes de Xcode/SDK. El despliegue mínimo de la app permanece en iOS 17.

## Beta 0.1.0 (3) en GitHub Actions

La rama `release/duo-beta-3` utiliza el Mac [estándar para repositorios públicos](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) con la etiqueta `xcode-27`. Las dos ejecuciones se inician manualmente por el propietario. Los registros de Actions son públicos. Los flujos de esta beta no publican IPA, archivos de diagnóstico ni capturas del simulador.

1. Ejecuta `ios-private-checks.yml` para comprobar el SDK de iOS 27.1 o posterior, las herramientas, el núcleo Swift, la compilación Release sin firma y las pruebas de interfaz con datos Demo. Comprueba que el trabajo de iOS haya terminado con éxito.
2. Para la entrega autorizada, restringe el entorno `cm-testflight-internal` a esta rama y protege el acceso con revisión. Los seis nombres de secretos de entorno se describen en [SIGNING.md](Distribution/SIGNING.md). Nunca publiques credenciales en incidencias, comentarios, el árbol de código o los parámetros de ejecución. El antiguo flujo de la beta 2 está restringido a repositorios privados.
3. Comprueba el número libre en Apple y activa `CM_DISTRIBUTION_ENABLED` solo para la entrega. `testflight-internal-manual.yml` valida el identificador de las pruebas del mismo commit antes de firmar. Solo sube a TestFlight interno si se selecciona expresamente la subida. Comprueba el resultado en Apple antes de cualquier nuevo intento.
4. Al terminar, desactiva la distribución, retira los secretos temporales y revoca la clave temporal de carga. Comprueba en TestFlight que la compilación esté disponible para el grupo interno.

## Abrir y probar

1. En un Mac con Xcode 15 o posterior y un simulador iOS 17 o posterior, abre `CamiloMariana.xcodeproj`.
2. Selecciona el esquema **CamiloMariana Demo** y un simulador iPhone. Pulsa Run. No necesita un servidor ni una cuenta para usar el simulador.
3. Para repetir el recorrido de dos clientes sin producción, usa **CamiloMariana Local** y el servidor de prueba descrito en [ACCEPTANCE.md](ACCEPTANCE.md).
4. **CamiloMariana** usa la API pública real. Los botones de edición de este esquema sí cambian el catálogo compartido. Todas las pruebas automatizadas usan mocks o loopback.

La validación original en Linux compiló y probó el núcleo y comprobó estructuralmente la sintaxis SwiftUI, el proyecto y los esquemas. Esos resultados no son una validación visual en simulador. La beta confirmada en TestFlight se generó en un flujo posterior; no atribuir su compilación ni su firma a estas evidencias locales. App Store sigue fuera del alcance autorizado.

Para compilar y ejecutar las pruebas de interfaz en un Mac, usa el script del proyecto.

```sh
bash Tools/check-ios.sh
```

## Interfaz del mercado

La web y la app abren el catálogo con tarjetas ilustradas. Cada tarjeta indica cuántos productos tiene y cuántos están en la lista. Toca una tarjeta para abrir su categoría o usa el botón de filas para recorrer todos los productos. La búsqueda muestra los resultados directamente.

En «Mi lista» los productos se agrupan por categoría. Al marcar una compra se actualiza el progreso sin mover la fila mientras está activo el filtro Todos. En la web de escritorio, el panel lateral permite marcar las cinco selecciones más recientes desde el catálogo. En iPhone, el botón de canasta lleva a la lista completa. Los importes de Compras son públicos. Los avisos de Carulla siguen en el dispositivo.

## Registrar una compra en el iPhone

En **Compras → Importar de Mi lista** se eligen tienda y productos, incluidos los que ya se marcaron como comprados. También se puede importar la lista privada anterior si aún existe en el dispositivo. Al finalizar se guarda la fecha y hora actual o una anterior elegida por el usuario.

El lector de **Mi lista** marca productos del listado compartido. El lector de **Compras** actúa sobre el carrito público. Cada código identifica una referencia de un producto, con marca y presentación opcionales. El permiso de cámara se solicita al abrir el lector y se ofrece entrada manual. Los códigos, las marcas y el historial se comparten a través de `/api/purchases`. Consulta la [guía de compras y códigos](Validation/COMPRAS.md).

## Catálogo compartido

La app y la web usan el mismo dominio `https://camiloymariana.co`, sin login:

| Acción | Petición |
| --- | --- |
| Leer | `GET /api/catalog` |
| Añadir | `POST /api/catalog/products`, JSON `{"name":"…","category":"clave del servidor"}` |
| Quitar del catálogo | `DELETE /api/catalog/products/{id}` |
| Deshacer | `POST /api/catalog/products/{id}/restore` |

La lectura decodifica `{aisles:[{label,categories:[{key,label,items:[[id,nombre,notaOpcional],…]}]}]}`. Conserva IDs y claves del servidor. El pasillo `Hogar y cuidado` se presenta como `Hogar`. Los dispositivos activos reciben avisos del servidor cuando cambia el catálogo. También se puede actualizar deslizando o volviendo a primer plano.

Después de una escritura confirmada vuelve a leer el catálogo. Si falla la respuesta de una escritura, lee una vez para reconciliar y pide revisar el resultado; no repite automáticamente POST/DELETE. Si se confirmó la escritura y solo falla la lectura posterior, informa que el cambio se guardó. Deshacer del catálogo llama a restore. Una acción nueva sustituye el Deshacer anterior; el aviso también se puede cerrar.

La lectura real de producción se comprobó con el mismo cliente Swift: **118 productos, 14 categorías**, el 8 de diciembre de 2026 a las 23:33 UTC. Fue exclusivamente GET; [Validation/live-read.json](Validation/live-read.json) guarda el resultado. El servicio estaba entregando JSON en esa comprobación. No se probaron escrituras en producción ni se modificaron el sitio o su base pública.

## Mi lista y Demo

La web y la app de esta rama comparten «Mi lista» en Cloudflare D1. Cualquier visitante puede ver y editar los productos seleccionados, sus cantidades (1–99), las notas de esta compra y la marca de comprado. Cada entrada conserva una copia del nombre, nota y categoría incluso si se oculta del catálogo. Las nuevas compras se sincronizan en la misma base. Quien visite la web puede modificar el carrito y ver el historial, incluidos notas, tienda, fecha e importe. Los avisos de Carulla se quedan en el iPhone.

En primer plano, ambos clientes reciben cambios por `wss://camiloymariana.co/api/live`. La lista indica «En vivo» al conectarse. Al recuperar la conexión se leen los datos actuales. Los cambios individuales usan `PATCH /api/list`, que permite modificar campos distintos simultáneamente. Las acciones en bloque usan `PUT` con la revisión que tenía el dispositivo. [Contrato de la lista](web/README.md#datos-y-contrato-compartido)

Quienes tenían una lista local pueden incorporarla desde su dispositivo. El usuario decide si comparte esos productos. El modo Demo usa una lista local separada y un catálogo de ejemplo en memoria. El esquema Local usa un servidor en localhost durante el desarrollo.

## Pruebas cloud

Con Swift 6.0.3 instalado:

```sh
swift test --jobs 2
swift run catalog-read-check
python3 Tools/check_local_api.py
```

El segundo comando solo comprueba el fixture local. La opción explícita `swift run catalog-read-check --live-get` hace una lectura GET real y nunca llama a mutaciones.

Para la estructura del proyecto (dependencia solo de validación):

```sh
python3 -m pip install --target .tooling/python openstep-parser==2.0.3
python3 Tools/validate_project.py
```

Las pruebas Swift cubren catálogo, cambios de lista, compras compartidas y recordatorios. Consulta [Validation/RESULTS.md](Validation/RESULTS.md) para las evidencias iniciales. El adaptador `LinuxObservationCompatibility.swift` resuelve un símbolo ausente del runtime Linux de Swift 6.0.3. El problema está documentado [en Swift](https://github.com/swiftlang/swift/pull/77890).

## Mac, dispositivo y distribución

El simulador y el SDK de iOS requieren Xcode en un Mac; el paso pendiente está automatizado en `Tools/check-ios.sh`. Para instalar en un iPhone físico hay que configurar una cuenta y un equipo de firma en Xcode. Apple permite pruebas personales con Personal Team y exige renovar periódicamente esa instalación. Consulta la [guía de ejecución de Apple](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) y las [opciones de cuenta](https://developer.apple.com/help/account/basics/about-your-developer-account).

La identidad `co.camiloymariana.mercado.private` y la ficha de Camilo y Mariana son independientes de JAC App. Este repositorio no contiene certificados ni credenciales. La autorización anterior de una sola subida interna está consumida; no realizar otra distribución ni publicación en App Store como parte del trabajo web.

## Archivos

- `App/`: interfaz SwiftUI y configuración iOS.
- `Sources/MercadoCore/`: modelos del contrato, API, estado observable y lista compartida.
- `Tests/MercadoCoreTests/`: lógica, mocks y aceptación compartida.
- `UITests/`: recorridos de interfaz preparados para el simulador, pendientes de ejecución.
- `Tools/`: servidor local, web de prueba, lectores y comprobaciones.
- `Validation/`: resultados reproducibles de cloud.

El proyecto no tiene dependencias de terceros en tiempo de ejecución. La carpeta `.tooling` del entorno contiene herramientas de validación y se excluye del ZIP, junto con `.build`.
