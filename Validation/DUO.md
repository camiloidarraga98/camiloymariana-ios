# iPhone Duo — beta interna 0.1.0 (2)

- Catálogo abre en dos columnas con ancho regular; conserva una columna en pantalla compacta, Split View estrecho y tamaños de accesibilidad.
- Estadísticas aprovecha el espacio de la pantalla interior sin apretar los valores en el ancho compacto.
- Al redimensionar no se recrea la pantalla ni se cambian los archivos de Mi lista, Compras o avisos. El estado de búsquedas y filtros vive en sus vistas, fuera de las ramas del diseño.
- CI exige Xcode/iOS SDK 27.1 o posterior y simulador iPhone Duo. Las pruebas ejercitan explícitamente el ancho compacto, regular y tamaño de texto de accesibilidad; no simulan movimiento físico de la bisagra.
- Compra e historial de prueba usan la API demo, sin escribir al catálogo real. No se modifica el sitio web.
