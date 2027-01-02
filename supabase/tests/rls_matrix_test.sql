-- RLS matrix tests (module 5). One transaction, rolled back at the end.
-- Personas: owner A, helper A (same shop), owner B (another shop), anon.
-- Test ids:
--   users    0a..01 owner A   0a..02 helper A   0b..01 owner B
--   shops    5a..01 A         5b..01 B
--   members  3a..01 / 3a..02 / 3b..01
--   customer 7a..01 (A)       7b..01 (B)
--   ledger   e1..01 helper credit (fresh)     e1..02 helper credit (1 hour old)
--            e1..03 helper payment            e1..04 owner credit   e2..01 shop B
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- ---------------------------------------------------------------- seed (as postgres)
insert into auth.users (id, email) values
  ('0a000000-0000-0000-0000-000000000001', 'owner@a.test'),
  ('0a000000-0000-0000-0000-000000000002', 'helper@a.test'),
  ('0b000000-0000-0000-0000-000000000001', 'owner@b.test');

insert into shops (id, name, owner_name) values
  ('5a000000-0000-0000-0000-000000000001', 'Shop A', 'Owner A'),
  ('5b000000-0000-0000-0000-000000000001', 'Shop B', 'Owner B');

insert into shop_members (id, shop_id, user_id, role, display_name, pin_hash) values
  ('3a000000-0000-0000-0000-000000000001', '5a000000-0000-0000-0000-000000000001',
   '0a000000-0000-0000-0000-000000000001', 'owner', 'Owner A', 'owner-a-hash'),
  ('3a000000-0000-0000-0000-000000000002', '5a000000-0000-0000-0000-000000000001',
   '0a000000-0000-0000-0000-000000000002', 'helper', 'Helper A', 'helper-a-hash'),
  ('3b000000-0000-0000-0000-000000000001', '5b000000-0000-0000-0000-000000000001',
   '0b000000-0000-0000-0000-000000000001', 'owner', 'Owner B', 'owner-b-hash');

insert into customers (id, shop_id, full_name, name_latin, created_by) values
  ('7a000000-0000-0000-0000-000000000001', '5a000000-0000-0000-0000-000000000001',
   'Customer A', 'Customer A', '0a000000-0000-0000-0000-000000000001'),
  ('7b000000-0000-0000-0000-000000000001', '5b000000-0000-0000-0000-000000000001',
   'Customer B', 'Customer B', '0b000000-0000-0000-0000-000000000001');

insert into ledger_entries
  (id, shop_id, customer_id, entry_type, amount_paise, entry_time, created_at, created_by)
values
  ('e1000000-0000-0000-0000-000000000001', '5a000000-0000-0000-0000-000000000001',
   '7a000000-0000-0000-0000-000000000001', 'credit', 20000, now(), now(),
   '0a000000-0000-0000-0000-000000000002'),
  ('e1000000-0000-0000-0000-000000000002', '5a000000-0000-0000-0000-000000000001',
   '7a000000-0000-0000-0000-000000000001', 'credit', 10000, now() - interval '2 hours',
   now() - interval '1 hour', '0a000000-0000-0000-0000-000000000002'),
  ('e1000000-0000-0000-0000-000000000004', '5a000000-0000-0000-0000-000000000001',
   '7a000000-0000-0000-0000-000000000001', 'credit', 30000, now(), now(),
   '0a000000-0000-0000-0000-000000000001'),
  ('e2000000-0000-0000-0000-000000000001', '5b000000-0000-0000-0000-000000000001',
   '7b000000-0000-0000-0000-000000000001', 'credit', 1000, now(), now(),
   '0b000000-0000-0000-0000-000000000001');

insert into ledger_entries
  (id, shop_id, customer_id, entry_type, amount_paise, payment_mode, entry_time, created_by)
values
  ('e1000000-0000-0000-0000-000000000003', '5a000000-0000-0000-0000-000000000001',
   '7a000000-0000-0000-0000-000000000001', 'payment', -5000, 'cash', now(),
   '0a000000-0000-0000-0000-000000000002');

