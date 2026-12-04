-- Migration 006 — driver-management RLS policies.
-- Fixes the "new row violates row-level security policy for table
-- drivers" error when fleet managers try to add/edit/delete a
-- driver via the dashboard's M5 driver-management UI.
--
-- Original Part 2 schema only had a SELECT policy on `drivers`
-- (provisioning was assumed to happen via the SQL Editor as
-- DriveIn admin). Now that fleet managers do it themselves
-- through the dashboard, INSERT/UPDATE/DELETE need explicit
-- policies — RLS denies them by default.
--
-- Each policy scopes to fleet_users membership: a manager can
-- only mutate drivers in fleets they belong to.
--
-- Idempotent: drop-if-exists then create.

-- INSERT — fleet member can add a driver into a fleet they're in.
drop policy if exists "fleet members can add drivers" on drivers;
create policy "fleet members can add drivers"
  on drivers for insert
  to authenticated
  with check (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- UPDATE — needs both USING (which rows are visible to update)
-- and WITH CHECK (the post-update row also must satisfy the
-- policy, so a manager can't move a driver to a fleet they don't
-- belong to).
drop policy if exists "fleet members can update their drivers" on drivers;
create policy "fleet members can update their drivers"
  on drivers for update
  to authenticated
  using (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  )
  with check (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- DELETE — fleet member can delete a driver in their fleet. The
-- on-delete-cascade FK on trips means this nukes the driver's
-- trips too; the audit log captures the trip_count snapshot
-- before the delete so the destruction is recoverable from log
-- evidence (not from the data).
drop policy if exists "fleet members can delete their drivers" on drivers;
create policy "fleet members can delete their drivers"
  on drivers for delete
  to authenticated
  using (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- Verify (after running, as a logged-in fleet manager):
--   insert into drivers (fleet_id, name, vehicle_class)
--   values ('00000000-0000-0000-0000-000000000001', 'Test Driver', 'car');
-- Should succeed.
