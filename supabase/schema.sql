-- Lamsa Khaleejia: production-ready starting schema
-- Run this file in Supabase SQL Editor for the NEW Lamsa Khaleejia project.
create extension if not exists pgcrypto;

create table if not exists public.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.suppliers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  contact_name text,
  phone text,
  whatsapp text,
  city text,
  notes text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  sku text unique not null,
  name text not null,
  category text not null default 'يومية',
  description text,
  price_usd numeric(10,2) not null check (price_usd >= 0),
  image_url text,
  active boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Supplier assignment is deliberately private; never expose this table to anon customers.
create table if not exists public.product_supplier_map (
  product_id uuid primary key references public.products(id) on delete cascade,
  supplier_id uuid not null references public.suppliers(id),
  supplier_sku text,
  wholesale_cost_usd numeric(10,2) check (wholesale_cost_usd is null or wholesale_cost_usd >= 0),
  availability_note text,
  updated_at timestamptz not null default now()
);

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number bigint generated always as identity unique,
  customer_name text not null,
  customer_phone text not null,
  delivery_address text not null,
  notes text,
  status text not null default 'new' check (status in ('new','confirmed','purchased','shipped','delivered','cancelled')),
  total_usd numeric(10,2) not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_sku text not null,
  product_name text not null,
  supplier_id uuid references public.suppliers(id) on delete set null,
  supplier_name_snapshot text,
  supplier_sku text,
  size text not null,
  color text not null,
  quantity integer not null check (quantity between 1 and 20),
  unit_price_usd numeric(10,2) not null check (unit_price_usd >= 0),
  wholesale_cost_usd numeric(10,2),
  created_at timestamptz not null default now()
);

create index if not exists orders_created_at_idx on public.orders(created_at desc);
create index if not exists orders_status_idx on public.orders(status);
create index if not exists order_items_order_id_idx on public.order_items(order_id);
create index if not exists products_active_idx on public.products(active);

alter table public.admin_users enable row level security;
alter table public.suppliers enable row level security;
alter table public.products enable row level security;
alter table public.product_supplier_map enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;

-- Admin check is evaluated inside the database.
create or replace function public.is_lamsa_admin()
returns boolean language sql stable security definer
set search_path = public
as $$
  select exists(select 1 from public.admin_users where user_id = auth.uid());
$$;

-- Customers can only read active catalogue items. Supplier assignments are never public.
drop policy if exists "Public can view active products" on public.products;
create policy "Public can view active products" on public.products
for select to anon, authenticated using (active = true);

drop policy if exists "Admins manage products" on public.products;
create policy "Admins manage products" on public.products
for all to authenticated using (public.is_lamsa_admin()) with check (public.is_lamsa_admin());

drop policy if exists "Admins manage suppliers" on public.suppliers;
create policy "Admins manage suppliers" on public.suppliers
for all to authenticated using (public.is_lamsa_admin()) with check (public.is_lamsa_admin());

drop policy if exists "Admins manage supplier map" on public.product_supplier_map;
create policy "Admins manage supplier map" on public.product_supplier_map
for all to authenticated using (public.is_lamsa_admin()) with check (public.is_lamsa_admin());

drop policy if exists "Admins view orders" on public.orders;
create policy "Admins view orders" on public.orders
for all to authenticated using (public.is_lamsa_admin()) with check (public.is_lamsa_admin());

drop policy if exists "Admins view order items" on public.order_items;
create policy "Admins view order items" on public.order_items
for all to authenticated using (public.is_lamsa_admin()) with check (public.is_lamsa_admin());

-- Customers submit orders only through this RPC. Supplier identity is resolved server-side.
create or replace function public.place_lamsa_order(
  p_customer_name text,
  p_customer_phone text,
  p_delivery_address text,
  p_notes text,
  p_items jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order_id uuid;
  v_total numeric(10,2) := 0;
  v_item jsonb;
  v_product public.products%rowtype;
  v_map public.product_supplier_map%rowtype;
  v_supplier_name text;
  v_qty integer;
  v_size text;
  v_color text;
begin
  if length(trim(coalesce(p_customer_name,''))) < 2 then raise exception 'يرجى إدخال الاسم'; end if;
  if length(trim(coalesce(p_customer_phone,''))) < 7 then raise exception 'يرجى إدخال رقم هاتف صحيح'; end if;
  if length(trim(coalesce(p_delivery_address,''))) < 5 then raise exception 'يرجى إدخال العنوان'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) < 1 or jsonb_array_length(p_items) > 30 then
    raise exception 'السلة غير صالحة';
  end if;

  insert into public.orders(customer_name, customer_phone, delivery_address, notes)
  values (trim(p_customer_name), trim(p_customer_phone), trim(p_delivery_address), nullif(trim(coalesce(p_notes,'')), ''))
  returning id into v_order_id;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    select * into v_product from public.products
    where id = (v_item->>'product_id')::uuid and active = true;
    if not found then raise exception 'أحد المنتجات لم يعد متاحاً'; end if;

    select * into v_map from public.product_supplier_map where product_id = v_product.id;
    if not found then raise exception 'هذا المنتج غير مربوط بمورد بعد'; end if;

    select name into v_supplier_name from public.suppliers where id = v_map.supplier_id and active = true;
    if not found then raise exception 'المورد المرتبط بهذا المنتج غير متاح'; end if;

    v_qty := greatest(1, least(20, coalesce((v_item->>'quantity')::integer,1)));
    v_size := left(trim(coalesce(v_item->>'size','')),30);
    v_color := left(trim(coalesce(v_item->>'color','')),40);
    if v_size = '' or v_color = '' then raise exception 'يرجى تحديد المقاس واللون'; end if;

    insert into public.order_items(
      order_id, product_id, product_sku, product_name, supplier_id,
      supplier_name_snapshot, supplier_sku, size, color, quantity,
      unit_price_usd, wholesale_cost_usd
    ) values (
      v_order_id, v_product.id, v_product.sku, v_product.name, v_map.supplier_id,
      v_supplier_name, v_map.supplier_sku, v_size, v_color, v_qty,
      v_product.price_usd, v_map.wholesale_cost_usd
    );
    v_total := v_total + (v_product.price_usd * v_qty);
  end loop;

  update public.orders set total_usd = v_total where id = v_order_id;
  return jsonb_build_object('success', true, 'order_id', v_order_id,
    'order_number', (select order_number from public.orders where id = v_order_id));
end;
$$;

revoke all on function public.place_lamsa_order(text,text,text,text,jsonb) from public;
grant execute on function public.place_lamsa_order(text,text,text,text,jsonb) to anon, authenticated;

-- Prevent customers from reading orders or private supplier information.
revoke all on public.admin_users from anon, authenticated;
revoke all on public.suppliers from anon;
revoke all on public.product_supplier_map from anon;
revoke all on public.orders from anon;
revoke all on public.order_items from anon;

-- After creating your admin user in Supabase Authentication, run:
-- insert into public.admin_users(user_id)
-- select id from auth.users where email = 'YOUR_ADMIN_EMAIL';