insert into suppliers (id, shop_id, name, name_latin, created_by) values
  ('a5000000-0000-0000-0000-000000000001', '5a000000-0000-0000-0000-000000000001',
   'Supplier A', 'Supplier A', '0a000000-0000-0000-0000-000000000001');

insert into supplier_entries
  (id, shop_id, supplier_id, entry_type, amount_paise, entry_time, created_by)
values
  ('a6000000-0000-0000-0000-000000000001', '5a000000-0000-0000-0000-000000000001',
   'a5000000-0000-0000-0000-000000000001', 'purchase', 10000, now(),
   '0a000000-0000-0000-0000-000000000001');

insert into products (id, shop_id, name_local, name_latin, unit, sell_price_paise, created_by) values
  ('b1000000-0000-0000-0000-000000000001', '5a000000-0000-0000-0000-000000000001',
   'Rice', 'Rice', 'kg', 5000, '0a000000-0000-0000-0000-000000000001');

-- ================================================================ owner A
set local role authenticated;
set local request.jwt.claim.sub = '0a000000-0000-0000-0000-000000000001';

select is((select count(*)::int from shops), 1, 'owner A sees only their own shop');
select is((select count(*)::int from customers), 1, 'owner A sees only shop A customers');
select is((select count(*)::int from ledger_entries), 4, 'owner A sees only shop A ledger rows');
select is((select count(*)::int from shop_members), 2, 'owner A sees both members of shop A');
select is((select count(*)::int from v_customer_balance), 1,
          'security_invoker view returns only shop A balances');
select is((select count(*)::int from supplier_entries), 1, 'owner A sees supplier entries');

select throws_ok($$
  insert into customers (id, shop_id, full_name, name_latin, created_by)
  values ('f0000000-0000-0000-0000-000000000001', '5b000000-0000-0000-0000-000000000001',
          'X', 'X', '0a000000-0000-0000-0000-000000000001') $$,
  '42501', null, 'owner A cannot add a customer to shop B');

update customers set village = 'Lokapur' where id = '7a000000-0000-0000-0000-000000000001';
select is((select village from customers where id = '7a000000-0000-0000-0000-000000000001'),
          'Lokapur', 'owner can edit master data');

select lives_ok($$
  insert into ledger_entries
    (id, shop_id, customer_id, entry_type, amount_paise, reason, entry_time, created_by)
  values ('f0000000-0000-0000-0000-000000000002', '5a000000-0000-0000-0000-000000000001',
          '7a000000-0000-0000-0000-000000000001', 'adjustment', -1000, 'correction',
          now(), '0a000000-0000-0000-0000-000000000001') $$,
  'owner can add an adjustment');

-- ================================================================ helper A
set local request.jwt.claim.sub = '0a000000-0000-0000-0000-000000000002';

select is((select count(*)::int from shop_members), 1, 'helper sees only their own membership row');
select is((select count(*)::int from shop_members where role = 'owner'), 0,
          'helper cannot read the owner membership (pin hash stays private)');
select throws_ok($$
  update shop_members set role = 'owner' where id = '3a000000-0000-0000-0000-000000000002' $$,
  '42501', null, 'helper cannot promote themselves');
select lives_ok($$
  update shop_members set display_name = 'Raju' where id = '3a000000-0000-0000-0000-000000000002' $$,
  'helper can change their own display name');

update shops set name = 'Hijacked' where id = '5a000000-0000-0000-0000-000000000001';
select is((select name from shops where id = '5a000000-0000-0000-0000-000000000001'),
          'Shop A', 'helper cannot edit shop settings');

select is((select count(*)::int from customers), 1, 'helper sees shop A customers');
select is((select count(*)::int from supplier_entries), 0, 'helper cannot see supplier entries');

select lives_ok($$
  insert into customers (id, shop_id, full_name, name_latin, created_by)
  values ('f0000000-0000-0000-0000-000000000003', '5a000000-0000-0000-0000-000000000001',
          'New Customer', 'New Customer', '0a000000-0000-0000-0000-000000000002') $$,
  'helper can add a customer with a zero opening balance');
