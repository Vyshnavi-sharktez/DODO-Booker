ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS booked_for_name TEXT,
  ADD COLUMN IF NOT EXISTS booked_for_phone TEXT;
