select plan(25);

insert into public.products (id, brand, name, price, stock)
values
  ('local-case', 'TEST', 'Producto de prueba', 10000, 5),
  ('local-empty', 'TEST', 'Producto sin stock', 5000, 0);

-- First checkout reserves two units and applies the transfer discount server-side.
select lives_ok(
  $$select public.create_order_with_stock(
    '00000000-0000-4000-8000-000000000001'::uuid,
    'Cliente de prueba',
    '3364000000',
    'Retiro coordinado',
    null,
    'Prueba local',
    'transferencia',
    '[{"product_id":"local-case","quantity":2,"color":"Negro"}]'::jsonb
  )$$,
  'el primer checkout crea un pedido'
);

select is(
  (select stock from public.products where id = 'local-case'),
  3,
  'la primera compra reserva dos unidades'
);

-- A retry with the same UUID must return the existing order, not reserve again.
select lives_ok(
  $$select public.create_order_with_stock(
    '00000000-0000-4000-8000-000000000001'::uuid,
    'Cliente de prueba',
    '3364000000',
    'Retiro coordinado',
    null,
    'Prueba local',
    'transferencia',
    '[{"product_id":"local-case","quantity":2,"color":"Negro"}]'::jsonb
  )$$,
  'el reintento con la misma clave devuelve el pedido previo'
);

select is(
  (select stock from public.products where id = 'local-case'),
  3,
  'el reintento no descuenta stock por segunda vez'
);

select is(
  (select count(*)::integer from public.orders
   where idempotency_key = '00000000-0000-4000-8000-000000000001'::uuid),
  1,
  'la clave de idempotencia identifica un solo pedido'
);

select is(
  (select total from public.orders
   where idempotency_key = '00000000-0000-4000-8000-000000000001'::uuid),
  18000::numeric,
  'el descuento del 10 por ciento se calcula en el servidor'
);

select is(
  (select payment_method from public.orders
   where idempotency_key = '00000000-0000-4000-8000-000000000001'::uuid),
  'transferencia',
  'el medio de pago queda registrado'
);

-- A reserved order can be confirmed without a second stock deduction.
select lives_ok(
  format(
    $sql$do $do$
    begin
      perform set_config(
        'request.jwt.claims',
        '{"role":"authenticated","app_metadata":{"role":"store_admin"}}',
        true
      );
      perform public.confirm_order(%L::uuid);
    end
    $do$$sql$,
    (select id from public.orders
     where idempotency_key = '00000000-0000-4000-8000-000000000001'::uuid)
  ),
  'el administrador confirma el pedido reservado'
);

select is(
  (select stock from public.products where id = 'local-case'),
  3,
  'confirmar un pedido reservado no vuelve a descontar stock'
);

select is(
  (select status from public.orders
   where idempotency_key = '00000000-0000-4000-8000-000000000001'::uuid),
  'confirmed',
  'el pedido queda confirmado'
);

select lives_ok(
  format(
    $sql$do $do$
    begin
      perform set_config(
        'request.jwt.claims',
        '{"role":"authenticated","app_metadata":{"role":"store_admin"}}',
        true
      );
      perform public.cancel_order(%L::uuid);
    end
    $do$$sql$,
    (select id from public.orders
     where idempotency_key = '00000000-0000-4000-8000-000000000001'::uuid)
  ),
  'el administrador cancela el pedido confirmado'
);

select is(
  (select stock from public.products where id = 'local-case'),
  5,
  'cancelar devuelve exactamente las dos unidades'
);

select throws_ok(
  format(
    $sql$do $do$
    begin
      perform set_config(
        'request.jwt.claims',
        '{"role":"authenticated","app_metadata":{"role":"store_admin"}}',
        true
      );
      perform public.cancel_order(%L::uuid);
    end
    $do$$sql$,
    (select id from public.orders
     where idempotency_key = '00000000-0000-4000-8000-000000000001'::uuid)
  ),
  'P0001',
  'El pedido ya está cancelado',
  'una segunda cancelación no devuelve stock nuevamente'
);

