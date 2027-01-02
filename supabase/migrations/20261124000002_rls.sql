-- Vyavahara row level security (the SRS calls this file 0002_rls.sql).
-- Policy design approved 24 Nov 2026; departures from the SRS are in docs/adr/0003.
-- RLS was already enabled on all 13 tables in the init migration, so until
-- this file ran nothing was readable or writable.

-- ---------------------------------------------------------------------------
-- Helper functions. SECURITY DEFINER so they can read shop_members under RLS.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION is_member(p_shop UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM shop_members
                 WHERE shop_id = p_shop AND user_id = auth.uid()
                   AND is_active AND deleted_at IS NULL);
$$;

CREATE OR REPLACE FUNCTION is_owner(p_shop UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM shop_members
                 WHERE shop_id = p_shop AND user_id = auth.uid()
                   AND role = 'owner' AND is_active AND deleted_at IS NULL);
$$;

-- Undo rule: the creator may soft-delete a row within 10 minutes of creating
-- it. Uses the row's own timestamps (not now()) so an entry undone offline
-- after 9 minutes still syncs later (SRS section 10, edge case 4).
CREATE OR REPLACE FUNCTION can_undo(p_created_by UUID, p_created_at TIMESTAMPTZ,
                                    p_deleted_at TIMESTAMPTZ) RETURNS BOOLEAN
LANGUAGE sql STABLE AS $$
  SELECT p_created_by = auth.uid()
     AND p_deleted_at IS NOT NULL
     AND p_deleted_at - p_created_at <= interval '10 minutes';
$$;

-- ---------------------------------------------------------------------------
-- shops: members read; owner updates; rows are created by the create_shop RPC.
-- ---------------------------------------------------------------------------
CREATE POLICY shops_select ON shops FOR SELECT TO authenticated
  USING (is_member(id));
CREATE POLICY shops_update ON shops FOR UPDATE TO authenticated
  USING (is_owner(id)) WITH CHECK (is_owner(id));

-- ---------------------------------------------------------------------------
-- shop_members: the owner sees everyone; anyone else sees only their own row,
-- so a helper can never read the owner's pin_hash (ADR 0003).
-- ---------------------------------------------------------------------------
CREATE POLICY members_select ON shop_members FOR SELECT TO authenticated
  USING (is_owner(shop_id) OR user_id = auth.uid());
CREATE POLICY members_insert ON shop_members FOR INSERT TO authenticated
  WITH CHECK (is_owner(shop_id));
CREATE POLICY members_update ON shop_members FOR UPDATE TO authenticated
  USING (is_owner(shop_id) OR user_id = auth.uid())
  WITH CHECK (is_owner(shop_id) OR user_id = auth.uid());

-- A non-owner may change only display_name and pin_hash on their own row.
-- Calls made through SECURITY DEFINER functions (accept_invite) run as the
-- function owner, not 'authenticated', and are not blocked here.
CREATE OR REPLACE FUNCTION guard_member_update() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF current_user = 'authenticated' AND NOT is_owner(OLD.shop_id) THEN
    IF NEW.shop_id <> OLD.shop_id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.invite_email IS DISTINCT FROM OLD.invite_email
       OR NEW.role <> OLD.role
       OR NEW.is_active <> OLD.is_active
       OR NEW.deleted_at IS DISTINCT FROM OLD.deleted_at THEN
      RAISE EXCEPTION 'members may change only their own display name and PIN hash'
        USING ERRCODE = 'insufficient_privilege';
    END IF;
  END IF;
  RETURN NEW;
END $$;

-- Named trg_guard_* so it fires before trg_sync_* (alphabetical order).
CREATE TRIGGER trg_guard_shop_members BEFORE UPDATE ON shop_members
  FOR EACH ROW EXECUTE FUNCTION guard_member_update();

