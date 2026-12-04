-- Migration 007 — add optional `email` column to drivers.
-- Decided 2026-05-27 alongside making `phone` a required field on
-- the dashboard form. Phone stays the primary contact (required at
-- the validation level); email is a secondary optional contact for
-- future workflows (digest emails, delete-my-data confirmations,
-- notifications when a trip is auto-classified for deletion).
--
-- Idempotent — `add column if not exists`.

alter table drivers
  add column if not exists email text;

-- No NOT NULL, no check constraint (validation lives at the
-- server-action level so we can tweak the rule without a
-- migration). Existing rows are left with NULL — fine.

-- Verify:
--   select column_name, data_type, is_nullable
--   from information_schema.columns
--   where table_name = 'drivers' and column_name = 'email';
