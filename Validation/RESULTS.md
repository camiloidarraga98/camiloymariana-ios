# Validación cloud · 8 de diciembre de 2026

| Comprobación | Resultado | Evidencia |
| --- | --- | --- |
| Compilación del núcleo Foundation/Observation | PASS, Swift 6.0.3, Linux x86_64 | swift-tests.log |
| Pruebas Swift | 26 ejecutadas, 0 fallos | swift-tests.log |
| Dos clientes iPhone→web y web→iPhone | PASS, mocks de contrato, Hogar, ocultar/restaurar mismo ID/categoría | SharedCatalogAcceptanceTests en swift-tests.log |
| Servidor local por HTTP | PASS en loopback, dos recorridos | local-http-acceptance.log |
| Cliente Swift con GET de producción | PASS, 118 productos, 14 categorías | live-read.json |
| Escrituras de prueba en producción | 0 | Solo se usó GET; mutaciones probadas con mocks/loopback |
| Sintaxis de las 6 vistas y pruebas UI | PASS, swiftc -frontend -parse | swiftui-syntax.log |
| Entrada .xcodeproj, fuentes, referencias y 3 esquemas | PASS, lector OpenStep + XML/plist | project-check.json |
| Build de aplicación con SDK iOS | PENDIENTE, no hay Xcode/SDK Apple en Linux | Tools/check-ios.sh |
| Pruebas UI y revisión visual en iPhone | PENDIENTE, requieren simulador/Mac | UITests y ACCEPTANCE.md |
| Firma, instalación física, TestFlight/App Store | No realizadas | Fuera de esta entrega |

La compilación del núcleo y el parseo de sintaxis no acreditan una compilación completa del target iOS. Tampoco se afirma haber validado visualmente la interfaz ni haber ejecutado la web de producción con escrituras.

La primera lectura del dominio devolvía HTML mientras el coordinador terminaba de desplegar la API. Una lectura posterior con el cliente Swift ya obtuvo JSON válido; `live-read.json` conserva la hora UTC. Durante la preparación se corrigieron una incompatibilidad del descubrimiento XCTest con métodos MainActor síncronos y el símbolo ausente de Observation en Linux. La sesión de URLSession se comparte para mantener su ciclo de vida; la lectura final terminó correctamente. Los logs incluidos son del estado final.

## Preparación de beta · 9 de diciembre de 2026

Se repitieron las 26 pruebas con cero fallos (`swift-tests-beta.log`). Los recursos de distribución, equipo, identidad y esquema se comprobaron en `beta-readiness.json`. El nuevo esquema TestFlight y 47 objetos de proyecto están comprobados en `project-check.json`. El punto de entrada `Tools/build-beta-check.sh` terminó antes de compilar al detectar Linux; no hay resultado nativo, firma, subida ni procesamiento. Consulta `Distribution/TESTFLIGHT.md`.

## CI privado manual · 9 de diciembre de 2026

Se añadieron dos workflows manuales al árbol de la app y scripts para una vía macOS privada. actionlint v1.7.7 pasó sin errores (sin integraciones opcionales shellcheck/pyflakes), nueve pruebas Python de selección de herramientas/perfiles/recibos pasaron, y el frontend Swift aceptó la sintaxis UI ajustada. Los reportes están en `actionlint.log`, `ci-tools-tests.log`, `private-ci-contract.json` y `swiftui-ci-syntax.log`. No se ejecutaron Actions/Xcode Cloud ni se firmó o subió una beta.
