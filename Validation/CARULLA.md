# Avisos de Carulla · siguiente beta
Dentro de **Compras**, la campana abre dos avisos optativos: martes de frutas y verduras o miércoles de carnes. Ambos empiezan apagados. Cada horario puede cambiarse; por defecto, 9:00 a. m., hora de Colombia. La app solicita permiso a iOS al intentar activar un aviso. Si iOS no lo concede, la opción no se activa; si se revoca después, no hay entrega. El texto invita a revisar las ofertas, sin garantizar descuentos ni porcentajes.

Solo usa notificaciones locales del propio iPhone, no hay servidor, APNs, ChatGPT, cambio web o publicación. Las preferencias viven en el almacenamiento de la app. Se reutiliza un identificador fijo por día, así que reconciliar horarios no multiplica alertas. En modo demo no se solicitan permisos ni se programan avisos reales.

Pruebas de calendario, preferencias y permiso mediante simulador del servicio en Swift Package. XCUITest de accesibilidad e independencia escrito para Apple Simulator; la entrega real solo se verifica en iOS.
