-- VOLT STORE — atomic stock reservation (DRAFT ONLY)
-- Do not execute against the shared Supabase project until the rollout is approved.
-- This migration is designed to preserve legacy orders:
--   stock_reserved=false for all existing rows.
-- New orders reserve stock immediately and set stock_reserved=true.
-- Confirming a reserved order must NOT decrement stock a second time.
-- Cancelling a reserved or confirmed order restores stock exactly once.

begin;

alter table public.orders
  add column if not exists stock_reserved boolean not null default false,
  add column if not exists idempotency_key uuid,
  add column if not exists payment_method text;

create unique index if not exists orders_idempotency_key_unique
  on public.orders (idempotency_key)
  where idempotency_key is not null;

create or replace function public.create_order_with_stock(
  p_idempotency_key uuid,
  p_customer_name text,
  p_phone text,
  p_delivery_method text,
  p_address text,
  p_notes text,
  p_payment_method text,
  p_items jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_requested jsonb;
  v_product record;
  v_product_id text;
  v_quantity integer;
  v_color text;
  v_subtotal numeric := 0;
  v_discount numeric := 0;
  v_total numeric := 0;
  v_verified_items jsonb := '[]'::jsonb;
  v_order_id uuid;
  v_count integer;
  v_unique_count integer;
  v_payment_label text;
  v_order_notes text;
  v_existing_order record;
  v_existing_subtotal numeric;
begin
  if p_idempotency_key is null then
    raise exception 'IDEMPOTENCY_KEY_REQUIRED';
  end if;

  if p_customer_name is null or length(btrim(p_customer_name)) not between 2 and 120 then
    raise exception 'INVALID_CUSTOMER_NAME';
  end if;
  if p_phone is null or length(btrim(p_phone)) not between 6 and 40 then
    raise exception 'INVALID_PHONE';
  end if;
  if p_delivery_method is null or p_delivery_method not in (
    'Retiro coordinado',
    'Envío local gratis (La Emilia)',
    'Envío nacional (costo a coordinar)'
  ) then
    raise exception 'INVALID_DELIVERY_METHOD';
  end if;
  if p_delivery_method <> 'Retiro coordinado'
     and (p_address is null or length(btrim(p_address)) < 5) then
    raise exception 'INVALID_DELIVERY_ADDRESS';
  end if;
  if p_payment_method is null or p_payment_method not in ('efectivo', 'transferencia') then
    raise exception 'INVALID_PAYMENT_METHOD';
  end if;
  if p_items is null
     or jsonb_typeof(p_items) is distinct from 'array'
     or jsonb_array_length(p_items) < 1
     or jsonb_array_length(p_items) > 20 then
    raise exception 'INVALID_ITEMS';
  end if;

  -- Requests sharing a key serialize here. A retry returns the first order
  -- without reserving stock again, even when the first HTTP response was lost.
  perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text, 0));

  select id, items, total, status, payment_method, stock_reserved
    into v_existing_order
  from public.orders
  where idempotency_key = p_idempotency_key
  for update;

  if found then
    select coalesce(sum(
      (item->>'unit_price')::numeric * (item->>'quantity')::integer
    ), 0)
      into v_existing_subtotal
    from jsonb_array_elements(coalesce(v_existing_order.items, '[]'::jsonb)) as e(item);

    return jsonb_build_object(
      'order_id', v_existing_order.id,
      'items', v_existing_order.items,
      'subtotal', v_existing_subtotal,
      'discount', v_existing_subtotal - v_existing_order.total,
      'total', v_existing_order.total,
      'payment_method', v_existing_order.payment_method,
      'status', v_existing_order.status,
      'stock_reserved', v_existing_order.stock_reserved,
      'replayed', true
    );
  end if;

  select count(*), count(distinct value->>'product_id')
    into v_count, v_unique_count
  from jsonb_array_elements(p_items) as e(value);

  if v_count <> v_unique_count then
    raise exception 'DUPLICATE_PRODUCT_IDS';
  end if;

  -- Deterministic lock order reduces deadlock risk for multi-item carts.
  for v_requested in
    select value
    from jsonb_array_elements(p_items) as e(value)
    order by value->>'product_id'
  loop
    v_product_id := nullif(btrim(v_requested->>'product_id'), '');
    v_quantity := (v_requested->>'quantity')::integer;
    v_color := left(coalesce(v_requested->>'color', ''), 60);

    if v_product_id is null or v_quantity is null or v_quantity < 1 or v_quantity > 20 then
      raise exception 'INVALID_ITEM';
    end if;

    select id, name, price, stock
      into v_product
    from public.products
    where id = v_product_id
    for update;

    if not found then
      raise exception 'PRODUCT_UNAVAILABLE';
    end if;
    if v_product.price is null or v_product.price <= 0 then
      raise exception 'PRODUCT_PRICE_UNAVAILABLE';
    end if;
    if v_product.stock is null or v_product.stock < v_quantity then
      raise exception 'STOCK_INSUFFICIENT';
    end if;

    update public.products
       set stock = stock - v_quantity,
           updated_at = now()
     where id = v_product.id;

    v_subtotal := v_subtotal + (v_product.price * v_quantity);
    v_verified_items := v_verified_items || jsonb_build_array(jsonb_build_object(
      'product_id', v_product.id,
      'product_name', v_product.name,
      'quantity', v_quantity,
      'unit_price', v_product.price,
      'color', v_color
    ));
  end loop;

  if v_subtotal <= 0 or v_subtotal > 1000000000 then
    raise exception 'INVALID_ORDER_TOTAL';
  end if;

  v_payment_label := case
    when p_payment_method = 'transferencia' then 'Transferencia'
    else 'Efectivo'
  end;
  if p_payment_method = 'transferencia' then
    v_discount := round(v_subtotal * 0.10);
  end if;
  v_total := v_subtotal - v_discount;
  v_order_notes := 'Medio de pago: ' || v_payment_label ||
    case when nullif(btrim(coalesce(p_notes, '')), '') is not null
      then ' | Aclaraciones: ' || left(btrim(p_notes), 1000)
      else ''
    end;

  insert into public.orders (
    customer_name, phone, delivery_method, address, notes,
    items, total, status, stock_reserved, idempotency_key, payment_method
  )
  values (
    btrim(p_customer_name), btrim(p_phone), p_delivery_method,
    nullif(btrim(coalesce(p_address, '')), ''), v_order_notes,
    v_verified_items, v_total, 'pending', true, p_idempotency_key, p_payment_method
  )
  returning id into v_order_id;

  return jsonb_build_object(
    'order_id', v_order_id,
    'items', v_verified_items,
    'subtotal', v_subtotal,
    'discount', v_discount,
    'total', v_total,
    'payment_method', v_payment_label,
    'stock_reserved', true,
    'status', 'pending',
    'replayed', false
  );
