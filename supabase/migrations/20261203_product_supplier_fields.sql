-- Supplier metadata for each store product.
-- Run once in the Supabase SQL Editor for project zonohlmodisspqnefdrr.
ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS supplier_name text,
  ADD COLUMN IF NOT EXISTS supplier_catalog text;

COMMENT ON COLUMN public.products.supplier_name IS 'Supplier assigned by store admin; never triggers automatic supplier ordering.';
COMMENT ON COLUMN public.products.supplier_catalog IS 'Supplier catalogue URL shown only in the store admin order details.';
