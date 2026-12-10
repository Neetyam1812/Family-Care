-- Idempotent Neon PostgreSQL schema migration for Medicine Course Duration,
-- Frequency Scheduling, and Medicine Dose Logs (matching BIGINT keys).

ALTER TABLE medicines ADD COLUMN IF NOT EXISTS frequency_type VARCHAR(10) NOT NULL DEFAULT 'DAILY';
ALTER TABLE medicines ADD COLUMN IF NOT EXISTS start_date DATE;
ALTER TABLE medicines ADD COLUMN IF NOT EXISTS end_date DATE;
ALTER TABLE medicines ADD COLUMN IF NOT EXISTS duration_days INT;
ALTER TABLE medicines ADD COLUMN IF NOT EXISTS week_days VARCHAR(20);         -- e.g. "1,3,5"
ALTER TABLE medicines ADD COLUMN IF NOT EXISTS month_day INT;
ALTER TABLE medicines ADD COLUMN IF NOT EXISTS custom_interval_days INT;
ALTER TABLE medicines ADD COLUMN IF NOT EXISTS custom_dates TEXT;             -- comma separated yyyy-MM-dd

CREATE TABLE IF NOT EXISTS medicine_dose_logs (
  id BIGSERIAL PRIMARY KEY,
  medicine_id BIGINT NOT NULL REFERENCES medicines(id) ON DELETE CASCADE,
  user_id BIGINT NOT NULL,
  family_member_id BIGINT,
  scheduled_at TIMESTAMPTZ NOT NULL,
  action VARCHAR(12) NOT NULL CHECK (action IN ('COMPLETED','SNOOZED','MISSED')),
  action_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  snooze_count INT NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_dose_logs_medicine ON medicine_dose_logs(medicine_id, scheduled_at);
