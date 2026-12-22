-- VOLT STORE — borrador de endurecimiento de seguridad
-- Fecha: 2026-12-22
-- IMPORTANTE: NO EJECUTAR DIRECTAMENTE EN PRODUCCION.
-- La instancia Supabase actual es compartida por la web de pruebas y la principal.
-- Revisar y aprobar este SQL antes de aplicarlo.

begin;

-- 1) Limitar la lectura de pedidos al UID que ya protege las operaciones de productos.
drop policy if exists "Admins can read orders" on public.orders;
create policy "Only store admin can read orders"
on public.orders
for select
to authenticated
using ((select auth.uid()) = '4a30f688-a013-4f83-b9f5-efbd611d854e'::uuid);

-- 2) Endurecer confirm_order: solo el administrador puede ejecutar la operación.
create or replace function public.confirm_order(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog
as $function$
declare
  v_order record;
  v_item jsonb;
  v_product_id text;
  v_quantity integer;
  v_updated integer;
begin
  if auth.uid() is distinct from '4a30f688-a013-4f83-b9f5-efbd611d854e'::uuid then
    raise exception 'No autorizado';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id
  for update;

  if not found then
    raise exception 'Pedido no encontrado';
  end if;

  if v_order.status <> 'pending' then
    raise exception 'El pedido ya fue procesado';
  end if;

  for v_item in
    select * from pg_catalog.jsonb_array_elements(v_order.items)
  loop
    v_product_id := v_item->>'product_id';
    v_quantity := (v_item->>'quantity')::integer;

    if v_product_id is null or v_product_id = '' or v_quantity is null or v_quantity <= 0 then
      raise exception 'Datos de producto o cantidad inválidos';
    end if;

    update public.products
    set stock = stock - v_quantity
    where id::text = v_product_id
      and stock >= v_quantity;

    get diagnostics v_updated = row_count;

    if v_updated = 0 then
      raise exception 'Stock insuficiente o producto inexistente: %', v_product_id;
    end if;
  end loop;

  update public.orders
  set status = 'confirmed'
  where id = p_order_id;
end;
$function$;

-- 3) Endurecer cancel_order: solo el administrador puede ejecutar la operación.
create or replace function public.cancel_order(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog
as $function$
declare
  v_order record;
  v_item jsonb;
  v_product_id text;
  v_quantity integer;
  v_updated integer;
begin
  if auth.uid() is distinct from '4a30f688-a013-4f83-b9f5-efbd611d854e'::uuid then
    raise exception 'No autorizado';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id
  for update;

  if not found then
    raise exception 'Pedido no encontrado';
  end if;

  if v_order.status = 'cancelled' then
    raise exception 'El pedido ya está cancelado';
  end if;

  if v_order.status = 'pending' then
    update public.orders
    set status = 'cancelled'
    where id = p_order_id;
    return;
  end if;

  if v_order.status <> 'confirmed' then
    raise exception 'Estado de pedido no válido';
  end if;

  for v_item in
    select * from pg_catalog.jsonb_array_elements(v_order.items)
  loop
    v_product_id := v_item->>'product_id';
    v_quantity := (v_item->>'quantity')::integer;

    if v_product_id is null or v_product_id = '' or v_quantity is null or v_quantity <= 0 then
      raise exception 'Datos de producto o cantidad inválidos';
    end if;

    update public.products
    set stock = stock + v_quantity
    where id::text = v_product_id;

    get diagnostics v_updated = row_count;

    if v_updated = 0 then
      raise exception 'No se encontró el producto %', v_product_id;
    end if;
  end loop;

  update public.orders
  set status = 'cancelled'
  where id = p_order_id;
end;
$function$;

-- Las funciones quedan ejecutables por authenticated, pero validan internamente
-- que el usuario sea el administrador. No se concede ejecución a anon ni PUBLIC.
revoke all on function public.confirm_order(uuid) from public, anon;
revoke all on function public.cancel_order(uuid) from public, anon;
grant execute on function public.confirm_order(uuid) to authenticated;
grant execute on function public.cancel_order(uuid) to authenticated;

-- 4) Optimizar evaluación de las políticas de productos (advertencia de rendimiento).
drop policy if exists "Admin can delete products" on public.products;
create policy "Admin can delete products"
on public.products for delete to authenticated
using ((select auth.uid()) = '4a30f688-a013-4f83-b9f5-efbd611d854e'::uuid);

drop policy if exists "Admin can insert products" on public.products;
create policy "Admin can insert products"
on public.products for insert to authenticated
with check ((select auth.uid()) = '4a30f688-a013-4f83-b9f5-efbd611d854e'::uuid);

drop policy if exists "Admin can update products" on public.products;
create policy "Admin can update products"
on public.products for update to authenticated
using ((select auth.uid()) = '4a30f688-a013-4f83-b9f5-efbd611d854e'::uuid)
with check ((select auth.uid()) = '4a30f688-a013-4f83-b9f5-efbd611d854e'::uuid);

-- 5) Permisos mínimos a nivel de tabla.
-- IMPORTANTE: este bloque retira el INSERT directo de pedidos.
-- NO APLICAR hasta que el checkout de la web use la Edge Function create-order
-- validada y desplegada; de lo contrario, los clientes no podrán comprar.
revoke all on table public.orders from anon, authenticated;
grant select on table public.orders to authenticated;

-- Productos: lectura pública; escrituras solamente para usuarios autenticados
-- que además superen las políticas RLS de administrador anteriores.
revoke all on table public.products from anon, authenticated;
grant select on table public.products to anon, authenticated;
grant insert, update, delete on table public.products to authenticated;

commit;

-- PENDIENTE ANTES DE PRODUCCION:
-- La política "Public can create orders" debe eliminarse al activar el checkout seguro.
-- El checkout actual envía items, total y status desde el navegador.
-- Debe reemplazarse por la Edge Function create-order, que consulta precios/stock
-- desde products, calcula el total en servidor y valida cantidades, entrega y campos.
-- También conviene agregar protección anti-spam/rate limit y CAPTCHA.
-- Activar "Leaked Password Protection" en Supabase Auth (Dashboard).
