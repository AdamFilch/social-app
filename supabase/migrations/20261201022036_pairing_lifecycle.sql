alter table public.pairs
  add column ended_at timestamptz,
  drop constraint pairs_user_a_key,
  drop constraint pairs_user_b_key,
  drop constraint pairs_user_a_user_b_key;

create unique index pairs_active_a on public.pairs (user_a) where ended_at is null;
create unique index pairs_active_b on public.pairs (user_b) where ended_at is null;
create index pairs_ended_idx on public.pairs (ended_at) where ended_at is not null;

create function public.new_invite_code() returns text
language plpgsql volatile set search_path = '' as $$
declare
  alphabet constant text := '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
  v_code text := '';
  v_bytes bytea;
begin
  while length(v_code) < 6 loop
    v_bytes := extensions.gen_random_bytes(12);
    for i in 0..11 loop
      if get_byte(v_bytes, i) < 248 and length(v_code) < 6 then
        v_code := v_code || substr(alphabet, get_byte(v_bytes, i) % 31 + 1, 1);
      end if;
    end loop;
  end loop;
  return v_code;
end;
$$;

alter table public.pair_invites
  alter column code set default public.new_invite_code(),
  alter column expires_at set default now() + interval '1 hour';

create unique index pair_invites_one_open on public.pair_invites (created_by) where used_by is null;

drop policy "pair_invites insert own" on public.pair_invites;

create table public.pair_code_attempts (
  user_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now()
);

create index pair_code_attempts_user_idx on public.pair_code_attempts (user_id, created_at);
alter table public.pair_code_attempts enable row level security;

create function public.current_pair_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select p.id from public.pairs p
  where p.ended_at is null and (select auth.uid()) in (p.user_a, p.user_b);
$$;

create or replace function public.is_paired_with(other uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.pairs p
    where p.ended_at is null
      and ((p.user_a = (select auth.uid()) and p.user_b = other)
        or (p.user_b = (select auth.uid()) and p.user_a = other))
  );
$$;

