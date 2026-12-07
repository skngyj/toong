-- 계좌 등록에 증권사 10곳을 더한다(CMA 등).
-- Run after 202612060001_thirty_days.sql.
--
-- set_toong_account가 받는 은행 코드에 증권사 코드를 더한다. 나머지 규칙은 같다.

create or replace function public.set_toong_account(
  p_room_id uuid, p_member_id text, p_bank text, p_number text, p_holder text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  rec public.rooms%rowtype;
  me uuid;
  target jsonb;
  digits text;
  holder text := btrim(coalesce(p_holder, ''));
  accounts jsonb;
  payload jsonb;
begin
  perform public.toong_require_user();
  select * into rec from public.rooms where id = p_room_id for update;
  if not found then raise exception '방을 찾을 수 없어요.'; end if;
  -- 얼린 방과 완료된 방에서도 등록할 수 있다(정산이 끝난 뒤 송금하는 경우가 많다).
  perform public.toong_guard(rec, false);
  select member_id into me from public.room_members
  where room_id = rec.id and actor_id = auth.uid();
  if me is null then raise exception '참여 중인 방만 계좌를 등록할 수 있어요.'; end if;
  select m into target from jsonb_array_elements(rec.data->'members') m
  where m->>'id' = p_member_id;
  if target is null then raise exception '방에 없는 참여자예요.'; end if;
  if me::text <> p_member_id and not (
       rec.owner_actor = auth.uid() and coalesce(target->>'actor_id', '') = '') then
    raise exception '본인 계좌만 등록할 수 있어요. 앱 없이 추가한 사람은 방장이 넣을 수 있어요.';
  end if;
  accounts := coalesce(rec.data->'accounts', '{}'::jsonb);
  if p_bank is null then
    accounts := accounts - p_member_id;
  else
    digits := regexp_replace(coalesce(p_number, ''), '-', '', 'g');
    if p_bank not in ('kb','shinhan','woori','hana','nh','nhlocal','ibk','kakao','toss','kbank','sc','citi','suhyup','mg','cu','epost','busan','kyongnam','im','kj','jb','jeju','kdb','savings','sanlim',
      'daishin','miraeasset','samsungsec','shinhansec','nhsec','kbsec','kiwoom','tosssec','hanasec','kis') or
       coalesce(p_number, '') !~ '^[0-9-]{8,24}$' or
       length(digits) not between 8 and 20 or
       length(holder) not between 1 and 20 then
      raise exception '은행, 계좌번호(숫자 8~20자리), 예금주(20자 이내)를 확인해주세요.';
    end if;
    accounts := accounts || jsonb_build_object(p_member_id, jsonb_build_object(
      'bank', p_bank, 'number', p_number, 'holder', holder,
      'by', me::text, 'at', now()));
  end if;
  payload := rec.data || jsonb_build_object(
    'accounts', accounts, 'version', rec.version + 1);
  update public.rooms set data = payload, version = rec.version + 1 where id = rec.id;
  return payload;
end;
$$;

revoke all on function public.set_toong_account(uuid, text, text, text, text) from public, anon;
grant execute on function public.set_toong_account(uuid, text, text, text, text) to authenticated;
