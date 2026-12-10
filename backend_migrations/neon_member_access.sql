-- Idempotent Neon PostgreSQL schema migration for Family Member App Access,
-- Household Invites, and FCM Device Tokens (matching BIGINT keys).

ALTER TABLE users ADD COLUMN IF NOT EXISTS phone VARCHAR(20);
CREATE UNIQUE INDEX IF NOT EXISTS ux_users_phone ON users(phone) WHERE phone IS NOT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS status VARCHAR(10) NOT NULL DEFAULT 'ACTIVE';

ALTER TABLE family_members ADD COLUMN IF NOT EXISTS email VARCHAR(255);
ALTER TABLE family_members ADD COLUMN IF NOT EXISTS phone VARCHAR(20);
ALTER TABLE family_members ADD COLUMN IF NOT EXISTS linked_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL;
ALTER TABLE family_members ADD COLUMN IF NOT EXISTS access_status VARCHAR(10) NOT NULL DEFAULT 'NONE';

CREATE TABLE IF NOT EXISTS household_invites (
  id BIGSERIAL PRIMARY KEY,
  household_id BIGINT NOT NULL,
  family_member_id BIGINT NOT NULL REFERENCES family_members(id) ON DELETE CASCADE,
  invited_by BIGINT NOT NULL REFERENCES users(id),
  email VARCHAR(255),
  phone VARCHAR(20),
  code_hash VARCHAR(255) NOT NULL,
  attempts INT NOT NULL DEFAULT 0,
  expires_at TIMESTAMPTZ NOT NULL,
  used_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS user_devices (
  id BIGSERIAL PRIMARY KEY,
  user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  fcm_token TEXT NOT NULL UNIQUE,
  platform VARCHAR(10),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
