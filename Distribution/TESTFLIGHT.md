# Primera beta privada

Identidad de esta app: **co.camiloymariana.mercado.private**, equipo **AYHVYN8BJF**, versión **0.1.0**, build inicial **1**, esquema compartido **CamiloMariana TestFlight / Release**. El equipo fue verificado por el coordinador; el ID numérico de la ficha de Apple aún debe registrarse en `beta-config.json` cuando esté confirmado.

Repositorio privado autorizado: **https://github.com/camiloidarraga98/camiloymariana-ios** (ID 1489185605). La rama es main. No se incluyen claves, perfiles o certificados en el árbol.

## Preparado

Icono RGB opaco de 1024 px exportado del monograma vectorial propio, manifiesto de privacidad, recursos Xcode, Release con HTTPS sin excepción local, firma automática asignada al equipo correcto y opciones de exportación exclusivas de TestFlight interno. Solo Debug permite el servidor localhost. No se añadieron permisos de cámara, fotos, contactos, ubicación o notificaciones.

La lista de compra sigue local. La edición pública del catálogo utiliza la API compartida; las pruebas usan mocks, Demo y loopback, sin escrituras de prueba en producción.

## Recorrido de la nube privada

1. [PRIVATE-CI.md](PRIVATE-CI.md): comprobar cupo incluido y límites de gasto; lanzar manualmente el workflow sin firma solo tras autorización. No hay ejecución por commit.
2. Resolver la ficha propia y el permiso de firma/carga. [SIGNING.md](SIGNING.md) documenta Xcode Cloud y su requisito de incorporación inicial, más la alternativa manual de GitHub que evita el Mac personal.
3. Tras un run exitoso del mismo commit, habilitar explícitamente el flujo de distribución interno y aportar secretos del entorno. No se han configurado ni utilizado en esta tarea.
4. Comprobar por separado compilación, Archive firmado, IPA interna, aceptación de subida, procesamiento Apple y disponibilidad para el grupo interno autorizado.

## Estado

| Etapa | Resultado |
| --- | --- |
| Fuentes, icono, recursos, versión y esquema | Preparados y verificados estructuralmente |
| Pruebas Swift de núcleo/contrato | 26 aprobadas con mocks |
| Herramientas de CI/firma | 9 pruebas locales aprobadas y actionlint sin errores |
| Compilación nativa iOS y tres pruebas UI | Pendientes de una ejecución macOS autorizada |
| Firma / exportación / subida / procesamiento | No realizados |

No se compra cómputo, no se aceptan acuerdos, no se invita a testers externos y no hay envío a App Store en esta preparación.
