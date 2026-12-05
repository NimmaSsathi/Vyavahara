# ADR 0003: Helper access model and database policy changes

Status: Accepted

## Context
The SRS lets helpers add entries and undo their own within 10 minutes. The client's acceptance test AC-05 says that a helper deleting a payment is blocked and asks for the owner's PIN. A PIN is checked on the device, so the database cannot enforce it. The SRS also requires `created_by = auth.uid()`, so a helper's entries need a helper identity.

## Decision
1. Every member (owner and helpers) has their own Supabase login. The 4-digit PIN is device-local and switches between cached sessions on the shop phone.
2. A helper may undo only their own **credit** entry within 10 minutes (policy `le_update`). Undoing a **payment** is done by the owner's session after the owner enters the PIN.
3. The views `v_customer_balance`, `v_supplier_due` and `v_stock_on_hand` use `security_invoker = true`, so RLS applies to them.
4. The immutability trigger on `ledger_entries`, `supplier_entries` and `stock_movements` allows changes to `deleted_at`, `updated_at` and `server_seq`, and rejects a change to any other column.
5. Helpers may `INSERT` into `audit_log` (undo writes an audit row). Only the owner may read it.
6. A helper may read their own `shop_members` row. Only the owner writes members.
7. The full policy set for the other 12 tables is designed and approved before `0002_rls.sql` is written.

## Consequences
- Departs from the SRS `le_update` policy and from its owner-only `audit_log` and `shop_members` policies. The SRS text is not edited. This ADR records the deviation.
- A helper without a Google or email account cannot be a member. Revisit this if a pilot shop needs it.