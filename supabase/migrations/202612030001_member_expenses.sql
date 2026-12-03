-- 참여자 지출 추가 권한. 방장이 켜면 참여자도 지출을 추가할 수 있고, 자기가 추가한 지출은
-- 고칠 수 있다. 다른 사람이 추가한 지출과 잔돈 부담자 정하기는 지금처럼 방장만 한다.
-- Run after 202612020001_code_expiry.sql.
--
-- 방 data의 member_expenses(true/false)에 저장하고, 지출마다 added_by(추가한 참여자 id)를 둔다.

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
  -- 마지막 입력 시각과 연장·얼림·완료 상태, 송금 완료 표시, 계좌, 방 코드 만료 시각, 참여자 지출 추가 허용은 서버가 정한다. 앱이 보낸 값은 덮어쓴다.
  payload := p_data || jsonb_build_object(
    'version', rec.version + 1, 'last_activity_at', stamp,
    'extend_count', coalesce(rec.data->'extend_count', '0'::jsonb),
    'frozen_at', rec.data->'frozen_at',
    'completed_at', rec.data->'completed_at',
    'paid_transfers', coalesce(rec.data->'paid_transfers', '[]'::jsonb),
    'accounts', coalesce(rec.data->'accounts', '{}'::jsonb),
    'code_expires_at', rec.data->'code_expires_at',
    'member_expenses', coalesce(rec.data->'member_expenses', 'false'::jsonb));
  update public.rooms
  set data = payload, version = rec.version + 1, last_activity_at = stamp
  where id = rec.id;
  return payload;
end;
$$;

create or replace function public.set_toong_member_expenses(p_room_id uuid, p_allowed boolean)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  payload jsonb;
begin
  perform public.toong_require_user();
  select * into rec from public.rooms where id = p_room_id for update;
  if not found or rec.owner_actor is distinct from auth.uid() then
    raise exception '방장만 정할 수 있어요.';
  end if;
  perform public.toong_guard(rec, true);
  payload := rec.data || jsonb_build_object(
    'member_expenses', coalesce(p_allowed, false), 'version', rec.version + 1);
  update public.rooms set data = payload, version = rec.version + 1 where id = rec.id;
  return payload;
end;
$$;

-- 참여자(또는 방장)가 지출 하나를 추가하거나 고친다. 참여자는 허용된 방에서 자기가 추가한
-- 지출만 고칠 수 있다. 검사 규칙은 save_toong_room과 같다.
create or replace function public.put_toong_expense(p_room_id uuid, p_expense jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  me uuid;
  is_owner boolean;
  valid_ids jsonb;
  item jsonb;
  rem_id jsonb;
  amount_value numeric;
  prev jsonb;
  expense jsonb;
  expenses jsonb;
  stamp timestamptz := now();
  payload jsonb;
begin
  perform public.toong_require_user();
  select * into rec from public.rooms where id = p_room_id for update;
  if not found then raise exception '방을 찾을 수 없어요.'; end if;
  perform public.toong_guard(rec, true);
  select member_id into me from public.room_members
  where room_id = rec.id and actor_id = auth.uid();
  if me is null then raise exception '참여 중인 방만 지출을 추가할 수 있어요.'; end if;
  is_owner := rec.owner_actor = auth.uid();
  if not is_owner and coalesce((rec.data->>'member_expenses')::boolean, false) is not true then
    raise exception '방장이 참여자 지출 추가를 허용하지 않았어요.';
  end if;
  if jsonb_typeof(p_expense) is distinct from 'object' or
     coalesce(p_expense->>'id', '') = '' then
    raise exception '지출을 확인해주세요.';
  end if;
  select e into prev from jsonb_array_elements(rec.data->'expenses') e
  where e->>'id' = p_expense->>'id';
  if prev is not null and not is_owner and
     prev->>'added_by' is distinct from me::text then
    raise exception '다른 사람이 추가한 지출은 고칠 수 없어요.';
  end if;
  if prev is null and jsonb_array_length(rec.data->'expenses') >= 200 then
    raise exception '지출은 200건까지 넣을 수 있어요.';
  end if;
  select coalesce(jsonb_agg(m->'id'), '[]'::jsonb) into valid_ids
  from jsonb_array_elements(rec.data->'members') m;
  if length(trim(p_expense->>'title')) not between 1 and 40 or
     not valid_ids @> jsonb_build_array(p_expense->'payer_id') or
     jsonb_typeof(p_expense->'items') is distinct from 'array' or
     jsonb_array_length(p_expense->'items') not between 1 and 100 then
    raise exception '지출을 확인해주세요.';
  end if;
  for item in select value from jsonb_array_elements(p_expense->'items') loop
    if length(trim(item->>'name')) not between 1 and 40 or
       jsonb_typeof(item->'member_ids') is distinct from 'array' or
       jsonb_array_length(item->'member_ids') < 1 or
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
    rem_id := item->'remainder_member_id';
    if rem_id is not null and rem_id <> 'null'::jsonb and
       not (item->'member_ids') @> jsonb_build_array(rem_id) then
      raise exception '잔돈 부담자가 해당 항목에 없습니다.';
    end if;
  end loop;
  -- 추가한 사람은 서버가 정한다. 고칠 때는 처음 추가한 사람을 그대로 둔다.
  expense := p_expense || jsonb_build_object(
    'added_by', coalesce(prev->'added_by', to_jsonb(me::text)));
  if prev is null then
    expenses := (rec.data->'expenses') || jsonb_build_array(expense);
  else
    select jsonb_agg(case when e->>'id' = p_expense->>'id' then expense else e end
                     order by ord) into expenses
    from jsonb_array_elements(rec.data->'expenses') with ordinality as t(e, ord);
  end if;
  payload := rec.data || jsonb_build_object(
    'expenses', expenses, 'version', rec.version + 1, 'last_activity_at', stamp);
  update public.rooms
  set data = payload, version = rec.version + 1, last_activity_at = stamp
  where id = rec.id;
  return payload;
end;
$$;

revoke all on function public.set_toong_member_expenses(uuid, boolean) from public, anon;
revoke all on function public.put_toong_expense(uuid, jsonb) from public, anon;
grant execute on function public.set_toong_member_expenses(uuid, boolean) to authenticated;
grant execute on function public.put_toong_expense(uuid, jsonb) to authenticated;
