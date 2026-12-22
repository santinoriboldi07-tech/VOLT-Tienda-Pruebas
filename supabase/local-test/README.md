# VOLT STORE — entorno local gratuito de pruebas

Este entorno usa Supabase CLI + Docker en la computadora local. No crea proyectos en la nube, no necesita copiar datos reales y no modifica el proyecto compartido de VOLT.

La documentación oficial indica que el stack local incluye Postgres, Auth, Storage, Studio y Edge Functions, y que el desarrollo local no consume la cuota del proyecto alojado:
https://supabase.com/docs/guides/local-development

## Requisitos

- Docker Desktop (o runtime compatible con Docker API).
- Supabase CLI.
- Terminal en la carpeta raíz de este repositorio.

## Arranque limpio

1. Iniciá los servicios locales:

   ```bash
   supabase start
   ```

2. Creá el esquema mínimo de prueba:

   ```bash
   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 -f supabase/local-test/00-baseline.sql
   ```

3. Aplicá el borrador de reserva atómica **solo a la base local**:

   ```bash
   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 -f supabase/security-review/2026-12-22-atomic-stock-reservation-draft.sql
   ```

4. Ejecutá las pruebas pgTAP:

   ```bash
   supabase test db supabase/local-test/tests/checkout_idempotency.test.sql
   ```

5. Ejecutá las pruebas de concurrencia (reintento con la misma clave y dos compradores distintos por la última unidad):

   ```bash
   bash supabase/local-test/concurrency-smoke.sh
   ```

6. Al terminar, detené los servicios:

   ```bash
   supabase stop
   ```

Studio local: http://127.0.0.1:54323  
API local: http://127.0.0.1:54321  
Postgres local: 127.0.0.1:54322

## Automatización en GitHub

El workflow `.github/workflows/supabase-local-tests.yml` levanta un Supabase efímero en un runner de GitHub, aplica el baseline y el borrador únicamente a esa base temporal, ejecuta pgTAP y prueba dos escenarios simultáneos: reintentos con la misma clave y compradores con claves distintas compitiendo por la última unidad. Se ejecuta al cambiar archivos de `supabase/`, en pull requests y manualmente desde Actions.

El repositorio de pruebas es público y usa un runner Linux estándar; GitHub indica que esos runners son gratuitos para repositorios públicos. No se conecta al proyecto Supabase alojado ni requiere secretos. Si GitHub Actions está deshabilitado en la configuración del repositorio, habrá que habilitarlo para ver los resultados.

## Qué cubre la suite

- Creación de pedido y reserva de stock.
- Reintento con la misma clave UUID sin doble descuento.
- Un único pedido por clave de idempotencia.
- Descuento por transferencia calculado en servidor.
- Confirmación de un pedido ya reservado sin descontar otra vez.
- Cancelación con devolución de stock exactamente una vez.
- Compatibilidad con pedidos pendientes antiguos sin reserva.
- Rechazo de permisos basados únicamente en `user_metadata`.
- Rechazo de pedidos sin stock y ausencia de registros parciales.

## Importante

- El baseline es deliberadamente mínimo y contiene datos ficticios. No importa inventario, usuarios ni pedidos reales.
- El borrador SQL no se convierte en una migración de producción por este procedimiento.
- No ejecutes estos comandos con una URL remota ni agregues `--remote`, `--linked` o credenciales de producción.
- La suite pgTAP es secuencial; el script adicional prueba dos conexiones en paralelo con la misma clave y, luego, dos compradores con claves diferentes que compiten por una sola unidad. Debe crearse un solo pedido y el otro intento debe rechazarse por stock insuficiente.
- Este entorno no configura Turnstile ni despliega Edge Functions. La integración del navegador sigue desactivada hasta completar esa etapa.
