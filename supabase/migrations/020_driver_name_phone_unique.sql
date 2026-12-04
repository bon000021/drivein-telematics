-- Migration 020 — one active driver per (fleet, name, phone).
--
-- Self-registration (016) let a second device register under an
-- existing driver's name and phone, silently creating a duplicate
-- person in the fleet. Now the DB rejects it: a partial unique index
-- over active (non-deleted) drivers on the fleet + normalised name +
-- digits-only phone. The phone surfaces the violation as "driver
-- already exists — ask your fleet manager" at join time.
--
-- Normalisation: name is lower(trim(...)); phone is the LAST 10
-- digits after stripping non-digits, so "+91 98765 43210" and
-- "9876543210" collide — the realistic duplicate is the manager
-- entering the number with the country code while the driver types
-- it bare. (Indian mobile numbers are 10 digits; the pilot is
-- India-only. Revisit if that ever changes.)
--
-- Rows with NULL/empty phone are exempt (can't distinguish two
-- "Ramesh"es without a number). Soft-deleted rows are exempt so a
-- deactivated driver's name can be re-registered.
--
-- The claim_driver_invite upsert (018) is unaffected in the normal
-- case (it rebinds the SAME person's row). If a manager creates an
-- invite duplicating an existing active driver's name+phone, the
-- claim's INSERT will violate this index and the app shows the same
-- already-exists error — also correct.
--
-- IMPORTANT: registration distinguishes "same device re-registering"
-- (drivers_pkey conflict → success) from "different device, same
-- person" (this index → error) by the CONSTRAINT NAME in the error
-- body. Renaming this index breaks that detection — don't.
--
-- Idempotent.

create unique index if not exists drivers_fleet_name_phone_uidx
  on drivers (
    fleet_id,
    lower(trim(name)),
    right(regexp_replace(phone, '\D', '', 'g'), 10)
  )
  where deleted_at is null
    and phone is not null
    and length(regexp_replace(phone, '\D', '', 'g')) >= 10;

-- Verify:
--   insert into drivers (id, fleet_id, name, phone, vehicle_class, approval_status)
--     values (gen_random_uuid(), '<fleet>', 'Dup Test', '9999999999', 'car', 'pending');
--   insert into drivers (id, fleet_id, name, phone, vehicle_class, approval_status)
--     values (gen_random_uuid(), '<fleet>', ' dup test ', '+91 99999 99999', 'car', 'pending');
--   -- expect: unique_violation on drivers_fleet_name_phone_uidx
--   delete from drivers where name ilike '%dup test%';
