-- 지출 하나 삭제. Run after 202612060002_securities.sql.
--
-- 고치기와 같은 규칙: 방장은 모든 지출, 참여자는 "참여자도 지출 추가"가 켜진 방에서
-- 자기가 추가한 지출만 지운다. 얼린 방·완료된 방에서는 못 지운다. 지우는 것도 입력이라
-- 마지막 입력 시각(30일 삭제 기한)을 새로 센다. 그 지출의 항목과 잔돈 부담자도 함께 사라진다.
create or replace function public.delete_toong_expense(p_room_id uuid, p_expense_id text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  me uuid;
  is_owner boolean;
  prev jsonb;
  stamp timestamptz := now();
  payload jsonb;
begin
  perform public.toong_require_user();
  select * into rec from public.rooms where id = p_room_id for update;
  if not found then raise exception '방을 찾을 수 없어요.'; end if;
  perform public.toong_guard(rec, true);
  select member_id into me from public.room_members
  where room_id = rec.id and actor_id = auth.uid();
  if me is null then raise exception '참여 중인 방만 지출을 지울 수 있어요.'; end if;
  is_owner := rec.owner_actor = auth.uid();
  select e into prev from jsonb_array_elements(rec.data->'expenses') e
  where e->>'id' = p_expense_id;
  if prev is null then raise exception '이미 지워진 지출이에요.'; end if;
  if not is_owner and (
       coalesce((rec.data->>'member_expenses')::boolean, false) is not true or
       prev->>'added_by' is distinct from me::text) then
    raise exception '다른 사람이 추가한 지출은 지울 수 없어요.';
  end if;
  payload := rec.data || jsonb_build_object(
    'expenses', (
      select coalesce(jsonb_agg(e order by ord), '[]'::jsonb)
      from jsonb_array_elements(rec.data->'expenses') with ordinality as t(e, ord)
      where e->>'id' <> p_expense_id),
    'version', rec.version + 1,
    'last_activity_at', stamp);
  update public.rooms
  set data = payload, version = rec.version + 1, last_activity_at = stamp
  where id = rec.id;
  return payload;
end;
$$;

revoke all on function public.delete_toong_expense(uuid, text) from public, anon;
grant execute on function public.delete_toong_expense(uuid, text) to authenticated;
