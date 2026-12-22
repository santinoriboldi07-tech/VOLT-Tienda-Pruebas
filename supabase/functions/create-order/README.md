# VOLT STORE — checkout seguro (borrador de pruebas)

Esta Edge Function reemplaza la inserción directa de pedidos desde el navegador.

## Estado

**Código preparado; todavía NO desplegado ni conectado al checkout.** No modificar el Supabase compartido ni la tienda principal hasta tener autorización explícita y completar la revisión de seguridad.

## Variables requeridas en Supabase

- `SUPABASE_URL` (normalmente provista por el entorno Edge Functions).
- `SUPABASE_SERVICE_ROLE_KEY` (secreto del proyecto; nunca incluirlo en el frontend ni en Git).
- `ALLOWED_ORIGIN` = `https://santinoriboldi07-tech.github.io` para la página de pruebas.

## Comportamiento

- Acepta solamente POST desde el origen configurado.
- Valida datos del comprador, entrega, pago y límites del carrito.
- Consulta nombre, precio y stock actuales en `public.products`.
- Ignora cualquier precio o total enviado por el navegador.
- Calcula el descuento del 10% por transferencia en el servidor.
- Inserta el pedido con estado `pending` y devuelve los importes calculados.

## Pendientes antes de habilitar

1. Implementar rate limiting y una protección anti-bots (por ejemplo, Turnstile) para el endpoint público.
2. Resolver reserva atómica de stock para evitar que dos pedidos pendientes consuman las mismas unidades.
3. Conectar el checkout del frontend a `supabase.functions.invoke("create-order", ...)`.
4. Revisar y aplicar las políticas RLS/grants en una ventana coordinada.
5. Probar pedidos de efectivo/transferencia, cantidades inválidas, stock insuficiente, errores de red y cancelaciones.
6. Desplegar solamente después de la autorización expresa del usuario.

El control CORS ayuda a restringir navegadores, pero no sustituye rate limiting ni validación del lado servidor.
