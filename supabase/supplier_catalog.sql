-- لمسة خليجية: جدول مركزي لمنتجات الموردين
-- شغّل هذا الملف مرة واحدة في Supabase Dashboard > SQL Editor.
create table if not exists public.supplier_catalog_products (
  id text primary key,
  name text not null,
  department text not null default 'عبايات',
  category text not null default 'أخرى',
  price numeric(12,2) not null default 0 check (price >= 0),
  description text not null default '',
  image_url text not null,
  supplier_name text not null default '',
  supplier_catalog text not null default '',
  price_type text not null default 'published_retail_price',
  updated_at timestamptz not null default now()
);

create index if not exists supplier_catalog_products_department_idx
  on public.supplier_catalog_products (department);

alter table public.supplier_catalog_products enable row level security;

drop policy if exists "Supplier catalogue is visible to everyone" on public.supplier_catalog_products;
create policy "Supplier catalogue is visible to everyone"
  on public.supplier_catalog_products for select
  to anon, authenticated
  using (true);

drop policy if exists "Only admins manage supplier catalogue" on public.supplier_catalog_products;
create policy "Only admins manage supplier catalogue"
  on public.supplier_catalog_products for all
  to authenticated
  using ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin')
  with check ((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin');

grant select on public.supplier_catalog_products to anon, authenticated;
grant insert, update, delete on public.supplier_catalog_products to authenticated;
