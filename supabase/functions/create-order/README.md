# VOLT STORE — checkout seguro (borrador de pruebas)

Esta Edge Function está diseñada para reemplazar la inserción directa de pedidos desde el navegador.

## Estado

**Código preparado; todavía NO desplegado ni conectado al checkout.** El proyecto Supabase no tiene esta Edge Function desplegada. No se modificó la tienda principal ni se activó este endpoint.

## Secretos requeridos en Supabase

- `SUPABASE_URL` (provista por el entorno Edge Functions).
- `SUPABASE_SECRET_KEYS` con una clave `default`, o `SUPABASE_SERVICE_ROLE_KEY` heredada. El secreto nunca debe incluirse en el frontend ni en Git.
- `TURNSTILE_SECRET_KEY` para validar CAPTCHA del lado servidor.

No se requiere configurar un secreto en el HTML. La función incluye el origen GitHub Pages de pruebas y localhost para desarrollo.

## Comportamiento implementado

- Acepta POST y preflight OPTIONS; aplica CORS a los orígenes de pruebas permitidos.
- Exige un token Turnstile válido antes de procesar pedidos.
- Valida nombre, teléfono, entrega, dirección, pago y límites del carrito.
- Consulta nombre, precio y stock actuales en `public.products`.
- Ignora precios, subtotales y totales que pudiera enviar el navegador.
- Calcula el descuento del 10% por transferencia en el servidor.
- Inserta el pedido con estado `pending` y devuelve los importes verificados.

## Pendientes antes de habilitar

1. Integrar el widget Turnstile en el checkout y configurar sus claves. La función devuelve 503 mientras falte el secreto y rechaza tokens inválidos.
2. Añadir rate limiting complementario; CAPTCHA y CORS no sustituyen un límite de solicitudes.
3. Resolver reserva atómica de stock para evitar que dos pedidos pendientes consuman las mismas unidades.
4. Conectar el checkout de pruebas a `supabase.functions.invoke("create-order", ...)` y dejar de insertar directamente desde el navegador.
5. Revisar y aplicar políticas RLS/grants en una ventana coordinada; no retirar el INSERT actual antes de que el nuevo checkout esté desplegado y probado.
6. Probar pedidos de efectivo/transferencia, cantidades inválidas, stock insuficiente, errores de red y cancelaciones.
7. Desplegar solamente después de la autorización expresa del usuario.

**Importante:** CORS restringe navegadores, pero no es autenticación. La protección antispam implementada es Turnstile; aún falta rate limiting y reserva transaccional de inventario.
