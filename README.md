# Camilo y Mariana · iPhone

MVP privado nativo en SwiftUI para iPhone (iOS 17 o posterior). Abre **CamiloMariana.xcodeproj**, no Package.swift, para ejecutar la app. El paquete Swift contiene el núcleo y sus pruebas; por sí solo no es una app de iPhone.

Incluye Catálogo / Mi lista, buscador visible al entrar, pasillos Alimentos / Hogar, selección local de productos, cantidades, comprados, edición por categoría mediante Añadir, menú discreto ··· → Quitar del catálogo y Deshacer. Usa azul noche `#1c293c`, marfil `#f6f4ef`, latón `#b39a68`, oliva `#5b6a41` y terracota `#9b533d`, con títulos de estilo clásico y controles nativos accesibles.

## Preparación de TestFlight · 9 de diciembre

Se preparó una identidad independiente para **co.camiloymariana.mercado.private**, equipo verificado **AYHVYN8BJF**, versión **0.1.0 (1)**. Ya hay icono, manifiesto de privacidad, esquema **CamiloMariana TestFlight** y configuración Release separada de Debug. El repositorio privado autorizado es `camiloidarraga98/camiloymariana-ios`. Ya hay workflows manuales sin firma y de distribución interna; no se ha ejecutado CI, generado un archivo firmado ni subido una beta.

Consulta [Distribution/TESTFLIGHT.md](Distribution/TESTFLIGHT.md) para las evidencias, bloqueos y continuación exacta. Para una subida actual, Apple requiere Xcode 26+ y SDK iOS 26+; el despliegue mínimo de la app permanece en iOS 17.

## CI privado manual

`.github/workflows/ios-private-checks.yml` compila y prueba en un runner macOS sin firma cuando se lance manualmente con cupo incluido comprobado. Subir un commit no inicia ningún job. El segundo workflow, `testflight-internal-manual.yml`, permanece deshabilitado hasta configurar expresamente la distribución y sus secretos del entorno; la subida a Apple está desactivada por defecto.

Consulta [Distribution/PRIVATE-CI.md](Distribution/PRIVATE-CI.md) para verificar cupo y [Distribution/SIGNING.md](Distribution/SIGNING.md) para permisos y firma. No se necesita un Mac personal para el workflow de GitHub. El alta inicial de Xcode Cloud sigue condicionada a lo que Apple permita para el nuevo producto.

## Abrir y probar

1. En un Mac con Xcode 15 o posterior y un simulador iOS 17 o posterior, abre `CamiloMariana.xcodeproj`.
2. Selecciona el esquema **CamiloMariana Demo** y un simulador iPhone. Pulsa Run. No necesita un servidor ni una cuenta para usar el simulador.
3. Para repetir el recorrido de dos clientes sin producción, usa **CamiloMariana Local** y el servidor de prueba descrito en [ACCEPTANCE.md](ACCEPTANCE.md).
4. **CamiloMariana** usa la API pública real. Los botones de edición de este esquema sí cambian el catálogo compartido. Todas las pruebas automatizadas usan mocks o loopback.

No se ha compilado ni ejecutado la interfaz iOS en este entorno Linux. El núcleo está compilado y probado; la sintaxis SwiftUI, el proyecto y los esquemas están verificados estructuralmente. El build con el SDK de Apple, el simulador y la revisión visual quedan pendientes en un Mac. No hay IPA ni publicación en TestFlight/App Store.

Para compilar y correr las tres pruebas UI en un Mac:

```sh
bash Tools/check-ios.sh
```

## Catálogo compartido

La app y la web usan el mismo dominio `https://camiloymariana.co`, sin login:

| Acción | Petición |
| --- | --- |
| Leer | `GET /api/catalog` |
| Añadir | `POST /api/catalog/products`, JSON `{"name":"…","category":"clave del servidor"}` |
| Quitar del catálogo | `DELETE /api/catalog/products/{id}` |
| Deshacer | `POST /api/catalog/products/{id}/restore` |