-- ---------------------------------------------------------------------------
-- Master data. Helpers may add; only the owner edits or soft-deletes.
-- A helper cannot create a customer or supplier with a non-zero opening
-- balance, because that would change a balance with no ledger entry.
-- ---------------------------------------------------------------------------
CREATE POLICY customers_select ON customers FOR SELECT TO authenticated
  USING (is_member(shop_id));
CREATE POLICY customers_insert ON customers FOR INSERT TO authenticated
  WITH CHECK (is_member(shop_id) AND created_by = auth.uid()
              AND (is_owner(shop_id) OR opening_balance_paise = 0));
CREATE POLICY customers_update ON customers FOR UPDATE TO authenticated
  USING (is_owner(shop_id)) WITH CHECK (is_owner(shop_id));

CREATE POLICY suppliers_select ON suppliers FOR SELECT TO authenticated
  USING (is_member(shop_id));
CREATE POLICY suppliers_insert ON suppliers FOR INSERT TO authenticated
  WITH CHECK (is_member(shop_id) AND created_by = auth.uid()
              AND (is_owner(shop_id) OR opening_due_paise = 0));
CREATE POLICY suppliers_update ON suppliers FOR UPDATE TO authenticated
  USING (is_owner(shop_id)) WITH CHECK (is_owner(shop_id));

CREATE POLICY products_select ON products FOR SELECT TO authenticated
  USING (is_member(shop_id));
CREATE POLICY products_insert ON products FOR INSERT TO authenticated
  WITH CHECK (is_member(shop_id) AND created_by = auth.uid());
CREATE POLICY products_update ON products FOR UPDATE TO authenticated
  USING (is_owner(shop_id)) WITH CHECK (is_owner(shop_id));

-- ---------------------------------------------------------------------------
-- Bills. Members add; the owner may update; the creator may undo within
-- 10 minutes.
-- ---------------------------------------------------------------------------
CREATE POLICY sales_select ON sales FOR SELECT TO authenticated
  USING (is_member(shop_id));
CREATE POLICY sales_insert ON sales FOR INSERT TO authenticated
  WITH CHECK (is_member(shop_id) AND created_by = auth.uid());
CREATE POLICY sales_update ON sales FOR UPDATE TO authenticated
  USING (is_owner(shop_id) OR (is_member(shop_id) AND created_by = auth.uid()))
  WITH CHECK (is_owner(shop_id) OR can_undo(created_by, created_at, deleted_at));

CREATE POLICY sale_items_select ON sale_items FOR SELECT TO authenticated
  USING (is_member(shop_id));
CREATE POLICY sale_items_insert ON sale_items FOR INSERT TO authenticated
  WITH CHECK (is_member(shop_id) AND created_by = auth.uid());
CREATE POLICY sale_items_update ON sale_items FOR UPDATE TO authenticated
  USING (is_owner(shop_id) OR (is_member(shop_id) AND created_by = auth.uid()))
  WITH CHECK (is_owner(shop_id) OR can_undo(created_by, created_at, deleted_at));

-- ---------------------------------------------------------------------------
-- Customer ledger. Adjustments are owner-only. A helper may undo only their
-- own CREDIT within 10 minutes; undoing a payment goes through the owner's
-- session after the owner enters the PIN (ADR 0003).
-- ---------------------------------------------------------------------------
CREATE POLICY le_select ON ledger_entries FOR SELECT TO authenticated
  USING (is_member(shop_id));
CREATE POLICY le_insert ON ledger_entries FOR INSERT TO authenticated
  WITH CHECK (is_member(shop_id) AND created_by = auth.uid()
              AND (entry_type <> 'adjustment' OR is_owner(shop_id)));
CREATE POLICY le_update ON ledger_entries FOR UPDATE TO authenticated
  USING (is_owner(shop_id)
         OR (is_member(shop_id) AND created_by = auth.uid() AND entry_type = 'credit'))
  WITH CHECK (is_owner(shop_id)
              OR (entry_type = 'credit' AND can_undo(created_by, created_at, deleted_at)));

