-- ============================================================
-- Project: Lens Reconciliation MVP
-- Purpose: Safe, idempotent schema initialization & evolution
-- DB: PostgreSQL
-- Notes:
--   - No DROP TABLE
--   - Can be executed multiple times safely
--   - Handles schema evolution (e.g. add columns, type changes)
--   - Core entity: one lens per serial number
-- ============================================================

BEGIN;

-- ------------------------------------------------------------
-- 1. Company, supplier, site, and type tables
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.company (
    id SERIAL PRIMARY KEY,
    name VARCHAR(200) NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS public.supplier (
    id SERIAL PRIMARY KEY,
    name VARCHAR(200) NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS public.site (
    id SERIAL PRIMARY KEY,
    name VARCHAR(200) NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS public.lens_type (
    id SERIAL PRIMARY KEY,
    name VARCHAR(200) NOT NULL,
    company_id INTEGER NOT NULL REFERENCES public.company(id)
);

CREATE INDEX IF NOT EXISTS idx_lens_type_company_id ON public.lens_type(company_id);
CREATE INDEX IF NOT EXISTS idx_lens_type_name ON public.lens_type(name);
CREATE INDEX IF NOT EXISTS idx_site_name ON public.site(name);

-- ------------------------------------------------------------
-- 2. Core table: lens
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.lens (
    id SERIAL PRIMARY KEY,

    -- One SN = one lens
    serial_number VARCHAR(100) NOT NULL,

    -- Status flags
    is_used BOOLEAN NOT NULL DEFAULT FALSE,
    is_matched BOOLEAN NOT NULL DEFAULT FALSE,
    used_date DATE,

    -- Lens attributes
    type_id INTEGER REFERENCES public.lens_type(id),
    power TEXT,

    -- Provenance / receiving info
    received_date DATE NOT NULL DEFAULT CURRENT_DATE,
    site_id INTEGER,
    move_from_clinic TEXT,
    invoice_id INTEGER
);

-- ------------------------------------------------------------
-- 2. Ensure UNIQUE constraint on serial_number
-- ------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'uq_lens_serial_number'
    ) THEN
        ALTER TABLE public.lens
        ADD CONSTRAINT uq_lens_serial_number
        UNIQUE (serial_number);
    END IF;
END $$;

-- ------------------------------------------------------------
-- 3. Ensure received_date and used_date exist (for teammates with older DBs)
-- ------------------------------------------------------------
ALTER TABLE public.lens
ADD COLUMN IF NOT EXISTS received_date DATE NOT NULL DEFAULT CURRENT_DATE;

ALTER TABLE public.lens
ADD COLUMN IF NOT EXISTS used_date DATE;

-- ------------------------------------------------------------
-- 4. Ensure column type for power is TEXT
--    (handles legacy numeric definitions safely)
-- ------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name   = 'lens'
          AND column_name  = 'power'
          AND data_type   <> 'text'
    ) THEN
        ALTER TABLE public.lens
        ALTER COLUMN power TYPE TEXT
        USING power::text;
    END IF;
END $$;

-- ------------------------------------------------------------
-- 5. Ensure lens type_id and clinic columns exist
-- ------------------------------------------------------------
ALTER TABLE public.lens
ADD COLUMN IF NOT EXISTS type_id INTEGER;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'fk_lens_type_id'
    ) THEN
        ALTER TABLE public.lens
        ADD CONSTRAINT fk_lens_type_id
        FOREIGN KEY (type_id) REFERENCES public.lens_type(id);
    END IF;
END $$;

ALTER TABLE public.lens
ADD COLUMN IF NOT EXISTS site_id INTEGER;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'fk_lens_site_id'
    ) THEN
        ALTER TABLE public.lens
        ADD CONSTRAINT fk_lens_site_id
        FOREIGN KEY (site_id) REFERENCES public.site(id);
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_lens_site_id ON public.lens(site_id);

ALTER TABLE public.lens
ADD COLUMN IF NOT EXISTS move_from_clinic TEXT;

ALTER TABLE public.lens
ADD COLUMN IF NOT EXISTS invoice_id INTEGER;

-- ------------------------------------------------------------
-- 6. Create Invoice table
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.invoice (
    id SERIAL PRIMARY KEY,
    upload_date DATE NOT NULL DEFAULT CURRENT_DATE,
    invoice_number VARCHAR(200) NOT NULL,
    serial_number VARCHAR(100) NOT NULL,
    supplier_id INTEGER
);

ALTER TABLE public.invoice
ADD COLUMN IF NOT EXISTS supplier_id INTEGER;

-- Create indexes for invoice table
CREATE INDEX IF NOT EXISTS idx_invoice_invoice_number ON public.invoice(invoice_number);
CREATE INDEX IF NOT EXISTS idx_invoice_serial_number ON public.invoice(serial_number);
CREATE INDEX IF NOT EXISTS idx_invoice_supplier_id ON public.invoice(supplier_id);

-- ------------------------------------------------------------
-- 7. Add foreign key constraint from lens to invoice
-- ------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'fk_lens_invoice_id'
    ) THEN
        ALTER TABLE public.lens
        ADD CONSTRAINT fk_lens_invoice_id
        FOREIGN KEY (invoice_id) REFERENCES public.invoice(id);
    END IF;
END $$;

-- ------------------------------------------------------------
-- 8. Add foreign key constraint from invoice to supplier
-- ------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'fk_invoice_supplier_id'
    ) THEN
        ALTER TABLE public.invoice
        ADD CONSTRAINT fk_invoice_supplier_id
        FOREIGN KEY (supplier_id) REFERENCES public.supplier(id);
    END IF;
