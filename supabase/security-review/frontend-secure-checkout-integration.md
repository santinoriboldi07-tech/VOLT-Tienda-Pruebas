# VOLT STORE — integración del checkout seguro (plan de frontend)

**Estado: guía de integración; no activa ni cambia el checkout actual.**  
No se modifica Supabase, no se despliega la Edge Function y no se toca la tienda principal.

## Estado actual confirmado

- **Repositorio principal `VOLT-Tienda`:** no fue modificado. Su checkout anterior no debe considerarse protegido ni migrado.
- **Repositorio de pruebas `VOLT-Tienda-Pruebas`:** el checkout quedó deshabilitado; el botón del carrito informa que la compra está en preparación y la función de checkout no inserta pedidos. El panel está en modo de solo lectura frente al proyecto Supabase compartido: no sincroniza productos, no modifica stock ni pedidos y no permite recuperación/cambio de contraseña desde esta versión.
- La página de pruebas puede leer el catálogo y los pedidos existentes, pero no debe usarse para operaciones administrativas.
- La función `create-order` espera `captcha_token`, `idempotency_key`, datos del comprador, `payment_method` y artículos con `product_id`, `quantity` y `color`. No acepta precios ni totales del navegador como fuente de verdad: los calcula la base de datos.

El checkout seguro sigue sin estar habilitado. No se ejecutó SQL, no se desplegó la Edge Function y no se modificó el proyecto Supabase compartido.

## Contrato que debe implementar el navegador

Cuando estén listos el entorno aislado y Turnstile:

1. Mantener el checkout actual como comportamiento por defecto. El modo seguro debe estar detrás de una bandera explícita, inicialmente desactivada: `const SECURE_CHECKOUT_ENABLED = false;`.
2. Para un nuevo intento de compra, crear un UUID con `crypto.randomUUID()`. Guardarlo junto al intento pendiente; no generar otro UUID por cada clic ni por cada reintento.
3. Asociar la clave a una huella del carrito (IDs, cantidades y colores) y a los datos del checkout. Si esos datos cambian antes de que exista confirmación, invalidar el intento anterior y generar una clave nueva. Nunca reutilizar una clave con otro carrito.
4. Resolver Turnstile y enviar:
   - `idempotency_key`: UUID estable del intento.
   - `captcha_token`: token recién emitido.
   - `customer_name`, `phone`, `delivery_method`, `address`, `notes`.
   - `payment_method`: exactamente `efectivo` o `transferencia`.
   - `items`: solo `product_id`, `quantity`, `color`. No enviar precios ni total como autoridad.
5. Invocar `sbClient.functions.invoke('create-order', { body })`. Ante timeout, desconexión o respuesta ambigua, conservar la misma clave y permitir reintentar; el nuevo intento de CAPTCHA puede tener un token nuevo.
6. Solo si la función devuelve `ok: true` y un `order_id`, limpiar la clave pendiente, vaciar el carrito y abrir WhatsApp con el resumen confirmado por el servidor.
7. Si la respuesta es un error definitivo (por ejemplo, stock insuficiente), no abrir WhatsApp como si el pedido estuviera registrado. Informar el error y permitir que el comprador revise el carrito.
8. Al iniciar una compra distinta, usar una clave nueva. No borrar una clave cuando el resultado del servidor sea incierto.

## Datos y cálculos

- El servidor devuelve `subtotal`, `discount`, `total`, `items`, `payment_method` y `order_id`. El resumen de WhatsApp debe usar esos datos devueltos, no el total calculado previamente en el cliente.
- La transferencia conserva el descuento del 10%, pero la regla debe validarse y aplicarse en la función SQL, nunca confiar en el importe del navegador.
- El texto de notas debe contener solo las aclaraciones del comprador. El medio de pago se transmite en `payment_method`; no duplicarlo dentro de `notes`.
- El checkout debe bloquear doble envío visualmente mientras una petición está en curso, sin perder la clave si la red falla.

## Requisitos que bloquean la activación

- Proyecto Supabase aislado para pruebas (no el proyecto compartido por test y producción).
- Migración SQL revisada y probada en ese entorno.
- Edge Function desplegada allí con sus secretos configurados.
- Widget y claves Turnstile configurados; la clave secreta solo en Supabase.
- Rate limiting complementario.
- Pruebas de repetición de la misma clave, timeout con reintento, carrito modificado, dos compradores por la última unidad, stock insuficiente, cancelación y autorización administrativa.
- Verificar que el origen CORS permitido corresponda exactamente al sitio de pruebas.

## Regla de seguridad

Cuando `SECURE_CHECKOUT_ENABLED` se active en un entorno de pruebas, cualquier fallo de la Edge Function debe detener el checkout. No debe existir fallback silencioso al INSERT directo en `orders`, porque anularía la protección. La bandera seguirá apagada hasta completar todos los requisitos anteriores.

## Límites de despliegue

Este documento no autoriza ejecutar SQL ni modificar el proyecto Supabase compartido, publicar en producción, contratar servicios pagos ni comprar inventario.