-- ---------------------------------------------------------------------------
-- Supplier ledger: owner only.
-- ---------------------------------------------------------------------------
CREATE POLICY se_select ON supplier_entries FOR SELECT TO authenticated
  USING (is_owner(shop_id));
CREATE POLICY se_insert ON supplier_entries FOR INSERT TO authenticated
  WITH CHECK (is_owner(shop_id) AND created_by = auth.uid());
CREATE POLICY se_update ON supplier_entries FOR UPDATE TO authenticated
  USING (is_owner(shop_id)) WITH CHECK (is_owner(shop_id));

-- ---------------------------------------------------------------------------
-- Stock. Helpers record sales, purchases (arrivals) and returns; write-offs,
-- openings and count adjustments are owner-only.
-- ---------------------------------------------------------------------------
CREATE POLICY sm_select ON stock_movements FOR SELECT TO authenticated
  USING (is_member(shop_id));
CREATE POLICY sm_insert ON stock_movements FOR INSERT TO authenticated
  WITH CHECK (is_member(shop_id) AND created_by = auth.uid()
              AND (movement_type IN ('sale', 'purchase', 'return_in') OR is_owner(shop_id)));
CREATE POLICY sm_update ON stock_movements FOR UPDATE TO authenticated
  USING (is_owner(shop_id) OR (is_member(shop_id) AND created_by = auth.uid()))
  WITH CHECK (is_owner(shop_id) OR can_undo(created_by, created_at, deleted_at));

-- ---------------------------------------------------------------------------
-- Reminders: members read the history; only the owner sends them.
-- ---------------------------------------------------------------------------
CREATE POLICY reminders_select ON reminders FOR SELECT TO authenticated
  USING (is_member(shop_id));
CREATE POLICY reminders_insert ON reminders FOR INSERT TO authenticated
  WITH CHECK (is_owner(shop_id) AND created_by = auth.uid());
CREATE POLICY reminders_update ON reminders FOR UPDATE TO authenticated
  USING (is_owner(shop_id)) WITH CHECK (is_owner(shop_id));

-- ---------------------------------------------------------------------------
-- Voice logs hold transcripts (names, amounts): the owner reads all, others
-- read their own.
-- ---------------------------------------------------------------------------
CREATE POLICY voice_select ON voice_logs FOR SELECT TO authenticated
  USING (is_owner(shop_id) OR (is_member(shop_id) AND created_by = auth.uid()));
CREATE POLICY voice_insert ON voice_logs FOR INSERT TO authenticated
  WITH CHECK (is_member(shop_id) AND created_by = auth.uid());
CREATE POLICY voice_update ON voice_logs FOR UPDATE TO authenticated
  USING (is_owner(shop_id) OR (is_member(shop_id) AND created_by = auth.uid()))
  WITH CHECK (is_owner(shop_id) OR (is_member(shop_id) AND created_by = auth.uid()));

-- ---------------------------------------------------------------------------
-- Audit log: members append, only the owner reads, nobody updates.
-- ---------------------------------------------------------------------------
CREATE POLICY audit_select ON audit_log FOR SELECT TO authenticated
  USING (is_owner(shop_id));
CREATE POLICY audit_insert ON audit_log FOR INSERT TO authenticated
  WITH CHECK (is_member(shop_id) AND created_by = auth.uid());

-- ---------------------------------------------------------------------------
-- Approved point 4: bills are immutable after insert, like the ledgers.
-- Only deleted_at (undo), updated_at and server_seq may change.
-- ---------------------------------------------------------------------------
DO $$
DECLARE t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY['sales', 'sale_items']
  LOOP
    EXECUTE format('CREATE TRIGGER trg_immutable_%1$s BEFORE UPDATE ON %1$s
                    FOR EACH ROW EXECUTE FUNCTION reject_ledger_mutation()', t);
  END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- Defence in depth: RLS does not cover TRUNCATE, and no role needs DELETE.
-- The app never uses the anonymous role.
-- ---------------------------------------------------------------------------
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon;
REVOKE DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON ALL TABLES IN SCHEMA public FROM authenticated;