-- Legacy pending orders did not reserve stock at checkout.
select lives_ok(
  $$insert into public.orders
    (customer_name, phone, delivery_method, items, total, status)
    values (
      'Cliente legado',
      '3364000000',
      'Retiro coordinado',
      '[{"product_id":"local-case","product_name":"Producto de prueba","quantity":1,"unit_price":10000,"color":""}]'::jsonb,
      10000,
      'pending'
    )$$,
  'se puede preparar un pedido legado pendiente'
);

select lives_ok(
  $sql$do $do$
  begin
    perform set_config(
      'request.jwt.claims',
      '{"role":"authenticated","app_metadata":{"role":"store_admin"}}',
      true
    );
    perform public.confirm_order(
      (select id from public.orders where customer_name = 'Cliente legado')
    );
  end
  $do$$sql$,
  'confirmar un pedido legado descuenta stock en ese momento'
);

select is(
  (select stock from public.products where id = 'local-case'),
  4,
  'el pedido legado confirmado descuenta una unidad'
);

select lives_ok(
  $sql$do $do$
  begin
    perform set_config(
      'request.jwt.claims',
      '{"role":"authenticated","app_metadata":{"role":"store_admin"}}',
      true
    );
    perform public.cancel_order(
      (select id from public.orders where customer_name = 'Cliente legado')
    );
  end
  $do$$sql$,
  'cancelar un pedido legado confirmado devuelve stock'
);

select is(
  (select stock from public.products where id = 'local-case'),
  5,
  'el stock legado vuelve a su valor inicial'
);

-- A user-editable user_metadata claim must not grant administrator rights.
select lives_ok(
  $$select public.create_order_with_stock(
    '00000000-0000-4000-8000-000000000002'::uuid,
    'Cliente sin permisos',
    '3364000000',
    'Retiro coordinado',
    null,
    null,
    'efectivo',
    '[{"product_id":"local-case","quantity":1,"color":""}]'::jsonb
  )$$,
  'se crea un pedido de prueba para comprobar permisos'
);

select throws_ok(
  format(
    $sql$do $do$
    begin
      perform set_config(
        'request.jwt.claims',
        '{"role":"authenticated","user_metadata":{"role":"store_admin"}}',
        true
      );
      perform public.confirm_order(%L::uuid);
    end
    $do$$sql$,
    (select id from public.orders
     where idempotency_key = '00000000-0000-4000-8000-000000000002'::uuid)
  ),
  'P0001',
  'No autorizado',
  'user_metadata no concede permisos administrativos'
);

select is(
  (select status from public.orders
   where idempotency_key = '00000000-0000-4000-8000-000000000002'::uuid),
  'pending',
  'el pedido permanece pendiente tras el rechazo'
);

select lives_ok(
  format(
    $sql$do $do$
    begin
      perform set_config(
        'request.jwt.claims',
        '{"role":"authenticated","app_metadata":{"role":"store_admin"}}',
        true
      );
      perform public.cancel_order(%L::uuid);
    end
    $do$$sql$,
    (select id from public.orders
     where idempotency_key = '00000000-0000-4000-8000-000000000002'::uuid)
  ),
  'el administrador puede cancelar el pedido reservado de prueba'
);

select is(
  (select stock from public.products where id = 'local-case'),
  5,
  'la cancelación del pedido pendiente devuelve su reserva'
);

-- An insufficient-stock failure must roll back without inserting an order.
select throws_ok(
  $$select public.create_order_with_stock(
    '00000000-0000-4000-8000-000000000003'::uuid,
    'Cliente sin stock',
    '3364000000',
    'Retiro coordinado',
    null,
    null,
    'efectivo',
    '[{"product_id":"local-empty","quantity":1,"color":""}]'::jsonb
  )$$,
  'P0001',
  'STOCK_INSUFFICIENT',
  'una compra sin stock se rechaza'
);

select is(
  (select count(*)::integer from public.orders
   where idempotency_key = '00000000-0000-4000-8000-000000000003'::uuid),
  0,
  'un fallo por stock no deja un pedido parcial'
);

select * from finish();

