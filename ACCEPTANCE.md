# Aceptación: catálogo compartido, dos clientes

## Comprobado en cloud

`SharedCatalogAcceptanceTests.swift` construye dos clientes independientes sobre un servidor HTTP mock compartido. El cliente iPhone usa `MercadoStore` y el cliente API real; el cliente web de contrato envía las peticiones JSON de la web. No se ejecuta la interfaz SwiftUI ni el JavaScript del sitio público en estas pruebas.

1. iPhone añade en `1:2`, categoría de Hogar. El otro cliente lo lee.
2. iPhone invoca la acción que usa ··· → Quitar del catálogo. El otro cliente deja de verlo.
3. iPhone invoca Deshacer. Ambos leen el mismo ID en la misma categoría.
4. El cliente web de contrato añade, quita y restaura; iPhone actualiza tras cada cambio y verifica el mismo ID/categoría.

`python3 Tools/check_local_api.py` repite por HTTP real ambos sentidos contra el servidor local descartable, y comprueba que se sirve la web de prueba. Todas las escrituras de estas pruebas son locales.

## Pendiente visual en Xcode: recorrido exacto

Este recorrido requiere un Mac y un simulador iPhone. No se ejecutó en Linux.

1. Desde la raíz del proyecto, ejecuta `npm ci --prefix web`, `node web/worker/build.mjs` y después `node web/worker/preview.mjs --port 8765 --host 127.0.0.1`. La web y la API comparten una base de prueba en memoria.
2. Abre `http://localhost:8765` en el navegador del mismo Mac. Puedes consultar los IDs y las categorías en `/api/catalog`.
3. Abre `CamiloMariana.xcodeproj`, elige **CamiloMariana Local** y un simulador iPhone. La app debe mostrar Modo demo. El esquema incluye `--local-api http://localhost:8765`; el argumento solo funciona en Debug y solo permite localhost. No uses un iPhone físico para este recorrido: su localhost no es el Mac.
4. En iPhone: Catálogo → Hogar → Añadir producto. Escribe **Esponja de prueba local** y elige **Hogar · Limpieza del hogar**. Toca Añadir.
5. En el navegador local, recarga la página. Comprueba el nombre bajo Limpieza del hogar; anota su ID y categoría `1:2`.
6. En iPhone: busca el producto, abre ··· → Quitar del catálogo. Actualiza el navegador: el producto debe desaparecer.
7. En iPhone: toca Deshacer en el aviso. Actualiza el navegador: debe aparecer con el ID anotado y la categoría `1:2`.
8. En navegador local: añade **Bolsa de prueba local**, seleccionando Hogar · Limpieza del hogar. En iPhone, limpia la búsqueda y desliza para actualizar: debe aparecer en esa categoría.
9. En navegador local: ··· → Quitar del catálogo del nuevo producto. Actualiza iPhone: debe desaparecer. Pulsa Deshacer en navegador y actualiza iPhone: debe volver. El navegador debe conservar el ID y `1:2`.
10. Comprueba que ambos clientes indiquen «En vivo». Abre Mi lista en el navegador. Selecciona un producto en iPhone, cambia la cantidad a 2 y márcalo comprado. Comprueba que las tres acciones aparezcan automáticamente en la web. Desde la web márcalo pendiente y añade una nota. Verifica en el iPhone que cambien el estado y la nota. Manda la app al fondo, cambia la cantidad en la web y vuelve a abrir la app para comprobar la reconexión.
11. Abre una tarjeta y selecciona varios productos. Vuelve al catálogo, alterna tarjetas y filas y verifica que las marcas coincidan. Comprueba la búsqueda sin tildes, los dos pasillos, las categorías vacías con Añadir, el menú de 44 pt y Deshacer. En Mi lista, marca un producto en Todos y verifica que conserva su lugar y cambia el progreso. Revisa texto grande y VoiceOver en un iPhone pequeño y otro de pantalla mayor.
12. Detén el servidor local y actualiza el catálogo: debe mostrar error de conexión sin simular éxito. Mi lista debe seguir accesible. Reinicia el servidor para recuperar el fixture; no pruebes este fallo escribiendo en producción.

La revisión de los controles corresponde al simulador. Las pruebas del contrato cubren la sincronización y la conservación de los identificadores y las categorías. `bash Tools/check-ios.sh` compila la aplicación y ejecuta las pruebas de interfaz en Demo. Estas pruebas están preparadas y quedan pendientes de ejecución en Xcode.
