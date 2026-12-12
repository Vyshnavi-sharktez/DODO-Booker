-- Migration: 20261212000002_booking_items_attribute_label.sql
-- Adds attribute_label to booking_items so the selected variant (e.g. "1 AC")
-- is persisted at booking time and shown in customer / vendor / admin views.

ALTER TABLE public.booking_items
  ADD COLUMN IF NOT EXISTS attribute_label TEXT;