create function public.check_invite(p_code text, p_uid uuid, p_lock boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_code text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
  v_invite public.pair_invites;
  v_error text;
begin
  if exists (select 1 from public.pairs p where p.ended_at is null and p_uid in (p.user_a, p.user_b)) then
    return jsonb_build_object('error', 'already_paired');
  end if;
  if (select count(*) from public.pair_code_attempts a
      where a.user_id = p_uid and a.created_at > now() - interval '10 minutes') >= 5 then
    return jsonb_build_object('error', 'rate_limited');
  end if;
  if p_lock then
    select * into v_invite from public.pair_invites where code = v_code for update;
  else
    select * into v_invite from public.pair_invites where code = v_code;
  end if;
  v_error := case
    when v_invite.code is null then 'invite_not_found'
    when v_invite.expires_at < now() then 'invite_expired'
    when v_invite.used_by is not null then 'invite_used'
  end;
  if v_error is not null then
    insert into public.pair_code_attempts (user_id) values (p_uid);
    return jsonb_build_object('error', v_error);
  end if;
  if v_invite.created_by = p_uid then
    return jsonb_build_object('error', 'cannot_pair_self');
  end if;
  return jsonb_build_object('code', v_invite.code, 'created_by', v_invite.created_by);
end;
$$;

create function public.pair_invite(p_new boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_invite public.pair_invites;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  perform 1 from public.profiles where id = v_uid for no key update;
  if exists (select 1 from public.pairs p where p.ended_at is null and v_uid in (p.user_a, p.user_b)) then
    return jsonb_build_object('error', 'already_paired');
  end if;
  if not p_new then
    select * into v_invite from public.pair_invites
    where created_by = v_uid and used_by is null and expires_at > now() + interval '5 minutes';
    if found then
      return jsonb_build_object('code', v_invite.code, 'expires_at', v_invite.expires_at);
    end if;
  end if;
  delete from public.pair_invites where created_by = v_uid and used_by is null;
  for i in 1..5 loop
    begin
      insert into public.pair_invites (created_by) values (v_uid) returning * into v_invite;
      return jsonb_build_object('code', v_invite.code, 'expires_at', v_invite.expires_at);
    exception when unique_violation then
      if i = 5 then raise; end if;
    end;
  end loop;
  raise exception 'code_generation_failed';
end;
$$;

create function public.invite_preview(p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_result jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  v_result := public.check_invite(p_code, v_uid, false);
  if v_result ? 'error' then
    return v_result;
  end if;
  return (
    select jsonb_build_object('code', v_result ->> 'code', 'inviter_name', pr.display_name, 'inviter_tint', pr.avatar_tint)
    from public.profiles pr where pr.id = (v_result ->> 'created_by')::uuid
  );
end;
$$;

drop function public.accept_invite(text);

create function public.accept_invite(p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_inviter uuid;
  v_result jsonb;
  v_pair public.pairs;
  v_restored boolean := true;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  select created_by into v_inviter from public.pair_invites
  where code = upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
  if found then
    perform 1 from public.profiles where id in (v_uid, v_inviter) order by id for no key update;
  end if;
  v_result := public.check_invite(p_code, v_uid, true);
  if v_result ? 'error' then
    return v_result;
  end if;
  v_inviter := (v_result ->> 'created_by')::uuid;
  if exists (select 1 from public.pairs p where p.ended_at is null and v_inviter in (p.user_a, p.user_b)) then
    return jsonb_build_object('error', 'already_paired');
  end if;
  begin
    update public.pairs set ended_at = null
    where id = (
      select p.id from public.pairs p
      where p.user_a = least(v_uid, v_inviter) and p.user_b = greatest(v_uid, v_inviter)
        and p.ended_at > now() - interval '7 days'
      order by p.ended_at desc limit 1
    )
    returning * into v_pair;
    if not found then
      v_restored := false;
      insert into public.pairs (user_a, user_b)
      values (least(v_uid, v_inviter), greatest(v_uid, v_inviter))
      returning * into v_pair;
    end if;
    update public.pair_invites set used_by = v_uid, used_at = now() where code = v_result ->> 'code';
    delete from public.pair_invites where created_by in (v_uid, v_inviter) and used_by is null;
  exception when unique_violation then
    return jsonb_build_object('error', 'already_paired');
  end;
  return jsonb_build_object('pair_id', v_pair.id, 'created_at', v_pair.created_at, 'restored', v_restored);
end;
$$;

create function public.leave_pair() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_pair public.pairs;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_authenticated';
  end if;
  update public.pairs set ended_at = now()
  where ended_at is null and v_uid in (user_a, user_b)
  returning * into v_pair;
  if found then
    update public.calls set status = 'ended', ended_at = now()
    where status in ('ringing', 'answered')
      and caller_id in (v_pair.user_a, v_pair.user_b) and callee_id in (v_pair.user_a, v_pair.user_b);
  end if;
end;
$$;

create function public.purge_pairing_leftovers() returns void
language sql security definer set search_path = '' as $$
  delete from public.pair_code_attempts where created_at < now() - interval '1 day';
  delete from public.pair_invites where expires_at < now() - interval '1 day';
$$;

revoke execute on function public.new_invite_code() from public, anon, authenticated;
revoke execute on function public.check_invite(text, uuid, boolean) from public, anon, authenticated;
revoke execute on function public.purge_pairing_leftovers() from public, anon, authenticated;
revoke execute on function public.current_pair_id() from public, anon;
revoke execute on function public.pair_invite(boolean) from public, anon;
revoke execute on function public.invite_preview(text) from public, anon;
revoke execute on function public.accept_invite(text) from public, anon;
revoke execute on function public.leave_pair() from public, anon;
grant execute on function public.current_pair_id() to authenticated;
grant execute on function public.pair_invite(boolean) to authenticated;
grant execute on function public.invite_preview(text) to authenticated;
grant execute on function public.accept_invite(text) to authenticated;
grant execute on function public.leave_pair() to authenticated;

select cron.schedule('purge-pairing-leftovers', '17 3 * * *', 'select public.purge_pairing_leftovers()');