END $$;

-- Create index for invoice_id foreign key
CREATE INDEX IF NOT EXISTS idx_lens_invoice_id ON public.lens(invoice_id);

-- ------------------------------------------------------------
-- Seed data: sites
-- ------------------------------------------------------------
INSERT INTO public.site (name) VALUES ('New Lynn') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.site (name) VALUES ('Ormiston') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.site (name) VALUES ('Remuera') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.site (name) VALUES ('Takapuna') ON CONFLICT (name) DO NOTHING;

-- ------------------------------------------------------------
-- Seed data: companies
-- ------------------------------------------------------------
INSERT INTO public.company (name) VALUES ('Alcon') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.company (name) VALUES ('Bausch and Lomb') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.company (name) VALUES ('Johnson & Johnson') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.company (name) VALUES ('Medix21') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.company (name) VALUES ('ZEISS') ON CONFLICT (name) DO NOTHING;

-- ------------------------------------------------------------
-- Normalize ZEISS casing in company (merge duplicates safely)
-- ------------------------------------------------------------
DO $$
DECLARE
    zeiss_id INTEGER;
BEGIN
    SELECT id INTO zeiss_id FROM public.company WHERE name = 'ZEISS';
    IF zeiss_id IS NOT NULL THEN
        UPDATE public.lens_type
        SET company_id = zeiss_id
        WHERE company_id IN (
            SELECT id FROM public.company WHERE LOWER(name) = 'zeiss' AND name <> 'ZEISS'
        );

        DELETE FROM public.company
        WHERE LOWER(name) = 'zeiss' AND name <> 'ZEISS';
    END IF;
END $$;

-- ------------------------------------------------------------
-- Seed data: suppliers
-- ------------------------------------------------------------
INSERT INTO public.supplier (name) VALUES ('AMO') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.supplier (name) VALUES ('Alcon') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.supplier (name) VALUES ('DeviceTechnologies') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.supplier (name) VALUES ('Medix21') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.supplier (name) VALUES ('SurgiVision') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.supplier (name) VALUES ('Toomac') ON CONFLICT (name) DO NOTHING;
INSERT INTO public.supplier (name) VALUES ('ZEISS') ON CONFLICT (name) DO NOTHING;

-- ------------------------------------------------------------
-- Normalize ZEISS casing in supplier (merge duplicates safely)
-- ------------------------------------------------------------
DO $$
DECLARE
    zeiss_id INTEGER;
BEGIN
    SELECT id INTO zeiss_id FROM public.supplier WHERE name = 'ZEISS';
    IF zeiss_id IS NOT NULL THEN
        UPDATE public.invoice
        SET supplier_id = zeiss_id
        WHERE supplier_id IN (
            SELECT id FROM public.supplier WHERE LOWER(name) = 'zeiss' AND name <> 'ZEISS'
        );

        DELETE FROM public.supplier
        WHERE LOWER(name) = 'zeiss' AND name <> 'ZEISS';
    END IF;
END $$;

-- ------------------------------------------------------------
-- Backfill invoice.supplier_id from legacy invoice.company_id
-- (match by name: company.name -> supplier.name)
-- ------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name   = 'invoice'
          AND column_name  = 'company_id'
    ) THEN
        UPDATE public.invoice i
        SET supplier_id = s.id
        FROM public.company c
        JOIN public.supplier s ON s.name = c.name
        WHERE i.supplier_id IS NULL
          AND i.company_id IS NOT NULL
          AND i.company_id = c.id;
    END IF;
END $$;

-- ------------------------------------------------------------
-- Drop legacy invoice.company_id column + related index/constraint
-- ------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'fk_invoice_company_id'
    ) THEN
        ALTER TABLE public.invoice
        DROP CONSTRAINT fk_invoice_company_id;
    END IF;
END $$;

DROP INDEX IF EXISTS idx_invoice_company_id;

ALTER TABLE public.invoice
DROP COLUMN IF EXISTS company_id;

-- ------------------------------------------------------------
-- Seed data: lens types
-- ------------------------------------------------------------
INSERT INTO public.lens_type (name, company_id) SELECT 'CNA0T0', id FROM public.company WHERE name = 'Alcon' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'CNA0T3', id FROM public.company WHERE name = 'Alcon' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'CNA0TX', id FROM public.company WHERE name = 'Alcon' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'CNWET0', id FROM public.company WHERE name = 'Alcon' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'CNWTT0', id FROM public.company WHERE name = 'Alcon' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'CNWTT3', id FROM public.company WHERE name = 'Alcon' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'CNWTTX', id FROM public.company WHERE name = 'Alcon' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'Others', id FROM public.company WHERE name = 'Alcon' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'SN60WF', id FROM public.company WHERE name = 'Alcon' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'MX60E', id FROM public.company WHERE name = 'Bausch and Lomb' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'MX60ET', id FROM public.company WHERE name = 'Bausch and Lomb' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'AAB00/GAB00', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'AR40E', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'DCB00', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'DEN00V', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'DET', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'DIB00', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'DIU100', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'DIU150', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'DRN00V', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'DRT', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'ZA9003', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'ZCT', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'ZXR00', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'ZXT', id FROM public.company WHERE name = 'Johnson & Johnson' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'RAO605G', id FROM public.company WHERE name = 'Medix21' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'CT Lucia 202', id FROM public.company WHERE name = 'ZEISS' ON CONFLICT DO NOTHING;
INSERT INTO public.lens_type (name, company_id) SELECT 'CT LUCIA 621P', id FROM public.company WHERE name = 'ZEISS' ON CONFLICT DO NOTHING;

COMMIT;
