# Firma y distribución privada preparada

Esta documentación y los workflows son preparación. No hay firma, IPA, subida ni procesamiento confirmado.

Identidad fija: `co.camiloymariana.mercado.private`, equipo verificado **AYHVYN8BJF**, esquema **CamiloMariana TestFlight**, Release. Mantener esta identidad al registrar la ficha y el perfil; no copiar una ficha, bundle, perfil o llaves de otra app.

## Xcode Cloud, si el producto ya está incorporado

El coordinador necesita acceso a la ficha propia, permiso para configurar sus workflows y autorización del repositorio privado. La firma automática gestionada por Apple requiere acceso de firma del equipo y un perfil de esta identidad. Usar inicio manual, Xcode estable 26+/SDK iOS 26+, Archive iOS y únicamente postacción TestFlight interno para un grupo interno propio ya autorizado. No ampliar el acceso al resto de repositorios.

Los scripts del proyecto ejecutan las verificaciones con mocks y asignan un número de build de CI. Si aún no existe `ciProduct` y la interfaz exige el alta en Xcode, la creación desde la web/API no se da por resuelta. El flujo de GitHub siguiente es la alternativa para evitar el Mac personal; no intenta saltarse permisos de Apple.

## Alternativa manual en GitHub

Archivo: `.github/workflows/testflight-internal-manual.yml`.

Antes de habilitarlo, deben existir la ficha propia y una identidad/perfil autorizados. En el entorno GitHub **cm-testflight-internal**, configurar únicamente secretos de esta app; los nombres siguientes son referencias, no valores:

| Secreto | Uso |
| --- | --- |
| `CM_CERTIFICATE_P12_BASE64` | Identidad de distribución exportada y autorizada para este flujo |
| `CM_CERTIFICATE_PASSWORD` | Contraseña de esa exportación |
| `CM_PROFILE_BASE64` | Perfil App Store vigente para el bundle exacto y AYHVYN8BJF |
| `CM_ASC_KEY_ID` | Identificador de la clave de carga de App Store Connect, solo si se sube |
| `CM_ASC_ISSUER_ID` | Emisor de esa clave, solo si se sube |
| `CM_ASC_PRIVATE_KEY` | Clave p8 de carga autorizada, solo si se sube |

No pegar valores en chat ni guardarlos en el repositorio. El usuario o coordinador con permisos debe autorizar/aportar estos elementos a los secretos del entorno; esta tarea no crea, descarga ni cambia certificados o claves existentes. La cuenta/clave de carga debe tener el rol mínimo que permita subir builds y acceso limitado a esta app cuando Apple lo permita. Si crear o administrar certificados/perfiles requiere un rol superior, hacerlo por el titular autorizado; no ampliar los permisos de la clave de carga para sustituirlo.

Aplicar protección del entorno y revisores si el plan los ofrece. Configurar la variable de repositorio `CM_DISTRIBUTION_ENABLED=true` solo cuando la ficha, secretos y permisos estén comprobados. Dejarla sin configurar durante esta preparación.

En un lanzamiento futuro con cupo incluido verificado, elegir main, el run ID del workflow sin firma aprobado para el mismo commit y un número de build nuevo. La verificación de run comprueba ruta del workflow, SHA, repositorio privado y job macOS exitoso; un resultado omitido no pasa. Primero conservar `upload_to_testflight=false` si se desea revisar la exportación sin subir.

`Tools/distribute_internal.py` solo admite un runner GitHub macOS privado. Valida equipo y application-identifier exactos, vigencia y tipo App Store del perfil y que el certificado suministrado esté entre sus identidades. Usa un keychain temporal y solo instala un perfil nuevo con su UUID, sin sobrescribir uno existente. No usa `-allowProvisioningUpdates` ni registra identificadores o certificados. Los secretos se materializan únicamente en RUNNER_TEMP del runner y se limpian al finalizar; nunca se incluyen en artefactos o fuentes.

El Archive se verifica con codesign y la IPA usa `testFlightInternalTestingOnly=true`. El workflow conserva logs/recibo privados durante un día; no publica la IPA como release o artefacto compartido. Si `upload_to_testflight=true`, usa altool con la clave autorizada, sin enviar a revisión ni invitar usuarios.

## Estados que hay que distinguir

`build/distribution/receipt.json` registra archive, export, upload y processing por separado. Una exportación no significa subida. La aceptación por altool no significa que Apple haya terminado de procesar ni que el build esté disponible para testers. Si una subida se interrumpe, el recibo queda con resultado incierto: consultar la ficha antes de repetir, sin reintento automático.

Estos pasos de firma/exportación/subida están preparados, pero no se han ejecutado ni validado con herramientas Apple en este entorno Linux. La primera ejecución autorizada debe verificar los logs y la ficha de esta app. La preparación local solo acredita sintaxis, configuración, perfiles sintéticos y las comprobaciones del código.

Fuentes: [subida y procesamiento en Apple](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/), [opciones del uploader altool](https://keith.github.io/xcode-man-pages/altool.1.html), [requisitos actuales de SDK](https://developer.apple.com/support/upcoming-requirements/requirement-20260428a/).