La lectura decodifica `{aisles:[{label,categories:[{key,label,items:[[id,nombre,notaOpcional],…]}]}]}`. Conserva IDs y claves del servidor; nunca calcula claves a partir de etiquetas. El pasillo `Hogar y cuidado` se presenta como `Hogar` sin alterar los datos de la API. Rechaza HTML y catálogos inválidos, muestra errores de red y permite actualizar deslizando o al volver a primer plano. No hay actualización en tiempo real por push.

Después de una escritura confirmada vuelve a leer el catálogo. Si falla la respuesta de una escritura, lee una vez para reconciliar y pide revisar el resultado; no repite automáticamente POST/DELETE. Si se confirmó la escritura y solo falla la lectura posterior, informa que el cambio se guardó. Deshacer del catálogo llama a restore. Una acción nueva sustituye el Deshacer anterior; el aviso también se puede cerrar.

La lectura real de producción se comprobó con el mismo cliente Swift: **118 productos, 14 categorías**, el 8 de diciembre de 2026 a las 23:33 UTC. Fue exclusivamente GET; [Validation/live-read.json](Validation/live-read.json) guarda el resultado. El servicio estaba entregando JSON en esa comprobación. No se probaron escrituras en producción ni se modificaron el sitio o su base pública.

## Lista local y demo

La lista guarda una copia del nombre, nota y categoría, cantidad (1–99) y estado comprado en Application Support con escritura atómica. Quitar un producto del catálogo no borra una compra ya guardada. Retirar un producto de Mi lista solo afecta a este dispositivo. La lista del navegador y la del iPhone son independientes inicialmente; no hay migración ni sincronización de listas.

Cada modo tiene su archivo local separado: `shopping.json`, `shopping-demo.json` o `shopping-local.json`. Demo usa un catálogo de ejemplo en memoria; sus ediciones se descartan al relanzar la app. Las pruebas UI limpian únicamente la lista Demo. Local usa un servidor descartable en localhost y está habilitado solo en Debug. La configuración Debug permite únicamente localhost; Release usa HTTPS sin esa excepción.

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

Hay **26 pruebas Swift pasadas**, incluidas dos de aceptación con clientes de contrato independientes, y una comprobación HTTP local de ida y vuelta. Consulta [Validation/RESULTS.md](Validation/RESULTS.md) para evidencias y límites. El adaptador `LinuxObservationCompatibility.swift` resuelve un símbolo ausente del runtime Linux de Swift 6.0.3; no se compila en Apple. El problema está documentado [en Swift](https://github.com/swiftlang/swift/pull/77890).

## Mac, dispositivo y distribución

El simulador y el SDK de iOS requieren Xcode en un Mac; el paso pendiente está automatizado en `Tools/check-ios.sh`. Para instalar en un iPhone físico hay que configurar una cuenta y un equipo de firma en Xcode. Apple permite pruebas personales con Personal Team y exige renovar periódicamente esa instalación. Consulta la [guía de ejecución de Apple](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) y las [opciones de cuenta](https://developer.apple.com/help/account/basics/about-your-developer-account).

La distribución requiere membresía y configuración de Apple Developer/App Store Connect. La preparación para TestFlight interno ya está autorizada; App Store queda fuera. Este proyecto no incluye certificados, credenciales, compras, registro ejecutado de identificadores ni distribución. El identificador `co.camiloymariana.mercado.private` es independiente; el coordinador está verificando/gestionando su registro en el equipo confirmado.

## Archivos

- `App/`: interfaz SwiftUI y configuración iOS.
- `Sources/MercadoCore/`: modelos del contrato, API, estado observable y lista local.
- `Tests/MercadoCoreTests/`: lógica, mocks y aceptación compartida.
- `UITests/`: tres recorridos UI preparados para simulador, pendientes de ejecución.
- `Tools/`: servidor local, web de prueba, lectores y comprobaciones.
- `Validation/`: resultados reproducibles de cloud.

El proyecto no tiene dependencias de terceros en tiempo de ejecución. La carpeta `.tooling` del entorno contiene herramientas de validación y se excluye del ZIP, junto con `.build`.
