begin;
create extension if not exists pgtap with schema extensions;
select plan(59);

create function pg_temp.login(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
$$;

select is(
  (select count(*)::int from auth.users where email in ('2a@example.com', '2b@example.com', '3b@example.com')
     and encrypted_password = extensions.crypt('password', encrypted_password)),
  3, 'AC13: 2A, 2B, 3B exist with password "password"'
);
select is(
  (select count(*)::int from public.pairs where ended_at is null and user_a = '55555555-5555-5555-5555-555555555555' and user_b = '66666666-6666-6666-6666-666666666666'),
  1, 'AC13: 2A and 2B are paired'
);
select is((select count(*)::int from public.pairs where '77777777-7777-7777-7777-777777777777' in (user_a, user_b)), 0, 'AC13: 3B is unpaired');
select is(
  (select count(*)::int from public.pairs where ended_at is null and user_a = '11111111-1111-1111-1111-111111111111' and user_b = '22222222-2222-2222-2222-222222222222'),
  1, 'AC13: 1A and 1B pair untouched'
);
select ok(exists (select 1 from cron.job where jobname = 'purge-pairing-leftovers'), 'AC12: purge job is scheduled');

select pg_temp.login('77777777-7777-7777-7777-777777777777');
set local role authenticated;
select matches(public.pair_invite() ->> 'code', '^[2-9A-HJKMNP-Z]{6}$', 'AC1: code is 6 characters from the alphabet');
select ok(
  (public.pair_invite() ->> 'expires_at')::timestamptz between now() + interval '59 minutes' and now() + interval '61 minutes',
  'AC1: expires about 1 hour ahead'
);
select set_config('t.code', public.pair_invite() ->> 'code', true);
select is(public.pair_invite() ->> 'code', current_setting('t.code'), 'AC1: second call returns the same code');
select isnt(public.pair_invite(true) ->> 'code', current_setting('t.code'), 'AC1: p_new returns a different code');
select is((select count(*)::int from public.pair_invites), 1, 'AC1: only one open invite exists');
select set_config('t.code', public.pair_invite() ->> 'code', true);
reset role;

update public.pair_invites set expires_at = now() + interval '4 minutes' where code = current_setting('t.code');
select pg_temp.login('77777777-7777-7777-7777-777777777777');
set local role authenticated;
select ok(
  (public.pair_invite() ->> 'expires_at')::timestamptz > now() + interval '50 minutes',
  'AC2: invite under 5 minutes left is replaced'
);
select is((select count(*)::int from public.pair_invites), 1, 'AC2: still one open invite after replacing');
select set_config('t.code', public.pair_invite() ->> 'code', true);
reset role;

select pg_temp.login('11111111-1111-1111-1111-111111111111');
set local role authenticated;
select is(public.pair_invite() ->> 'error', 'already_paired', 'AC2: paired caller gets already_paired');
select throws_ok(
  $$insert into public.pair_invites (code, created_by) values ('ABCDEF', '11111111-1111-1111-1111-111111111111')$$,
  '42501', null, 'AC3: direct insert into pair_invites is denied'
);
reset role;

select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
select is(
  public.invite_preview(lower(substr(current_setting('t.code'), 1, 3) || '-' || substr(current_setting('t.code'), 4))) ->> 'inviter_name',
  'Casey', 'AC4: preview accepts k7m-q2p style input and returns inviter_name'
);
select is(public.invite_preview(current_setting('t.code')) -> 'inviter_tint', 'null'::jsonb, 'AC4: preview returns inviter_tint');
select is(public.invite_preview('ZZZZZZ') ->> 'error', 'invite_not_found', 'AC4: unknown code');
select is((select count(*)::int from public.pair_code_attempts), 0, 'AC5: attempts table is invisible to clients');
reset role;

insert into public.pair_invites (code, created_by, expires_at) values ('EXPRD2', '11111111-1111-1111-1111-111111111111', now() - interval '1 minute');
insert into public.pair_invites (code, created_by, used_by, used_at) values ('USEDC2', '11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', now());
select is((select count(*)::int from public.pair_code_attempts where user_id = '33333333-3333-3333-3333-333333333333'), 1, 'AC5: failed preview logged');
select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
select is(public.invite_preview('EXPRD2') ->> 'error', 'invite_expired', 'AC4: expired code');
select is(public.invite_preview('USEDC2') ->> 'error', 'invite_used', 'AC4: used code');
reset role;
select pg_temp.login('77777777-7777-7777-7777-777777777777');
set local role authenticated;
select is(public.invite_preview(current_setting('t.code')) ->> 'error', 'cannot_pair_self', 'AC4: own code');
reset role;
select pg_temp.login('11111111-1111-1111-1111-111111111111');
set local role authenticated;
select is(public.invite_preview(current_setting('t.code')) ->> 'error', 'already_paired', 'AC4: paired caller');
reset role;

select is((select count(*)::int from public.pair_code_attempts where user_id = '77777777-7777-7777-7777-777777777777'), 0, 'AC5: cannot_pair_self logs nothing');

select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
select is(public.invite_preview('ZZZZZZ') ->> 'error', 'invite_not_found', 'AC5: failed preview 4');
select is(public.accept_invite('YYYYYY') ->> 'error', 'invite_not_found', 'AC5: failed accept 5');
select is(public.invite_preview(current_setting('t.code')) ->> 'error', 'rate_limited', 'AC5: sixth attempt is rate limited, even for a live code');
select is(public.accept_invite(current_setting('t.code')) ->> 'error', 'rate_limited', 'AC5: accept is rate limited too');
reset role;
select is((select count(*)::int from public.pair_code_attempts where user_id = '33333333-3333-3333-3333-333333333333'), 5, 'AC5: attempt rows persist, rate_limited logs nothing');

update public.pair_code_attempts set created_at = now() - interval '11 minutes' where user_id = '33333333-3333-3333-3333-333333333333';
select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
select is(public.invite_preview(current_setting('t.code')) ->> 'error', null, 'AC5: limit lifts after 10 minutes');
reset role;
select is((select count(*)::int from public.pair_code_attempts where user_id = '33333333-3333-3333-3333-333333333333'), 5, 'AC5: successful preview logs nothing');

insert into public.pair_invites (code, created_by) values ('PAIRED', '55555555-5555-5555-5555-555555555555');
select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
select is(public.accept_invite('PAIRED') ->> 'error', 'already_paired', 'AC8: inviter with an active pair gives already_paired');
select set_config('t.other', public.pair_invite() ->> 'code', true);
select set_config('t.res', public.accept_invite(current_setting('t.code'))::text, true);
reset role;
delete from public.pair_invites where code = 'PAIRED';

select is((current_setting('t.res')::jsonb ->> 'restored')::boolean, false, 'AC6: accept creates a new pair');
select ok(exists (select 1 from public.pairs where id = (current_setting('t.res')::jsonb ->> 'pair_id')::uuid and ended_at is null
  and user_a = '33333333-3333-3333-3333-333333333333' and user_b = '77777777-7777-7777-7777-777777777777'), 'AC6: pair row is active');
select is(current_setting('t.res')::jsonb ->> 'created_at', (select to_jsonb(created_at) #>> '{}' from public.pairs where id = (current_setting('t.res')::jsonb ->> 'pair_id')::uuid), 'AC6: created_at returned');
select is((select used_by from public.pair_invites where code = current_setting('t.code')), '33333333-3333-3333-3333-333333333333'::uuid, 'AC6: invite marked used');
select is(
  (select count(*)::int from public.pair_invites where created_by in ('33333333-3333-3333-3333-333333333333', '77777777-7777-7777-7777-777777777777') and used_by is null),
  0, 'AC6: both users other open invites are gone'
);
select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
select is(public.invite_preview('ZZZZZZ') ->> 'error', 'already_paired', 'AC4: newly paired caller gets already_paired');
reset role;

select pg_temp.login('55555555-5555-5555-5555-555555555555');
set local role authenticated;
select is((select count(*)::int from public.profiles where id = '66666666-6666-6666-6666-666666666666'), 1, 'AC10: 2A sees 2B while paired');
select is(public.current_pair_id(), (select id from public.pairs where user_a = '55555555-5555-5555-5555-555555555555'), 'AC10: current_pair_id returns the active pair');
reset role;
select set_config('t.pair2', (select id::text from public.pairs where user_a = '55555555-5555-5555-5555-555555555555'), true);
select set_config('t.created2', (select to_jsonb(created_at) #>> '{}' from public.pairs where user_a = '55555555-5555-5555-5555-555555555555'), true);
insert into public.calls (id, room_name, caller_id, callee_id, kind, status) values
  ('f1000000-0000-0000-0000-000000000001', 'pairing-ringing', '55555555-5555-5555-5555-555555555555', '66666666-6666-6666-6666-666666666666', 'audio', 'ringing');

select pg_temp.login('55555555-5555-5555-5555-555555555555');
set local role authenticated;
select lives_ok($$select public.leave_pair()$$, 'AC9: leave_pair succeeds');
select is(public.current_pair_id(), null, 'AC10: current_pair_id is null after leaving');
select is(public.is_paired_with('66666666-6666-6666-6666-666666666666'), false, 'AC10: is_paired_with is false after leaving');
select is((select count(*)::int from public.profiles where id = '66666666-6666-6666-6666-666666666666'), 0, 'AC10: ex can no longer read the other profile');
reset role;
select ok((select ended_at is not null from public.pairs where id = current_setting('t.pair2')::uuid), 'AC9: ended_at is set');
select results_eq(
  $$select status, ended_at is not null from public.calls where id = 'f1000000-0000-0000-0000-000000000001'$$,
  $$values ('ended'::text, true)$$, 'AC9: ringing call is ended'
);

select set_config('t.endedat', (select ended_at::text from public.pairs where id = current_setting('t.pair2')::uuid), true);
select pg_temp.login('55555555-5555-5555-5555-555555555555');
set local role authenticated;
select lives_ok($$select public.leave_pair()$$, 'AC9: repeated leave_pair is a no-op');
reset role;
select is((select ended_at::text from public.pairs where id = current_setting('t.pair2')::uuid), current_setting('t.endedat'), 'AC9: repeat leaves ended_at unchanged');

select pg_temp.login('66666666-6666-6666-6666-666666666666');
set local role authenticated;
select is((select count(*)::int from public.profiles where id = '55555555-5555-5555-5555-555555555555'), 0, 'AC10: 2B cannot read ex profile either');
select set_config('t.code2', public.pair_invite() ->> 'code', true);
reset role;

select pg_temp.login('55555555-5555-5555-5555-555555555555');
set local role authenticated;
select set_config('t.res', public.accept_invite(current_setting('t.code2'))::text, true);
reset role;
select is((current_setting('t.res')::jsonb ->> 'restored')::boolean, true, 'AC7: accepting within 7 days restores');
select is(current_setting('t.res')::jsonb ->> 'pair_id', current_setting('t.pair2'), 'AC7: original pair_id');
select is(current_setting('t.res')::jsonb ->> 'created_at', current_setting('t.created2'), 'AC7: original created_at');
select is((select ended_at from public.pairs where id = current_setting('t.pair2')::uuid), null, 'AC7: ended_at cleared');

insert into public.calls (id, room_name, caller_id, callee_id, kind, status, answered_at) values
  ('f1000000-0000-0000-0000-000000000002', 'pairing-answered', '66666666-6666-6666-6666-666666666666', '55555555-5555-5555-5555-555555555555', 'video', 'answered', now());
select pg_temp.login('66666666-6666-6666-6666-666666666666');
set local role authenticated;
select public.leave_pair();
reset role;
select is((select status from public.calls where id = 'f1000000-0000-0000-0000-000000000002'), 'ended', 'AC9: answered call is ended');

update public.pairs set ended_at = now() - interval '8 days' where id = current_setting('t.pair2')::uuid;
select pg_temp.login('55555555-5555-5555-5555-555555555555');
set local role authenticated;
select set_config('t.code2', public.pair_invite() ->> 'code', true);
reset role;
select pg_temp.login('66666666-6666-6666-6666-666666666666');
set local role authenticated;
select set_config('t.res', public.accept_invite(current_setting('t.code2'))::text, true);
reset role;
select is((current_setting('t.res')::jsonb ->> 'restored')::boolean, false, 'AC7: after 8 days a new row is created');
select isnt(current_setting('t.res')::jsonb ->> 'pair_id', current_setting('t.pair2'), 'AC7: new pair_id after 8 days');
select is((select ended_at::date from public.pairs where id = current_setting('t.pair2')::uuid), (now() - interval '8 days')::date, 'AC7: old row stays ended');

insert into public.pair_code_attempts (user_id, created_at) values
  ('11111111-1111-1111-1111-111111111111', now() - interval '2 days'),
  ('11111111-1111-1111-1111-111111111111', now() - interval '1 hour');
insert into public.pair_invites (code, created_by, used_by, expires_at) values
  ('PURGE2', '11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', now() - interval '2 days'),
  ('PURGE3', '11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', now() - interval '1 hour');
select public.purge_pairing_leftovers();
select is((select count(*)::int from public.pair_code_attempts where user_id = '11111111-1111-1111-1111-111111111111'), 1, 'AC12: old attempt purged, new kept');
select is((select array_agg(code order by code) from public.pair_invites where code in ('PURGE2', 'PURGE3', 'EXPRD2')), array['EXPRD2', 'PURGE3'], 'AC12: invite expired over 1 day ago purged, newer kept');

select * from finish();
rollback;
