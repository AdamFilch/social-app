begin;
create extension if not exists pgtap with schema extensions;
select plan(43);

create function pg_temp.login(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
$$;

select is(
  (select count(*)::int from pg_tables where schemaname = 'public' and rowsecurity),
  10, 'AC2: 10 public tables with RLS enabled'
);

select hasnt_table('public', 'catalog_entries', 'H: catalog_entries dropped');
select hasnt_table('public', 'items', 'H: items dropped');
select hasnt_table('public', 'logs', 'H: logs dropped');
select hasnt_table('public', 'checkins', 'H: checkins dropped');
select hasnt_function('public', 'set_progress', 'H: set_progress dropped');
select hasnt_function('public', 'log_increment', 'H: log_increment dropped');
select hasnt_function('public', 'check_in', 'H: check_in dropped');
select hasnt_function('public', 'finish_item', 'H: finish_item dropped');
select hasnt_type('public', 'hobby_kind', 'H: hobby_kind dropped');
select throws_ok(
  $$insert into public.widget_push_tokens (device_id, widget_kind, token) select id, 'hobby', 't' from public.devices limit 1$$,
  '23514', null, 'H: widget_kind hobby rejected'
);

insert into auth.users (instance_id, id, aud, role, email)
values ('00000000-0000-0000-0000-000000000000', '44444444-4444-4444-4444-444444444444', 'authenticated', 'authenticated', 'new@example.com');
select ok(
  exists (select 1 from public.profiles where id = '44444444-4444-4444-4444-444444444444'),
  'AC3: new auth user gets a profile'
);

select set_eq(
  $$select tablename::text from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public'$$,
  array['notes', 'calls', 'sounds'],
  'AC13: realtime publication holds notes, calls, sounds'
);

select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
select is((select count(*)::int from public.profiles where id <> auth.uid()), 0, 'AC4: stranger sees no other profiles');
select is((select count(*)::int from public.notes), 0, 'AC4: stranger sees no notes');
select is((select count(*)::int from public.favourites), 0, 'AC4: stranger sees no favourites');
select is((select count(*)::int from public.calls), 0, 'AC4: stranger sees no calls');
select is((select count(*)::int from public.pairs), 0, 'AC4: stranger sees no pairs');
reset role;

select pg_temp.login('22222222-2222-2222-2222-222222222222');
set local role authenticated;
select ok(exists (select 1 from public.notes where id = 'b0000000-0000-0000-0000-000000000001'), 'AC5: partner reads notes');
select throws_ok(
  $$insert into public.notes (id, sender_id, image_path) values (gen_random_uuid(), '11111111-1111-1111-1111-111111111111', 'x')$$,
  '42501', null, 'AC5: partner cannot insert notes as the other'
);
update public.notes set unsent_at = now() where sender_id = '11111111-1111-1111-1111-111111111111';
delete from public.notes where sender_id = '11111111-1111-1111-1111-111111111111';
select ok((select unsent_at is null from public.notes where id = 'b0000000-0000-0000-0000-000000000001'), 'AC5: partner cannot update or delete notes');

select is((select count(*)::int from public.devices where user_id = '11111111-1111-1111-1111-111111111111'), 0, 'AC6: partner cannot read devices');
select is((select count(*)::int from public.widget_push_tokens), 0, 'AC6: partner cannot read widget tokens');
reset role;

select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
delete from public.devices;
reset role;
select is((select count(*)::int from public.devices where apns_token = 'adam-apns'), 1, '[8]: stranger cannot delete a device');

select pg_temp.login('22222222-2222-2222-2222-222222222222');
set local role authenticated;
delete from public.devices where user_id = '11111111-1111-1111-1111-111111111111';
reset role;
select is((select count(*)::int from public.devices where apns_token = 'adam-apns'), 1, '[8]: partner cannot delete a device');

select pg_temp.login('11111111-1111-1111-1111-111111111111');
set local role authenticated;
select is((select count(*)::int from public.devices), 1, 'AC6: owner reads own devices');
select throws_ok(
  $$insert into public.calls (room_name, caller_id, callee_id, kind, status) values ('r', '11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', 'audio', 'ringing')$$,
  '42501', null, 'AC7: authenticated cannot insert calls'
);

insert into public.notes (id, sender_id, image_path)
values ('b1000000-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111/b1000000-0000-0000-0000-000000000001.heic');
reset role;
insert into public.favourites (user_id, note_id) values ('22222222-2222-2222-2222-222222222222', 'b1000000-0000-0000-0000-000000000001');
insert into public.notes (id, sender_id, image_path, created_at)
values ('b1000000-0000-0000-0000-000000000002', '11111111-1111-1111-1111-111111111111', 'old', now() - interval '5 hours');

set local role authenticated;
select ok((public.unsend_note('b1000000-0000-0000-0000-000000000001')).unsent_at is not null, 'AC11: unsend sets unsent_at');
reset role;
select is((select count(*)::int from public.favourites where note_id = 'b1000000-0000-0000-0000-000000000001'), 0, 'AC11: unsend deletes favourites');
set local role authenticated;
select throws_ok($$select public.unsend_note('b1000000-0000-0000-0000-000000000002')$$, 'P0001', 'unsend_window_passed', 'AC11: unsend fails after 4 h');

select lives_ok(
  $$insert into storage.objects (bucket_id, name) values ('notes', '11111111-1111-1111-1111-111111111111/s1.heic')$$,
  'AC12: sender uploads to own folder'
);
select throws_ok(
  $$insert into storage.objects (bucket_id, name) values ('notes', '22222222-2222-2222-2222-222222222222/s2.heic')$$,
  '42501', null, 'AC12: sender cannot upload to partner folder'
);
reset role;

select pg_temp.login('22222222-2222-2222-2222-222222222222');
set local role authenticated;
select throws_ok($$select public.unsend_note('b0000000-0000-0000-0000-000000000001')$$, 'P0001', 'note_not_found', 'AC11: non-sender cannot unsend');
select is((select count(*)::int from storage.objects where bucket_id = 'notes' and name = '11111111-1111-1111-1111-111111111111/s1.heic'), 1, 'AC12: partner can select the object');
reset role;

select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
select is((select count(*)::int from storage.objects where bucket_id = 'notes'), 0, 'AC12: stranger cannot select the object');
reset role;

insert into public.pair_invites (code, created_by, expires_at) values ('EXPRD2', '22222222-2222-2222-2222-222222222222', now() - interval '1 minute');
insert into public.pair_invites (code, created_by, used_by, used_at) values ('USEDC2', '33333333-3333-3333-3333-333333333333', '11111111-1111-1111-1111-111111111111', now());
insert into public.pair_invites (code, created_by) values ('STRNG2', '33333333-3333-3333-3333-333333333333');
insert into public.pair_invites (code, created_by) values ('NEWUS2', '44444444-4444-4444-4444-444444444444');

select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
select is(public.accept_invite('ZZZZZZ') ->> 'error', 'invite_not_found', 'AC8: unknown code rejected');
select is(public.accept_invite('EXPRD2') ->> 'error', 'invite_expired', 'AC8: expired invite rejected');
select is(public.accept_invite('USEDC2') ->> 'error', 'invite_used', 'AC8: used invite rejected');
select is(public.accept_invite('STRNG2') ->> 'error', 'cannot_pair_self', 'AC8: self invite rejected');
reset role;

select pg_temp.login('11111111-1111-1111-1111-111111111111');
set local role authenticated;
select is(public.accept_invite('STRNG2') ->> 'error', 'already_paired', 'AC8: already-paired user rejected');
reset role;

select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
select set_config('t.pair', public.accept_invite('NEWUS2') ->> 'pair_id', true);
select is(
  (select array[p.user_a, p.user_b] from public.pairs p where p.id = current_setting('t.pair')::uuid),
  array['33333333-3333-3333-3333-333333333333', '44444444-4444-4444-4444-444444444444']::uuid[],
  'AC8: success creates pair with user_a < user_b'
);
reset role;
select is((select used_by from public.pair_invites where code = 'NEWUS2'), '33333333-3333-3333-3333-333333333333'::uuid, 'AC8: invite marked used');

select pg_temp.login('11111111-1111-1111-1111-111111111111');
set local role authenticated;
delete from public.devices where apns_token = 'adam-apns';
select is((select count(*)::int from public.devices), 0, '[8]: owner deletes own device');
reset role;

select * from finish();
rollback;