select throws_ok($$
  insert into customers (id, shop_id, full_name, name_latin, opening_balance_paise, created_by)
  values ('f0000000-0000-0000-0000-000000000004', '5a000000-0000-0000-0000-000000000001',
          'Sneaky', 'Sneaky', 5000, '0a000000-0000-0000-0000-000000000002') $$,
  '42501', null, 'helper cannot create a customer with an opening balance');
select throws_ok($$
  insert into customers (id, shop_id, full_name, name_latin, created_by)
  values ('f0000000-0000-0000-0000-000000000005', '5a000000-0000-0000-0000-000000000001',
          'Forged', 'Forged', '0a000000-0000-0000-0000-000000000001') $$,
  '42501', null, 'helper cannot forge created_by');

update customers set village = 'Hacked' where id = '7a000000-0000-0000-0000-000000000001';
select is((select village from customers where id = '7a000000-0000-0000-0000-000000000001'),
          'Lokapur', 'helper cannot edit a customer');

select lives_ok($$
  insert into ledger_entries
    (id, shop_id, customer_id, entry_type, amount_paise, entry_time, created_by)
  values ('f0000000-0000-0000-0000-000000000006', '5a000000-0000-0000-0000-000000000001',
          '7a000000-0000-0000-0000-000000000001', 'credit', 7000, now(),
          '0a000000-0000-0000-0000-000000000002') $$,
  'helper can add a credit');
select throws_ok($$
  insert into ledger_entries
    (id, shop_id, customer_id, entry_type, amount_paise, reason, entry_time, created_by)
  values ('f0000000-0000-0000-0000-000000000007', '5a000000-0000-0000-0000-000000000001',
          '7a000000-0000-0000-0000-000000000001', 'adjustment', -100, 'x', now(),
          '0a000000-0000-0000-0000-000000000002') $$,
  '42501', null, 'helper cannot add an adjustment');

update ledger_entries set deleted_at = now() where id = 'e1000000-0000-0000-0000-000000000001';
select is((select deleted_at is not null from ledger_entries
           where id = 'e1000000-0000-0000-0000-000000000001'), true,
          'helper can undo their own fresh credit');
select throws_ok($$
  update ledger_entries set deleted_at = now() where id = 'e1000000-0000-0000-0000-000000000002' $$,
  '42501', null, 'helper cannot undo their own credit after 10 minutes');

update ledger_entries set deleted_at = now() where id = 'e1000000-0000-0000-0000-000000000003';
select is((select deleted_at is null from ledger_entries
           where id = 'e1000000-0000-0000-0000-000000000003'), true,
          'helper cannot undo a payment (needs the owner)');

update ledger_entries set deleted_at = now() where id = 'e1000000-0000-0000-0000-000000000004';
select is((select deleted_at is null from ledger_entries
           where id = 'e1000000-0000-0000-0000-000000000004'), true,
          'helper cannot undo the owner''s credit');

select throws_ok($$
  insert into supplier_entries
    (id, shop_id, supplier_id, entry_type, amount_paise, entry_time, created_by)
  values ('f0000000-0000-0000-0000-000000000008', '5a000000-0000-0000-0000-000000000001',
          'a5000000-0000-0000-0000-000000000001', 'purchase', 100, now(),
          '0a000000-0000-0000-0000-000000000002') $$,
  '42501', null, 'helper cannot add supplier entries');

select lives_ok($$
  insert into stock_movements
    (id, shop_id, product_id, movement_type, qty_change, movement_time, created_by)
  values ('f0000000-0000-0000-0000-000000000009', '5a000000-0000-0000-0000-000000000001',
          'b1000000-0000-0000-0000-000000000001', 'sale', -2, now(),
          '0a000000-0000-0000-0000-000000000002') $$,
  'helper can record a sale movement');
select throws_ok($$
  insert into stock_movements
    (id, shop_id, product_id, movement_type, qty_change, movement_time, created_by)
  values ('f0000000-0000-0000-0000-000000000010', '5a000000-0000-0000-0000-000000000001',
          'b1000000-0000-0000-0000-000000000001', 'damage', -1, now(),
          '0a000000-0000-0000-0000-000000000002') $$,
  '42501', null, 'helper cannot write off stock');
