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
3. Exige una `idempotency_key` UUID estable para ese intento de compra.
4. Llama a `public.create_order_with_stock` mediante la clave secreta del servidor.
5. La transacción bloquea la clave de idempotencia, comprueba si ya existe un pedido y, si es nuevo, bloquea productos en orden determinista, valida precio/stock, reserva unidades e inserta el pedido pendiente.
6. Devuelve los importes calculados por el servidor y el identificador del pedido. Un reintento con la misma clave devuelve el pedido anterior sin reservar stock otra vez.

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
3. Asignar de forma segura `app_metadata.role = store_admin` únicamente a la cuenta propietaria verificada. El borrador SQL ahora exige ese claim para `confirm_order` y `cancel_order`; no se debe usar `user_metadata`, porque el usuario puede modificarlo.
4. Verificar que la cuenta administradora tenga el claim correcto en `app_metadata` y que una cuenta común sea rechazada. Después, revisar y aplicar el borrador SQL solo en una base de pruebas aislada; no ejecutarlo en el proyecto compartido.
5. Conectar el checkout de pruebas a `functions.invoke("create-order", ...)` y enviar `payment_method`, `captcha_token` e `idempotency_key` UUID. La clave debe conservarse al reintentar el mismo checkout y cambiarse al iniciar una compra nueva.
6. Probar concurrencia: dos pedidos simultáneos por la última unidad; solo uno debe poder reservarla.
7. Probar cancelaciones, confirmaciones, pedidos antiguos y fallos de red.
8. Desplegar solo después de autorización expresa del usuario.

CORS no es autenticación; Turnstile y rate limiting tampoco reemplazan la validación transaccional de stock.


## Autorización administrativa propuesta

El borrador SQL ya no considera suficiente que exista una sesión. Las funciones `confirm_order` y `cancel_order` exigen el claim firmado `app_metadata.role = store_admin`.

Ese dato debe asignarse solo desde un entorno confiable, nunca desde el navegador ni desde `user_metadata`. Después de asignarlo, el administrador debe renovar su sesión/token para recibir el claim actualizado.

Antes de desplegar:
- Confirmar que el usuario propietario correcto es el único con ese rol.
- Probar con una cuenta administradora y con otra cuenta autenticada sin rol.
- Comprobar que `anon` no pueda ejecutar las RPC.
- No ejecutar el borrador en el proyecto Supabase compartido.


## Protección contra pedidos duplicados

La migración agrega `orders.idempotency_key` con un índice único parcial y `orders.payment_method`. La Edge Function exige un UUID por intento y la transacción PostgreSQL toma un bloqueo asesor por esa clave antes de consultar o reservar stock.

- Primera solicitud: crea el pedido y reserva stock.
- Reintento con la misma clave: devuelve el pedido existente con `replayed: true`, sin volver a descontar stock.
- Dos solicitudes simultáneas con la misma clave: se serializan; solo una crea el pedido.
- Nueva compra: debe generar una clave nueva.

El navegador debe mantener la misma clave mientras recupera/reintenta un checkout pendiente de respuesta. No debe reutilizarla para una compra distinta. La clave no sustituye las pruebas de abuso, CAPTCHA ni rate limiting.


## Protección contra pedidos duplicados

La migración agrega `orders.idempotency_key` con un índice único parcial y `orders.payment_method`. La Edge Function exige un UUID por intento y la transacción PostgreSQL toma un bloqueo asesor por esa clave antes de consultar o reservar stock.

- Primera solicitud: crea el pedido y reserva stock.
- Reintento con la misma clave: devuelve el pedido existente con `replayed: true`, sin volver a descontar stock.
- Dos solicitudes simultáneas con la misma clave: se serializan; solo una crea el pedido.
- Nueva compra: debe generar una clave nueva.

El navegador debe mantener la misma clave mientras recupera/reintenta un checkout pendiente de respuesta. No debe reutilizarla para una compra distinta. La clave no sustituye las pruebas de abuso, CAPTCHA ni rate limiting.