end;
$$;

-- The Edge Function uses the server-side secret role to call this function.
-- No browser role can execute this privileged stock/order transaction.
revoke all on function public.create_order_with_stock(uuid, text, text, text, text, text, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.create_order_with_stock(uuid, text, text, text, text, text, text, jsonb)
  to service_role;

-- Keep compatibility with orders created before stock reservation existed.
-- Admin RPCs below require app_metadata.role = 'store_admin'. Set this claim
-- only through a trusted server-side/admin process after verifying the owner account.
-- Do not use user_metadata: the user can edit that field.
create or replace function public.confirm_order(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path = 'public'
as $function$
declare
  v_order record;
  v_item jsonb;
  v_product_id text;
  v_quantity integer;
  v_updated integer;
begin
  -- Only server-managed app_metadata can grant store-admin privileges.
  -- user_metadata is deliberately not trusted because users can edit it.
  if coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'store_admin' then
    raise exception 'No autorizado';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id
  for update;

  if not found then raise exception 'Pedido no encontrado'; end if;
  if v_order.status <> 'pending' then raise exception 'El pedido ya fue procesado'; end if;

  -- Legacy pending orders did not reserve stock at checkout.
  if not coalesce(v_order.stock_reserved, false) then
    for v_item in
      select value from jsonb_array_elements(v_order.items) as items(value)
    loop
      v_product_id := v_item->>'product_id';
      v_quantity := (v_item->>'quantity')::integer;
      if v_quantity is null or v_quantity <= 0 then raise exception 'Cantidad inválida'; end if;

      update public.products
         set stock = stock - v_quantity,
             updated_at = now()
       where id = v_product_id and stock >= v_quantity;
      get diagnostics v_updated = row_count;
      if v_updated = 0 then
        raise exception 'Stock insuficiente para el producto %', v_product_id;
      end if;
    end loop;
  end if;

  update public.orders set status = 'confirmed' where id = p_order_id;
end;
$function$;

create or replace function public.cancel_order(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path = 'public'
as $function$
declare
  v_order record;
  v_item jsonb;
  v_product_id text;
  v_quantity integer;
  v_updated integer;
begin
  -- Only server-managed app_metadata can grant store-admin privileges.
  -- user_metadata is deliberately not trusted because users can edit it.
  if coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'store_admin' then
    raise exception 'No autorizado';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id
  for update;

  if not found then raise exception 'Pedido no encontrado'; end if;
  if v_order.status = 'cancelled' then raise exception 'El pedido ya está cancelado'; end if;

  -- Restore stock for a new pending reservation or for any confirmed order.
  -- Legacy pending orders had not yet reduced stock, so they need no restoration.
  if v_order.status = 'confirmed'
     or (v_order.status = 'pending' and coalesce(v_order.stock_reserved, false)) then
    for v_item in
      select value from jsonb_array_elements(v_order.items) as items(value)
    loop
      v_product_id := v_item->>'product_id';
      v_quantity := (v_item->>'quantity')::integer;
      if v_quantity is null or v_quantity <= 0 then raise exception 'Cantidad inválida'; end if;

      update public.products
         set stock = stock + v_quantity,
             updated_at = now()
       where id = v_product_id;
      get diagnostics v_updated = row_count;
      if v_updated = 0 then
        raise exception 'No se encontró el producto %', v_product_id;
      end if;
    end loop;
  elsif v_order.status <> 'pending' then
    raise exception 'Estado de pedido no válido';
  end if;

  update public.orders
     set status = 'cancelled',
         stock_reserved = false
   where id = p_order_id;
end;
$function$;

-- Admin order actions are callable only by authenticated sessions; the function
-- body additionally requires the server-managed app_metadata role claim.
revoke all on function public.confirm_order(uuid) from public, anon;
revoke all on function public.cancel_order(uuid) from public, anon;
grant execute on function public.confirm_order(uuid) to authenticated;
grant execute on function public.cancel_order(uuid) to authenticated;

commit;

-- Deployment checklist:
-- 1) Assign app_metadata.role = 'store_admin' only to the verified owner; test an ordinary user is rejected.
-- 2) Apply this SQL only to a dedicated test database after backup.
-- 3) Deploy the create-order Edge Function with TURNSTILE_SECRET_KEY configured.
-- 4) Connect the test checkout to functions.invoke and send captcha_token.
-- 5) Test two concurrent checkouts for the last unit; only one must succeed.
-- 6) Test pending cancellation restores once, confirmation does not deduct again,
--    and confirmed cancellation restores once.
