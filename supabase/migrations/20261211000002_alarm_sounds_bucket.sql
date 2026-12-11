-- =============================================================================
-- Migration: 20261211000002_alarm_sounds_bucket.sql
-- Purpose:
--   Creates a public Supabase Storage bucket for admin-uploaded alarm sounds.
--   Admins upload MP3/WAV files via the admin panel settings; the vendor app
--   streams them when 'custom' is selected as the timer alarm sound.
-- =============================================================================

INSERT INTO storage.buckets (id, name, public)
VALUES ('alarm-sounds', 'alarm-sounds', true)
ON CONFLICT (id) DO NOTHING;

-- Admins can upload and delete; anyone can read (vendor app streams without auth).
CREATE POLICY "Admins can upload alarm sounds"
  ON storage.objects FOR INSERT
  TO authenticated
  WITH CHECK (bucket_id = 'alarm-sounds');

CREATE POLICY "Admins can delete alarm sounds"
  ON storage.objects FOR DELETE
  TO authenticated
  USING (bucket_id = 'alarm-sounds');

CREATE POLICY "Public read alarm sounds"
  ON storage.objects FOR SELECT
  TO public
  USING (bucket_id = 'alarm-sounds');
