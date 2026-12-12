# Compras y lector de códigos del iPhone

## Compras públicas

La app y la web utilizan el mismo carrito. Quien visite el sitio puede cambiarlo y consultar el historial con productos, notas, importes, tiendas, fechas, marcas y referencias. Los cambios se guardan en el servidor y se notifican por el canal en vivo. Ante un conflicto, revisa la versión actual. Al finalizar una compra se conserva «Mi lista».

En **Compartir compras anteriores de este iPhone** puedes incorporar el historial, el carrito y las marcas de una versión anterior. Requiere confirmación y conserva el archivo original. Las compras se identifican por UUID para evitar duplicados. Si hay dos carritos distintos, termina el compartido antes de importar el anterior.

## Registrar el mercado

1. Abre **Compras → Importar de Mi lista** o **Mi lista → Registrar compra**. Si sigue disponible la lista privada de la versión anterior, también puedes seleccionarla como origen. Los elementos elegidos para el carrito se harán públicos. El archivo original se conserva en el teléfono.
2. Elige la tienda. Puedes seleccionar Costco, Carulla, Éxito u otra tienda. Si hay una compra abierta, la tienda elegida se aplicará a todo ese carrito.
3. Se preseleccionan los productos comprados. Si todavía no marcaste ninguno, se preseleccionan todos. En **Seleccionar productos** puedes elegir toda la lista, solo comprados, solo pendientes o ninguno. Toca cualquier fila para ajustar la selección. La pantalla usa una copia de la lista al abrirla para evitar que entren productos que otra persona acaba de añadir.
4. Confirma la importación. Se copian los nombres, categorías, notas, cantidades y marcas. Los productos pendientes se pueden marcar en el carrito. Repetir una importación conserva la cantidad que ya tiene el carrito y no duplica las filas. Una marca de comprado puede activar una fila pendiente.
5. También puedes empezar con **Nueva compra**, con o sin los pendientes. El carrito se guarda después de cada cambio.
6. En **Finalizar** se guardan únicamente los productos marcados. La fecha y hora corresponden al momento de guardar. Activa **Elegir fecha y hora** para indicar una compra anterior. El monto del recibo es opcional y admite COP o USD.
7. En **Historial** aparecen las compras por fecha de compra, con la más reciente primero. El detalle muestra la hora, la tienda, las unidades, las referencias registradas y el recibo. El resumen agrupa por producto, incluso si tiene varias marcas. Los recibos sin monto se excluyen de los promedios de gasto.

## Escanear y asociar

- En **Mi lista**, abre el icono del lector. Un código conocido marca el producto como comprado. Si falta en la lista, la app solicita confirmación para añadirlo y marcarlo. Este cambio de estado se comparte con la web.
- En **Compras**, inicia o retoma una compra y toca **Escanear**. El lector marca el producto en el carrito público y lo agrega si falta. Ni el carrito ni el historial modifican la lista pública.
- Para un código nuevo elige un producto, añade la marca y la presentación si quieres y confirma. Dos marcas de leche pueden tener códigos distintos y compartir el mismo producto. En **Compras → Códigos y marcas** puedes corregir las asociaciones y deslizar para desvincular. El historial conserva las referencias registradas al finalizar.
- El lector acepta EAN-8, EAN-13, UPC-A, UPC-E e ITF-14. Si escribes un UPC-E de ocho cifras, activa el selector correspondiente. Conserva los ceros iniciales. La app comprueba el dígito de control.
- Escanear dos veces el mismo código deja la cantidad intacta. Usa + o − para cambiar unidades. Cada referencia distinta del mismo producto requiere al menos una unidad. Por ejemplo, dos marcas en una línea de tres unidades mantienen el total de tres. El historial registra la cantidad total de la línea y las referencias utilizadas.
- El permiso de cámara se solicita al abrir el lector en un dispositivo compatible. Si se deniega o la cámara no está disponible, usa la entrada manual. Las imágenes se procesan en el dispositivo. Los códigos, las marcas, la tienda y los importes se comparten con todos los dispositivos. La relación entre código y producto se conserva al reiniciar. Las marcas escaneadas directamente en «Mi lista» se pueden copiar al carrito en esa sesión mientras el producto siga comprado. Para conservar la referencia exacta de una compra, guárdala en el carrito antes de cerrar la app.

## Comprobaciones

El paquete Swift cubre selección parcial, combinación con carrito, historial anterior, correcciones, validación de códigos, conservación de cantidades, fallos de almacenamiento y sincronización con un servidor de prueba. Las pruebas de interfaz Demo usan la entrada manual con datos aislados.

En un iPhone físico, verifica el permiso al entrar al lector, la recuperación tras denegarlo, el retorno desde segundo plano, dos marcas del mismo producto y la lectura repetida. Comprueba el historial después de reiniciar. Para ensayar sin editar la lista pública usa el esquema Demo en el dispositivo sin el argumento de pruebas de interfaz.
