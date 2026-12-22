#!/usr/bin/env bash
set -euo pipefail

DB_URL="${VOLT_LOCAL_DATABASE_URL:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}"
KEY="00000000-0000-4000-8000-000000000100"
OUT_A="$(mktemp)"
OUT_B="$(mktemp)"
trap 'rm -f "$OUT_A" "$OUT_B"' EXIT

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
