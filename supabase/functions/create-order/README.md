# VOLT STORE — checkout seguro (borrador de pruebas)

Esta Edge Function valida el pedido y delega la creación/reserva de inventario a una única transacción PostgreSQL.

## Estado

**Código preparado; todavía NO desplegado ni conectado al checkout.** El proyecto Supabase compartido no se modificó. La tienda principal tampoco se modificó.

Archivos relacionados:
- `index.ts`: endpoint protegido con Turnstile.
- `../../security-review/2026-12-22-atomic-stock-reservation-draft.sql`: borrador SQL de reserva atómica y compatibilidad con pedidos anteriores.

## Secretos requeridos en Supabase

- `SUPABASE_URL` (provista por el entorno Edge Functions).
- `SUPABASE_SECRET_KEYS` con una clave `default`, o `SUPABASE_SERVICE_ROLE_KEY` heredada. Nunca incluir secretos en Git ni en el HTML.
- `TURNSTILE_SECRET_KEY` para validar CAPTCHA del lado servidor.

La función acepta el origen GitHub Pages de pruebas y localhost para desarrollo. Rechaza solicitudes sin un origen permitido.

## Flujo previsto

1. El cliente completa el checkout y resuelve Turnstile.
2. La Edge Function valida CAPTCHA y los campos básicos.
3. Llama a `public.create_order_with_stock` mediante la clave secreta del servidor.
4. La transacción SQL bloquea las filas de productos en orden determinista, vuelve a validar precio/stock, descuenta las unidades reservadas e inserta el pedido pendiente.
5. La función devuelve los importes calculados por el servidor y el identificador del pedido.

El navegador no decide precios, totales ni disponibilidad.

## Compatibilidad de pedidos

La columna `orders.stock_reserved` permite distinguir los pedidos nuevos de los antiguos:
- Pedidos existentes: `false` por defecto; conservan el comportamiento anterior.
- Pedidos nuevos: reservan stock al crearse.
- Confirmar un pedido nuevo no vuelve a descontar stock.
- Cancelar un pedido nuevo pendiente devuelve el stock.
- Cancelar un pedido confirmado devuelve el stock una sola vez.

## Bloqueos antes de habilitar

1. Configurar una clave y un widget Turnstile gratuitos; el checkout del frontend todavía no envía el token.
2. Añadir rate limiting complementario.
3. Resolver autorización estricta de administrador para `confirm_order` y `cancel_order`. El control actual `auth.uid() IS NOT NULL` solo demuestra que hay sesión, no que sea el administrador de la tienda.
4. Revisar y aplicar el borrador SQL en una base de pruebas aislada. No ejecutarlo en el proyecto compartido.
5. Conectar el checkout de pruebas a `functions.invoke("create-order", ...)` y enviar `payment_method` y `captcha_token`.
6. Probar concurrencia: dos pedidos simultáneos por la última unidad; solo uno debe poder reservarla.
7. Probar cancelaciones, confirmaciones, pedidos antiguos y fallos de red.
8. Desplegar solo después de autorización expresa del usuario.

CORS no es autenticación; Turnstile y rate limiting tampoco reemplazan la validación transaccional de stock.
