-- FCM 푸시 알림을 받을 기기 토큰. 앱이 자기 토큰만 등록하고, 읽기는 Edge Function(service role)만 한다.
create table if not exists public.toong_push_tokens (
  token text primary key check (char_length(token) between 20 and 4096),
  actor_id uuid not null references auth.users(id) on delete cascade,
  updated_at timestamptz not null default now()
);
create index if not exists toong_push_tokens_actor on public.toong_push_tokens(actor_id);
alter table public.toong_push_tokens enable row level security;
revoke all on table public.toong_push_tokens from public, anon, authenticated;

-- 이 기기의 토큰을 지금 사용자에게 연결한다. 같은 토큰이 다른 사용자에 있었으면 옮긴다.
-- 한 사용자당 최근 10개만 남긴다.
create or replace function public.register_toong_push_token(p_token text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public.toong_require_user();
  if p_token is null or char_length(p_token) not between 20 and 4096 then
    raise exception '알림 토큰이 올바르지 않아요.';
  end if;
  insert into public.toong_push_tokens(token, actor_id, updated_at)
  values (p_token, auth.uid(), now())
  on conflict (token) do update set actor_id = excluded.actor_id, updated_at = now();
  delete from public.toong_push_tokens
  where actor_id = auth.uid() and token in (
    select token from public.toong_push_tokens
    where actor_id = auth.uid()
    order by updated_at desc offset 10);
end;
$$;

revoke all on function public.register_toong_push_token(text) from public, anon;
grant execute on function public.register_toong_push_token(text) to authenticated;

-- 푸시를 보내는 Edge Function(service role)은 방·참여자를 읽고, 토큰을 읽고 지운다.
grant select on table public.rooms, public.room_members to service_role;
grant select, delete on table public.toong_push_tokens to service_role;
