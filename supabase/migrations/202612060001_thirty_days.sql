-- 방 삭제 기한을 30일로 늘리고, 얼리기를 "입력 잠금"으로 바꾼다.
-- Run after 202612050001_leave_claim.sql.
--
-- 정산을 완료하지 않은 방은 마지막 입력 후 30일 동안 입력이 없으면 삭제된다(이전 48시간).
-- 완료한 방은 지금처럼 12시간 뒤 삭제된다. 30일이면 연장이 필요 없으므로 앱에서 연장을 없앤다
-- (이전 앱이 부르면 마지막 입력 시각만 지금으로 바뀐다).
-- 얼리기는 삭제 시간을 멈추지 않는다. 방장이 얼리면 녹일 때까지 누구도 지출을 넣거나 고칠 수
-- 없다. 얼리고 녹이는 것도 입력으로 쳐서 30일을 다시 센다. 동시에 얼릴 수 있는 방 수 제한은 없앤다.

create or replace function public.toong_set_expiry() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  new.expires_at := coalesce(
    (new.data->>'completed_at')::timestamptz + interval '12 hours',
    new.last_activity_at + interval '30 days');
  return new;
end;
$$;

create or replace function public.toong_guard(rec public.rooms, p_editing boolean)
returns void language plpgsql set search_path = public, pg_temp as $$
begin
  if rec.expires_at <= now() then
    raise exception '30일 동안 입력이 없어 삭제된 방입니다.';
  end if;
  if p_editing and rec.data->>'completed_at' is not null then
    raise exception '정산이 완료된 방입니다. 고치려면 정산을 복제해주세요.';
  end if;
  if p_editing and rec.data->>'frozen_at' is not null then
    raise exception '얼린 방입니다. 방장이 녹인 뒤에 입력할 수 있어요.';
  end if;
end;
$$;

create or replace function public.extend_toong_room(p_room_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  stamp timestamptz := now();
  payload jsonb;
begin
  select * into rec from public.rooms where id = p_room_id for update;
  if not found or rec.owner_actor is distinct from auth.uid() then
    raise exception '방장만 할 수 있어요.';
  end if;
  perform public.toong_guard(rec, true);
  payload := rec.data || jsonb_build_object(
    'version', rec.version + 1, 'last_activity_at', stamp);
  update public.rooms
  set data = payload, version = rec.version + 1, last_activity_at = stamp
  where id = rec.id;
  return payload;
end;
$$;

-- 얼리기: 녹일 때까지 입력을 잠근다. 방장만.
create or replace function public.freeze_toong_room(p_room_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  stamp timestamptz := now();
  payload jsonb;
begin
  select * into rec from public.rooms where id = p_room_id for update;
  if not found or rec.owner_actor is distinct from auth.uid() then
    raise exception '방장만 할 수 있어요.';
  end if;
  perform public.toong_guard(rec, true);
  payload := rec.data || jsonb_build_object(
    'version', rec.version + 1, 'frozen_at', stamp, 'last_activity_at', stamp);
  update public.rooms
  set data = payload, version = rec.version + 1, last_activity_at = stamp
  where id = rec.id;
  return payload;
end;
$$;

-- 지금 있는 방의 삭제 시각을 새 규칙으로 다시 계산한다(트리거가 계산한다).
update public.rooms set last_activity_at = last_activity_at;
