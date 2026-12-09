# CI privado de Camilo y Mariana

Repositorio exclusivo: **https://github.com/camiloidarraga98/camiloymariana-ios**, ID **1489185605**, rama inicial **main**, visibilidad **private** verificada mediante el conector antes de cargar archivos. La tarea solo prepara y carga fuentes: no inicia Actions, Xcode Cloud, firma ni subida.

## Primer paso: compilar y probar sin firma

Workflow: `.github/workflows/ios-private-checks.yml`, nombre **Camilo y Mariana · iOS privado sin firma**.

Solo acepta `workflow_dispatch`; no hay triggers push, pull_request, schedule ni workflow_run. Subir el primer commit no ejecuta un runner. El job exige repositorio privado, propietario camiloidarraga98 y el indicador manual `included_compute_confirmed=true`; por defecto es false y el job se omite sin reservar un Mac.

En un lanzamiento futuro autorizado, selecciona un Xcode estable instalado 26+ con SDK iOS 26+ en `macos-15`, verifica el empaquetado, ejecuta pruebas Python y Swift con mocks, compila el target Release de dispositivo con `CODE_SIGNING_ALLOWED=NO` y corre tres recorridos UI Demo en un simulador iPhone nuevo. El simulador se elimina al terminar. No se llama a la API pública para crear datos de prueba.

Solo usa el token automático con `contents: read`; checkout no conserva credenciales. No necesita Apple ID, certificados ni secretos. Conserva logs y xcresult dentro de los artefactos del repositorio privado durante un día, sin copiar DerivedData, llaves o archivos de firma. Las acciones oficiales están fijadas a SHA.

## Comprobar cupo antes de lanzar

El indicador del formulario es una confirmación humana; **no consulta facturación ni garantiza gratuidad por sí mismo**. El coordinador debe:

1. Abrir la cuenta **camiloidarraga98** → Settings → Billing & Licensing → Usage y filtrar Actions. Revisar el cómputo incluido disponible para el período actual y el almacenamiento incluido para artefactos.
2. Revisar los límites/presupuestos de Actions. Comprobar que el gasto adicional esté bloqueado mediante la opción de detener uso al alcanzar el presupuesto, si el plan la ofrece; una alerta sola no es un bloqueo. No habilitar gasto de pago ni comprar otro plan.
3. Comparar el saldo con el runner macOS estándar seleccionado y el máximo de 35 minutos del job. La factura de un repositorio privado corresponde al propietario; el cupo público de otro repositorio no se transfiere a este.
4. Si no se puede comprobar que cabe en el cómputo ya incluido sin cargos, no lanzar. Dejar el indicador false. Si se verifica y la ejecución está autorizada, abrir Actions → el workflow sin firma → Run workflow, elegir main y confirmar el indicador.

Un run con el job omitido no acredita compilación. Para dar este primer paso por aprobado deben terminar correctamente las pruebas, el build de dispositivo y el test UI; guardar su run ID y commit SHA. No se han ejecutado en esta tarea.

## Distribución interna posterior

Véase [SIGNING.md](SIGNING.md). El workflow de distribución es también manual, está inactivo mientras no se configure `CM_DISTRIBUTION_ENABLED=true`, solo acepta la rama predeterminada y exige un run correcto sin firma del mismo commit. Exporta exclusivamente para TestFlight interno. Por defecto `upload_to_testflight=false`: firma/exporta sin enviar a Apple. No agrega testers ni envía a revisión de App Store.

## Xcode Cloud y el Mac personal

La ruta preferida para firma gestionada sigue siendo Xcode Cloud **si Apple ya permite configurar el producto propio**. Los scripts `ci_scripts/` y el esquema compartido están listos. Autorizar únicamente este nuevo repositorio y esta app bajo AYHVYN8BJF.

La guía oficial exige Xcode para incorporar inicialmente un producto. La API documentada permite crear workflows de un `ciProduct` existente, pero no acredita que esta app nueva ya tenga ese producto. No se ha inventado un manifest con los IDs de otro producto ni se ha reutilizado uno ajeno. Si App Store Connect muestra “Get started in Xcode” para esta app, el alta sin una sesión de Xcode sigue bloqueada. No se usa el Mac personal para resolverlo en esta tarea.

La alternativa preparada es firmar/exportar y, si se autoriza aparte en el lanzamiento, subir desde el mismo tipo de runner macOS de GitHub con credenciales dedicadas del nuevo producto. No exige mantener encendido un Mac personal, pero sí disponer del perfil, identidad de firma y acceso de carga explicados en SIGNING.md. Prepararlos no implica que existan hoy.

Fuentes: [cupo y facturación de Actions](https://docs.github.com/en/actions/concepts/billing-and-usage), [acceso a Billing & Licensing](https://docs.github.com/en/billing/get-started/introduction-to-billing), [vista de Usage](https://docs.github.com/en/billing/tutorials/gather-insights), [cupo y bloqueo de gasto](https://docs.github.com/en/billing/reference/product-usage-included), [runners macOS disponibles](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md), [alta inicial de Xcode Cloud](https://developer.apple.com/documentation/xcode/configuring-your-first-xcode-cloud-workflow), [API para workflows existentes](https://developer.apple.com/documentation/appstoreconnectapi/post-v1-ciworkflows).
