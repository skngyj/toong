-- 방 나가기와 같은 이름 이어받기.
-- Run after 202612040001_golden_bell.sql.
--
-- 이어받기: 방장이 앱 없이 추가한 사람(actor_id가 null, "미연결")과 같은 이름으로 입장하면
-- 새 사람을 만들지 않고 그 자리에 연결한다. 지출·송금 완료 표시·계좌가 그대로 이어진다.
-- 나가기: 참여자(방장 제외)가 방을 나간다. 지출이나 잔돈에 들어간 사람은 정산이 깨지지 않게
-- "미연결"로 남기고, 아니면 참여자 목록에서 뺀다. 나가는 것은 입력이 아니므로 마지막 입력
-- 시각은 바꾸지 않는다.

-- 입장 전에 같은 이름의 미연결 참여자가 있는지 확인한다. 방 코드가 유효해야 한다.
create or replace function public.peek_toong_claim(p_code text, p_nickname text)
returns boolean language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
begin
  perform public.toong_require_user();
  select * into rec from public.rooms where code = upper(trim(p_code));
  if not found then raise exception '방 코드를 찾을 수 없습니다.'; end if;
  perform public.toong_guard(rec, false);
  if exists (select 1 from public.room_members
             where room_id = rec.id and actor_id = auth.uid()) then
    return false;
  end if;
  perform public.toong_guard(rec, true);
  if rec.code_expires_at is null or rec.code_expires_at <= now() then
    raise exception '만료된 방 코드예요. 방장에게 새 코드를 받아주세요.';
  end if;
  return exists (
    select 1 from jsonb_array_elements(rec.data->'members') m
    where m->>'name' = trim(p_nickname)
      and (m->'actor_id' is null or m->'actor_id' = 'null'::jsonb));
end;
$$;

-- 같은 이름의 미연결 참여자 자리로 입장한다.
create or replace function public.claim_toong_member(p_code text, p_nickname text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  target jsonb;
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
  if exists (select 1 from public.room_members
             where room_id = rec.id and actor_id = auth.uid()) then
    return rec.data;
  end if;
  perform public.toong_guard(rec, true);
  if rec.code_expires_at is null or rec.code_expires_at <= now() then
    raise exception '만료된 방 코드예요. 방장에게 새 코드를 받아주세요.';
  end if;
  select m into target from jsonb_array_elements(rec.data->'members') m
  where m->>'name' = trim(p_nickname)
    and (m->'actor_id' is null or m->'actor_id' = 'null'::jsonb)
  limit 1;
  if target is null then
    raise exception '이어받을 참여자가 없어요. 새로 입장해주세요.';
  end if;
  select jsonb_agg(case when m->>'id' = target->>'id'
    then m || jsonb_build_object('actor_id', auth.uid()::text) else m end
    order by ord) into payload
  from jsonb_array_elements(rec.data->'members') with ordinality as t(m, ord);
  payload := jsonb_set(rec.data, '{members}', payload) || jsonb_build_object(
    'version', rec.version + 1, 'last_activity_at', stamp);
  update public.rooms
  set data = payload, version = rec.version + 1, last_activity_at = stamp
  where id = rec.id;
  insert into public.room_members(room_id, actor_id, member_id)
  values (rec.id, auth.uid(), (target->>'id')::uuid);
  return payload;
end;
$$;

-- 참여자가 방을 나간다. 방장은 나갈 수 없다(방 삭제를 쓴다).
create or replace function public.leave_toong_room(p_room_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  me text;
  used boolean;
  payload jsonb;
begin
  perform public.toong_require_user();
  select * into rec from public.rooms where id = p_room_id for update;
  if not found then raise exception '방을 찾을 수 없어요.'; end if;
  select member_id::text into me from public.room_members
  where room_id = rec.id and actor_id = auth.uid();
  if me is null then raise exception '참여 중인 방이 아니에요.'; end if;
  if rec.owner_actor = auth.uid() then
    raise exception '방장은 나갈 수 없어요. 방을 삭제해주세요.';
  end if;
  used := exists (
    select 1 from jsonb_array_elements(rec.data->'expenses') e
    where e->>'payer_id' = me
       or exists (select 1 from jsonb_array_elements(e->'items') i
                  where i->'member_ids' @> jsonb_build_array(me)
                     or i->>'remainder_member_id' = me));
  if used then
    -- 정산이 깨지지 않게 미연결로 남긴다. 다시 들어오면 이어받을 수 있다.
    select jsonb_agg(case when m->>'id' = me
      then m || jsonb_build_object('actor_id', null) else m end order by ord)
    into payload
    from jsonb_array_elements(rec.data->'members') with ordinality as t(m, ord);
    payload := jsonb_set(rec.data, '{members}', payload);
  else
    payload := jsonb_set(rec.data, '{members}', (
      select coalesce(jsonb_agg(m order by ord), '[]'::jsonb)
      from jsonb_array_elements(rec.data->'members') with ordinality as t(m, ord)
      where m->>'id' <> me));
    payload := payload || jsonb_build_object(
      'accounts', coalesce(rec.data->'accounts', '{}'::jsonb) - me);
  end if;
  payload := payload || jsonb_build_object('version', rec.version + 1);
  update public.rooms set data = payload, version = rec.version + 1
  where id = rec.id;
  delete from public.room_members where room_id = rec.id and actor_id = auth.uid();
end;
$$;

revoke all on function public.peek_toong_claim(text, text) from public, anon;
revoke all on function public.claim_toong_member(text, text) from public, anon;
revoke all on function public.leave_toong_room(uuid) from public, anon;
grant execute on function public.peek_toong_claim(text, text) to authenticated;
grant execute on function public.claim_toong_member(text, text) to authenticated;
grant execute on function public.leave_toong_room(uuid) to authenticated;
