begin;
create extension if not exists pgtap with schema extensions;
select plan(2);

create function pg_temp.login(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
$$;

create function pg_temp.visible_rows(t name) returns int language plpgsql as $$
declare
  n int;
begin
  execute format('select count(*)::int from public.%I', t) into n;
  return n;
exception when insufficient_privilege then
  return 0;
end;
$$;

insert into public.pair_invites (code, created_by) values ('ADAMS2', '11111111-1111-1111-1111-111111111111');
insert into public.pair_code_attempts (user_id) values ('11111111-1111-1111-1111-111111111111');

select is_empty(
  $$select tablename from pg_tables where schemaname = 'public' and pg_temp.visible_rows(tablename) = 0$$,
  'every public table has a row to hide; add a fixture for any table listed'
);

select pg_temp.login('33333333-3333-3333-3333-333333333333');
set local role authenticated;
select is_empty(
  $$select tablename, pg_temp.visible_rows(tablename) from pg_tables where schemaname = 'public'
    and pg_temp.visible_rows(tablename) <> case tablename when 'profiles' then 1 else 0 end$$,
  'stranger reads only their own profile; any table listed leaks'
);
reset role;

select * from finish();
rollback;
