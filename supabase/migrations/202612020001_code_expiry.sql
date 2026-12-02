-- 방 코드 1시간 만료. 방 코드(와 방 링크·QR)는 만든 뒤 1시간 동안만 새 참여자가 쓸 수 있고,
-- 방장이 새 코드를 만들면 그때부터 다시 1시간이 시작되며 이전 코드는 바로 쓸 수 없다.
-- 이미 들어온 사람은 코드와 상관없이 방을 계속 열 수 있다.
-- Run after 202611270001_accounts.sql.

alter table public.rooms add column if not exists code_expires_at timestamptz;

-- 이미 있는 방의 코드는 적용 시점부터 1시간 동안 쓸 수 있게 둔다. 그 뒤에는 방장이 새 코드를 만든다.
update public.rooms
set code_expires_at = coalesce(code_expires_at, now() + interval '1 hour'),
    data = data || jsonb_build_object('code_expires_at',
      coalesce(code_expires_at, now() + interval '1 hour'))
where code_expires_at is null or not data ? 'code_expires_at';

create or replace function public.create_toong_room(p_name text, p_nickname text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rid uuid := gen_random_uuid();
  mid uuid := gen_random_uuid();
  stamp timestamptz := now();
  room_code text;
  payload jsonb;
  attempt integer := 0;
begin
  perform public.toong_require_user();
  if length(trim(p_name)) not between 1 and 30 or
     length(trim(p_nickname)) not between 1 and 12 then
    raise exception '방 이름과 닉네임을 확인해주세요.';
  end if;
  loop
    attempt := attempt + 1;
    if attempt > 10 then raise exception '방 코드 생성에 실패했습니다.'; end if;
    room_code := public.toong_code();
    payload := jsonb_build_object('id', rid::text, 'code', room_code,
      'name', trim(p_name), 'owner_member_id', mid::text,
      'members', jsonb_build_array(jsonb_build_object('id', mid::text,
        'name', trim(p_nickname), 'actor_id', auth.uid()::text)),
      'expenses', '[]'::jsonb, 'version', 0, 'source_room_id', null,
      'last_activity_at', stamp,
      'extend_count', 0, 'frozen_at', null, 'completed_at', null,
      'paid_transfers', '[]'::jsonb, 'accounts', '{}'::jsonb,
      'code_expires_at', stamp + interval '1 hour');
    begin
      insert into public.rooms(id, code, owner_actor, data, last_activity_at, code_expires_at)
      values (rid, room_code, auth.uid(), payload, stamp, stamp + interval '1 hour');
      exit;
    exception when unique_violation then
      -- A randomly generated code collided; try another.
    end;
  end loop;
  insert into public.room_members(room_id, actor_id, member_id)
  values (rid, auth.uid(), mid);
  return payload;
end;
$$;

create or replace function public.join_toong_room(p_code text, p_nickname text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  existing uuid;
  mid uuid := gen_random_uuid();
  stamp timestamptz := now();
  payload jsonb;
begin
  perform public.toong_require_user();
  if length(trim(p_nickname)) not between 1 and 12 then
    raise exception '닉네임을 확인해주세요.';
  end if;
  select * into rec from public.rooms
  where code = upper(trim(p_code)) for update;
  if not found then raise exception '방 코드를 찾을 수 없습니다.'; end if;
  perform public.toong_guard(rec, false);
  select member_id into existing from public.room_members
  where room_id = rec.id and actor_id = auth.uid();
  -- 이미 참여한 방을 다시 여는 것은 입력이 아니므로 시각을 바꾸지 않는다.
  if existing is not null then return rec.data; end if;
  perform public.toong_guard(rec, true);
  -- 새로 들어오는 사람만 방 코드의 만료 시각을 확인한다(얼린·완료된 방 안내가 먼저).
  if rec.code_expires_at is null or rec.code_expires_at <= now() then
    raise exception '만료된 방 코드예요. 방장에게 새 코드를 받아주세요.';
  end if;
  payload := jsonb_set(rec.data, '{members}',
    (rec.data->'members') || jsonb_build_array(jsonb_build_object(
      'id', mid::text, 'name', trim(p_nickname), 'actor_id', auth.uid()::text)));
  payload := payload || jsonb_build_object(
    'version', rec.version + 1, 'last_activity_at', stamp);
  update public.rooms
  set data = payload, version = rec.version + 1, last_activity_at = stamp
  where id = rec.id;
  insert into public.room_members(room_id, actor_id, member_id)
  values (rec.id, auth.uid(), mid);
  return payload;
end;
$$;

create or replace function public.save_toong_room(
  p_room_id uuid, p_version integer, p_data jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  expense jsonb;
  item jsonb;
  member_id jsonb;
  valid_ids jsonb;
  amount_value numeric;
  stamp timestamptz := now();
  payload jsonb;
begin
  select * into rec from public.rooms where id = p_room_id for update;
  if not found or rec.owner_actor is distinct from auth.uid() then
    raise exception '방장만 수정할 수 있습니다.';
  end if;
  perform public.toong_guard(rec, true);
  if rec.version <> p_version then
    raise exception '다른 기기에서 방이 바뀌었습니다. 새로고침 후 다시 시도해주세요.';
  end if;
  if p_data->'members' is distinct from rec.data->'members' or
     p_data->>'id' is distinct from rec.id::text or
     p_data->>'code' is distinct from rec.code or
     p_data->>'owner_member_id' is distinct from rec.data->>'owner_member_id' or
     p_data->>'source_room_id' is distinct from rec.data->>'source_room_id' or
     p_data->>'name' is distinct from rec.data->>'name' or
     jsonb_typeof(p_data->'expenses') is distinct from 'array' or
     jsonb_array_length(p_data->'expenses') > 200 then
    raise exception '변경할 수 없는 방 정보입니다.';
  end if;
  select coalesce(jsonb_agg(m->'id'), '[]'::jsonb) into valid_ids
  from jsonb_array_elements(rec.data->'members') m;
  for expense in select value from jsonb_array_elements(p_data->'expenses') loop
    if length(trim(expense->>'title')) not between 1 and 40 or
       not valid_ids @> jsonb_build_array(expense->'payer_id') or
       jsonb_typeof(expense->'items') is distinct from 'array' or
       jsonb_array_length(expense->'items') not between 1 and 100 then
      raise exception '지출을 확인해주세요.';
    end if;
    for item in select value from jsonb_array_elements(expense->'items') loop
      if length(trim(item->>'name')) not between 1 and 40 or
         jsonb_typeof(item->'member_ids') is distinct from 'array' or
         jsonb_array_length(item->'member_ids') < 1 or
         -- 괄호가 없으면 (valid_ids @> item) -> 'member_ids'로 읽혀 저장이 실패한다.
         not valid_ids @> (item->'member_ids') or
         jsonb_array_length(item->'member_ids') <> (
           select count(distinct value) from jsonb_array_elements(item->'member_ids')) then
        raise exception '항목의 이름과 부담자를 확인해주세요.';
      end if;
      if (item->>'amount') !~ '^[0-9]{1,9}$' then
        raise exception '항목 금액을 확인해주세요.';
      end if;
      amount_value := (item->>'amount')::numeric;
      if amount_value < 1 or amount_value > 100000000 then
        raise exception '항목 금액을 확인해주세요.';
      end if;
      member_id := item->'remainder_member_id';
      if member_id is not null and member_id <> 'null'::jsonb and
         not (item->'member_ids') @> jsonb_build_array(member_id) then
        raise exception '잔돈 부담자가 해당 항목에 없습니다.';
      end if;
    end loop;
  end loop;
  -- 마지막 입력 시각과 연장·얼림·완료 상태, 송금 완료 표시, 계좌, 방 코드 만료 시각은 서버가 정한다. 앱이 보낸 값은 덮어쓴다.
  payload := p_data || jsonb_build_object(
    'version', rec.version + 1, 'last_activity_at', stamp,
    'extend_count', coalesce(rec.data->'extend_count', '0'::jsonb),
    'frozen_at', rec.data->'frozen_at',
    'completed_at', rec.data->'completed_at',
    'paid_transfers', coalesce(rec.data->'paid_transfers', '[]'::jsonb),
    'accounts', coalesce(rec.data->'accounts', '{}'::jsonb),
    'code_expires_at', rec.data->'code_expires_at');
  update public.rooms
  set data = payload, version = rec.version + 1, last_activity_at = stamp
  where id = rec.id;
  return payload;
end;
$$;

create or replace function public.clone_toong_room(p_room_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  source public.rooms%rowtype;
  my_member uuid;
  rid uuid := gen_random_uuid();
  stamp timestamptz := now();
  room_code text;
  payload jsonb;
  copied_members jsonb;
  attempt integer := 0;
begin
  select * into source from public.rooms where id = p_room_id;
  select member_id into my_member from public.room_members
  where room_id = p_room_id and actor_id = auth.uid();
  if source.id is null or my_member is null then
    raise exception '참여 중인 방만 복제할 수 있습니다.';
  end if;
  -- 얼린 방과 완료된 방도 복제할 수 있다.
  perform public.toong_guard(source, false);
  select jsonb_agg(jsonb_set(m, '{actor_id}',
    case when m->>'id' = my_member::text then to_jsonb(auth.uid()::text)
    else 'null'::jsonb end)) into copied_members
  from jsonb_array_elements(source.data->'members') m;
  loop
    attempt := attempt + 1;
    if attempt > 10 then raise exception '방 코드 생성에 실패했습니다.'; end if;
    room_code := public.toong_code();
    -- 복제본은 새 방이므로 48시간을 새로 세고, 연장·얼림·완료 상태, 송금 완료 표시, 계좌를 물려받지 않는다.
    payload := source.data || jsonb_build_object(
      'id', rid::text, 'code', room_code,
      'name', left((source.data->>'name') || ' 복제', 30),
      'owner_member_id', my_member::text, 'members', copied_members,
      'version', 0, 'source_room_id', source.id::text,
      'last_activity_at', stamp,
      'extend_count', 0, 'frozen_at', null, 'completed_at', null,
      'paid_transfers', '[]'::jsonb, 'accounts', '{}'::jsonb,
      'code_expires_at', stamp + interval '1 hour');
    begin
      insert into public.rooms(
        id, code, owner_actor, source_room_id, data, last_activity_at, code_expires_at)
      values(rid, room_code, auth.uid(), source.id, payload, stamp,
        stamp + interval '1 hour');
      exit;
    exception when unique_violation then
    end;
  end loop;
  insert into public.room_members(room_id, actor_id, member_id)
  values(rid, auth.uid(), my_member);
  return payload;
end;
$$;

create or replace function public.renew_toong_code(p_room_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  room_code text;
  expires timestamptz := now() + interval '1 hour';
  payload jsonb;
  attempt integer := 0;
begin
  perform public.toong_require_user();
  select * into rec from public.rooms where id = p_room_id for update;
  if not found or rec.owner_actor is distinct from auth.uid() then
    raise exception '방장만 새 방 코드를 만들 수 있어요.';
  end if;
  -- 얼린 방·완료된 방·삭제 기한이 지난 방에는 새 참여자가 들어올 수 없으므로 만들지 않는다.
  perform public.toong_guard(rec, true);
  loop
    attempt := attempt + 1;
    if attempt > 10 then raise exception '방 코드 생성에 실패했습니다.'; end if;
    room_code := public.toong_code();
    begin
      update public.rooms set code = room_code where id = rec.id;
      exit;
    exception when unique_violation then
    end;
  end loop;
  -- 새 코드는 입력이 아니므로 삭제 시간(last_activity_at)은 바꾸지 않는다.
  payload := rec.data || jsonb_build_object(
    'code', room_code, 'code_expires_at', expires, 'version', rec.version + 1);
  update public.rooms
  set data = payload, version = rec.version + 1, code_expires_at = expires
  where id = rec.id;
  return payload;
end;
$$;

revoke all on function public.renew_toong_code(uuid) from public, anon;
grant execute on function public.renew_toong_code(uuid) to authenticated;
