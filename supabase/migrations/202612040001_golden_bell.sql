-- 잔돈 골든벨. 골든벨을 울린 사람은 먹지 않은 메뉴의 잔돈도 낸다.
-- 그래서 잔돈 부담자는 그 항목의 부담자가 아니어도 방 참여자면 된다.
-- 잔돈을 내는 사람은 지출에 들어간 사람으로 보아 빼거나 다른 기록에 연결할 수 없다.
-- 항목의 remainder_golden_bell(true)로 골든벨로 정해진 잔돈을 표시한다.
-- Run after 202612030001_member_expenses.sql.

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
      -- 잔돈은 방 참여자 누구나 낼 수 있다(골든벨: 먹지 않은 메뉴의 잔돈도 낸다).
      if member_id is not null and member_id <> 'null'::jsonb and
         not valid_ids @> jsonb_build_array(member_id) then
        raise exception '잔돈 부담자가 방에 없습니다.';
      end if;
      if item ? 'remainder_golden_bell' and
         jsonb_typeof(item->'remainder_golden_bell') is distinct from 'boolean' then
        raise exception '잔돈 골든벨 표시를 확인해주세요.';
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
       not valid_ids @> jsonb_build_array(rem_id) then
      raise exception '잔돈 부담자가 방에 없습니다.';
    end if;
    if item ? 'remainder_golden_bell' and
       jsonb_typeof(item->'remainder_golden_bell') is distinct from 'boolean' then
      raise exception '잔돈 골든벨 표시를 확인해주세요.';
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

create or replace function public.remove_toong_member(p_room_id uuid, p_member_id text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  stamp timestamptz := now();
  payload jsonb;
begin
  perform public.toong_require_user();
  select * into rec from public.rooms where id = p_room_id for update;
  if not found or rec.owner_actor is distinct from auth.uid() then
    raise exception '방장만 사람을 뺄 수 있어요.';
  end if;
  perform public.toong_guard(rec, true);
  if p_member_id = rec.data->>'owner_member_id' then
    raise exception '방장은 뺄 수 없어요.';
  end if;
  if not exists (select 1 from jsonb_array_elements(rec.data->'members') m
                 where m->>'id' = p_member_id) then
    raise exception '방에 없는 참여자예요.';
  end if;
  if exists (
    select 1 from jsonb_array_elements(rec.data->'expenses') e
    where e->>'payer_id' = p_member_id
       or exists (select 1 from jsonb_array_elements(e->'items') i
                  where i->'member_ids' @> jsonb_build_array(p_member_id)
                     or i->>'remainder_member_id' = p_member_id)) then
    raise exception '지출에 들어간 사람은 뺄 수 없어요. 먼저 지출에서 빼주세요.';
  end if;
  payload := jsonb_set(rec.data, '{members}', (
    select coalesce(jsonb_agg(m), '[]'::jsonb)
    from jsonb_array_elements(rec.data->'members') m
    where m->>'id' <> p_member_id));
  -- 뺀 사람의 계좌도 지운다.
  payload := payload || jsonb_build_object(
    'accounts', coalesce(rec.data->'accounts', '{}'::jsonb) - p_member_id,
    'version', rec.version + 1, 'last_activity_at', stamp);
  delete from public.room_members
  where room_id = rec.id and member_id::text = p_member_id;
  update public.rooms
  set data = payload, version = rec.version + 1, last_activity_at = stamp
  where id = rec.id;
  return payload;
end;
$$;

create or replace function public.link_toong_member(
  p_room_id uuid, p_historical_id uuid, p_joined_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  joined_actor uuid;
  old_member jsonb;
  new_member jsonb;
  expense jsonb;
  item jsonb;
  merged jsonb;
  stamp timestamptz := now();
  payload jsonb;
begin
  select * into rec from public.rooms where id = p_room_id for update;
  if not found or rec.owner_actor is distinct from auth.uid() then
    raise exception '방장만 기록을 연결할 수 있습니다.';
  end if;
  perform public.toong_guard(rec, true);
  select actor_id into joined_actor from public.room_members
  where room_id = p_room_id and member_id = p_joined_id;
  select value into old_member from jsonb_array_elements(rec.data->'members')
  where value->>'id' = p_historical_id::text;
  select value into new_member from jsonb_array_elements(rec.data->'members')
  where value->>'id' = p_joined_id::text;
  if joined_actor is null or old_member is null or new_member is null or
     old_member->'actor_id' <> 'null'::jsonb or
     p_joined_id::text = rec.data->>'owner_member_id' then
    raise exception '연결할 수 없는 참여자입니다.';
  end if;
  for expense in select value from jsonb_array_elements(rec.data->'expenses') loop
    if expense->>'payer_id' = p_joined_id::text then
      raise exception '새 참여자에게 등록된 지출이 있어 연결할 수 없습니다.';
    end if;
    for item in select value from jsonb_array_elements(expense->'items') loop
      if item->'member_ids' @> jsonb_build_array(p_joined_id::text) or
         item->>'remainder_member_id' = p_joined_id::text then
        raise exception '새 참여자에게 등록된 지출이 있어 연결할 수 없습니다.';
      end if;
    end loop;
  end loop;
  select jsonb_agg(case when m->>'id' = p_historical_id::text
    then jsonb_set(m, '{actor_id}', to_jsonb(joined_actor::text))
    else m end) into merged
  from jsonb_array_elements(rec.data->'members') m
  where m->>'id' <> p_joined_id::text;
  payload := jsonb_set(rec.data, '{members}', merged);
  payload := payload || jsonb_build_object(
    'version', rec.version + 1, 'last_activity_at', stamp);
  delete from public.room_members where room_id = p_room_id and member_id = p_joined_id;
  insert into public.room_members(room_id, actor_id, member_id)
  values(p_room_id, joined_actor, p_historical_id);
  update public.rooms
  set data = payload, version = rec.version + 1, last_activity_at = stamp
  where id = rec.id;
  return payload;
end;
$$;
