-- VOLT STORE local-only test baseline.
-- Run ONLY against the local database started by "supabase start".
-- This intentionally creates a minimal schema matching the current shared
-- products/orders table columns used by the checkout draft. No live data copied.

create table public.products (
  id text primary key,
  brand text not null default '',
  name text not null,
  cat text,
  price numeric not null default 0,
  stock integer not null default 0,
  description text,
  image text,
  colors jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  customer_name text not null,
  phone text not null,
  delivery_method text not null,
  address text,
  notes text,
  items jsonb not null,
  total numeric not null,
  status text not null default 'pending',
  created_at timestamptz not null default now()
);

alter table public.products enable row level security;
alter table public.orders enable row level security;
