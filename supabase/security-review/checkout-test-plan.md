# VOLT STORE — plan de pruebas de checkout seguro

Este documento describe pruebas que deben ejecutarse en una base Supabase aislada antes de habilitar el checkout. No ejecutar contra el proyecto compartido ni contra pedidos reales.

## Preparación
- [ ] Crear/usar un entorno Supabase de pruebas aislado, sin datos reales.
- [ ] Aplicar allí el borrador de reserva atómica.
- [ ] Configurar secretos de la Edge Function fuera de Git.
- [ ] Configurar Turnstile gratuito y verificar el dominio de pruebas.
- [ ] Conectar una copia de checkout de pruebas, no la tienda principal.
- [ ] Crear productos ficticios con stock controlado y precios positivos.

## Validación de entrada
- [ ] Rechaza métodos distintos de POST.
- [ ] Rechaza origen ausente o no incluido en allowlist.
- [ ] Rechaza CAPTCHA ausente, inválido o vencido.
- [ ] Rechaza nombre/teléfono inválidos, entrega no permitida y dirección faltante.
- [ ] Rechaza medios de pago distintos de efectivo/transferencia.
- [ ] Rechaza carrito vacío, más de 20 productos o cantidades inválidas.
- [ ] Rechaza productos inexistentes, sin precio o con precio no positivo.
- [ ] Verifica que el total se calcula con precios de la base, no del navegador.

## Stock y transacciones
- [ ] Un pedido válido reserva exactamente las unidades solicitadas.
- [ ] Dos checkouts simultáneos por la última unidad: solo uno puede crear el pedido.
- [ ] Si falla un producto de un carrito múltiple, no queda descontado stock de los demás.
- [ ] Confirmar un pedido pendiente reservado no vuelve a descontar stock.
- [ ] Cancelar un pedido pendiente reservado devuelve stock exactamente una vez.
- [ ] Cancelar un pedido confirmado devuelve stock exactamente una vez.
- [ ] Un pedido antiguo con stock_reserved=false no devuelve stock que nunca reservó.
- [ ] Repetir confirmación/cancelación no duplica movimientos.

## Autorización de administrador
- [ ] Una sesión sin app_metadata.role=store_admin no puede confirmar pedidos.
- [ ] Una sesión sin app_metadata.role=store_admin no puede cancelar pedidos.
- [ ] La cuenta propietaria verificada sí puede confirmar y cancelar.
- [ ] anon no puede ejecutar las funciones administrativas.
- [ ] Cambiar user_metadata desde el cliente no otorga permisos.
- [ ] Tras asignar el rol en app_metadata, renovar el token y volver a probar.

## Errores y experiencia de compra
- [ ] Si falla la red antes de crear el pedido, no se descuenta stock.
- [ ] Si se crea el pedido pero se pierde la respuesta, el cliente puede recuperar el estado sin duplicar la compra.
- [ ] Los errores de stock muestran un mensaje claro y permiten actualizar el carrito.
- [ ] No se muestran claves secretas ni mensajes internos de PostgreSQL al cliente.
- [ ] Se verifica el descuento del 10% por transferencia y su redondeo.

## Criterio de salida
No habilitar compras reales hasta que todas las pruebas críticas de autorización, atomicidad, stock, cancelación y recuperación ante fallos pasen en el entorno aislado. El despliegue a producción requiere autorización expresa.
