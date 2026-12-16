-- 이미 보낸 푸시 알림. 같은 일(지출 하나, 정산 완료, 한 사람의 입장, 송금 표시 하나)은 한 번만 알린다.
-- 앱이 같은 요청을 여러 번 보내도 Edge Function이 여기 먼저 적고 성공한 경우에만 보낸다.
create table if not exists public.toong_push_sent (
  room_id uuid not null references public.rooms(id) on delete cascade,
  key text not null check (char_length(key) between 1 and 300),
  sent_at timestamptz not null default now(),
  primary key (room_id, key)
);
alter table public.toong_push_sent enable row level security;
revoke all on table public.toong_push_sent from public, anon, authenticated;
grant select, insert on table public.toong_push_sent to service_role;
