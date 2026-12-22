#!/usr/bin/env bash
set -euo pipefail

DB_URL="${VOLT_LOCAL_DATABASE_URL:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}"
KEY="00000000-0000-4000-8000-000000000100"
OUT_A="$(mktemp)"
OUT_B="$(mktemp)"
OUT_C="$(mktemp)"
OUT_D="$(mktemp)"
ERR_C="$(mktemp)"
ERR_D="$(mktemp)"
trap 'rm -f "$OUT_A" "$OUT_B" "$OUT_C" "$OUT_D" "$ERR_C" "$ERR_D"' EXIT

# This script is local-only. It refuses any host other than loopback.
DB_HOST="$(python3 -c 'import sys,urllib.parse; print(urllib.parse.urlparse(sys.argv[1]).hostname or "")' "$DB_URL")"
if [[ "$DB_HOST" != "127.0.0.1" && "$DB_HOST" != "localhost" && "$DB_HOST" != "::1" ]]; then
  echo "Refusing to run: database host is not loopback ($DB_HOST)." >&2
  exit 2
fi

psql "$DB_URL" -v ON_ERROR_STOP=1 -c "
  delete from public.orders where idempotency_key = '$KEY'::uuid;
  insert into public.products (id, brand, name, price, stock)
  values ('local-race', 'TEST', 'Producto carrera', 1000, 1)
  on conflict (id) do update set price = 1000, stock = 1;
" >/dev/null

SQL="select public.create_order_with_stock(
  '$KEY'::uuid,
  'Cliente concurrente',
  '3364000000',
  'Retiro coordinado',
  null,
  null,
  'efectivo',
  '[{\"product_id\":\"local-race\",\"quantity\":1,\"color\":\"\"}]'::jsonb
);"

psql "$DB_URL" -X -A -t -v ON_ERROR_STOP=1 -c "$SQL" >"$OUT_A" &
PID_A=$!
psql "$DB_URL" -X -A -t -v ON_ERROR_STOP=1 -c "$SQL" >"$OUT_B" &
PID_B=$!
wait "$PID_A"
wait "$PID_B"

COUNT="$(psql "$DB_URL" -X -A -t -v ON_ERROR_STOP=1 -c "select count(*) from public.orders where idempotency_key = '$KEY'::uuid;")"
STOCK="$(psql "$DB_URL" -X -A -t -v ON_ERROR_STOP=1 -c "select stock from public.products where id = 'local-race';")"

if [[ "$COUNT" != "1" || "$STOCK" != "0" ]]; then
  echo "FAIL: expected one order and stock 0; got orders=$COUNT stock=$STOCK" >&2
  cat "$OUT_A" "$OUT_B" >&2
  exit 1
fi

if ! grep -q '"replayed": false' "$OUT_A" "$OUT_B" || ! grep -q '"replayed": true' "$OUT_A" "$OUT_B"; then
  echo "FAIL: expected one new response and one replay response." >&2
  cat "$OUT_A" "$OUT_B" >&2
  exit 1
fi

echo "PASS: concurrent same-key requests produced one order and reserved the last unit once."

# Different idempotency keys must still serialize on the product row. Exactly
# one buyer may reserve the final unit; the other request must fail cleanly.
KEY_C="00000000-0000-4000-8000-000000000101"
KEY_D="00000000-0000-4000-8000-000000000102"
psql "$DB_URL" -v ON_ERROR_STOP=1 -c "
  delete from public.orders
   where idempotency_key in ('$KEY_C'::uuid, '$KEY_D'::uuid);
  insert into public.products (id, brand, name, price, stock)
  values ('local-race-distinct', 'TEST', 'Producto última unidad', 1500, 1)
  on conflict (id) do update set price = 1500, stock = 1;
" >/dev/null

SQL_C="select public.create_order_with_stock(
  '$KEY_C'::uuid,
  'Comprador A',
  '3364000001',
  'Retiro coordinado',
  null,
  null,
  'efectivo',
  jsonb_build_array(jsonb_build_object('product_id','local-race-distinct','quantity',1,'color',''))
);"
SQL_D="select public.create_order_with_stock(
  '$KEY_D'::uuid,
  'Comprador B',
  '3364000002',
  'Retiro coordinado',
  null,
  null,
  'efectivo',
  jsonb_build_array(jsonb_build_object('product_id','local-race-distinct','quantity',1,'color',''))
);"

psql "$DB_URL" -X -A -t -v ON_ERROR_STOP=1 -c "$SQL_C" >"$OUT_C" 2>"$ERR_C" &
PID_C=$!
psql "$DB_URL" -X -A -t -v ON_ERROR_STOP=1 -c "$SQL_D" >"$OUT_D" 2>"$ERR_D" &
PID_D=$!
set +e
wait "$PID_C"
STATUS_C=$?
wait "$PID_D"
STATUS_D=$?
set -e

COUNT_DISTINCT="$(psql "$DB_URL" -X -A -t -v ON_ERROR_STOP=1 -c "
  select count(*) from public.orders
   where idempotency_key in ('$KEY_C'::uuid, '$KEY_D'::uuid);
")"
STOCK_DISTINCT="$(psql "$DB_URL" -X -A -t -v ON_ERROR_STOP=1 -c "
  select stock from public.products where id = 'local-race-distinct';
")"

if ! { [[ "$STATUS_C" -eq 0 && "$STATUS_D" -ne 0 ]] || [[ "$STATUS_C" -ne 0 && "$STATUS_D" -eq 0 ]]; }; then
  echo "FAIL: expected exactly one distinct-key request to succeed; statuses=$STATUS_C,$STATUS_D" >&2
  cat "$OUT_C" "$OUT_D" "$ERR_C" "$ERR_D" >&2
  exit 1
fi
if [[ "$COUNT_DISTINCT" != "1" || "$STOCK_DISTINCT" != "0" ]] || ! grep -q 'STOCK_INSUFFICIENT' "$ERR_C" "$ERR_D"; then
  echo "FAIL: competing buyers must create one order, reserve one unit, and reject the loser for insufficient stock." >&2
  echo "orders=$COUNT_DISTINCT stock=$STOCK_DISTINCT" >&2
  cat "$OUT_C" "$OUT_D" "$ERR_C" "$ERR_D" >&2
  exit 1
fi

echo "PASS: different-key buyers competing for the last unit produced one order; the other was rejected."