select throws_ok($$
  insert into stock_movements
    (id, shop_id, product_id, movement_type, qty_change, movement_time, created_by)
  values ('f0000000-0000-0000-0000-000000000011', '5a000000-0000-0000-0000-000000000001',
          'b1000000-0000-0000-0000-000000000001', 'adjustment', 5, now(),
          '0a000000-0000-0000-0000-000000000002') $$,
  '42501', null, 'helper cannot adjust stock counts');

select throws_ok($$
  insert into reminders
    (id, shop_id, customer_id, channel, balance_paise, message_text, lang, sent_at, created_by)
  values ('f0000000-0000-0000-0000-000000000012', '5a000000-0000-0000-0000-000000000001',
          '7a000000-0000-0000-0000-000000000001', 'sms', 100, 'hello', 'en', now(),
          '0a000000-0000-0000-0000-000000000002') $$,
  '42501', null, 'helper cannot send reminders');

select lives_ok($$
  insert into audit_log (id, shop_id, table_name, record_id, action, created_by)
  values ('f0000000-0000-0000-0000-000000000013', '5a000000-0000-0000-0000-000000000001',
          'ledger_entries', 'e1000000-0000-0000-0000-000000000001', 'undo',
          '0a000000-0000-0000-0000-000000000002') $$,
  'helper can append to the audit log');
select is((select count(*)::int from audit_log), 0, 'helper cannot read the audit log');

-- ================================================================ owner A again
set local request.jwt.claim.sub = '0a000000-0000-0000-0000-000000000001';

update ledger_entries set deleted_at = now() where id = 'e1000000-0000-0000-0000-000000000003';
select is((select deleted_at is not null from ledger_entries
           where id = 'e1000000-0000-0000-0000-000000000003'), true,
          'owner can undo a payment');

select throws_ok($$
  update ledger_entries set amount_paise = 99999 where id = 'e1000000-0000-0000-0000-000000000004' $$,
  '23000', null, 'ledger rows are immutable except for deleted_at');
select throws_ok($$
  delete from ledger_entries where id = 'e1000000-0000-0000-0000-000000000004' $$,
  '42501', null, 'nobody can hard-delete a ledger row');

select is((select count(*)::int from audit_log), 1, 'owner can read the audit log');

select lives_ok($$
  insert into supplier_entries
    (id, shop_id, supplier_id, entry_type, amount_paise, entry_time, created_by)
  values ('f0000000-0000-0000-0000-000000000014', '5a000000-0000-0000-0000-000000000001',
          'a5000000-0000-0000-0000-000000000001', 'purchase', 500, now(),
          '0a000000-0000-0000-0000-000000000001') $$,
  'owner can add supplier entries');

select lives_ok($$
  insert into sales (id, shop_id, sale_time, total_paise, cash_paise, created_by)
  values ('f0000000-0000-0000-0000-000000000020', '5a000000-0000-0000-0000-000000000001',
          now(), 5000, 5000, '0a000000-0000-0000-0000-000000000001') $$,
  'owner can record a bill');
select throws_ok($$
  update sales set total_paise = 9000 where id = 'f0000000-0000-0000-0000-000000000020' $$,
  '23000', null, 'bills are immutable after insert');

-- ================================================================ owner B (other shop)
set local request.jwt.claim.sub = '0b000000-0000-0000-0000-000000000001';

select is((select count(*)::int from customers), 1, 'owner B sees only shop B customers');
select is((select count(*)::int from ledger_entries), 1, 'owner B sees only shop B ledger rows');
select throws_ok($$
  insert into ledger_entries
    (id, shop_id, customer_id, entry_type, amount_paise, entry_time, created_by)
  values ('f0000000-0000-0000-0000-000000000015', '5a000000-0000-0000-0000-000000000001',
          '7a000000-0000-0000-0000-000000000001', 'credit', 100, now(),
          '0b000000-0000-0000-0000-000000000001') $$,
  '42501', null, 'owner B cannot write into shop A');

-- ================================================================ anonymous
reset role;
set local role anon;
select throws_ok($$ select count(*) from customers $$, '42501', null,
                 'anonymous role has no access to customers');

select * from finish();
rollback;