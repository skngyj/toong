// 방 소식 푸시 알림을 보내는 Edge Function.
//
// 앱이 일이 생긴 직후 부른다. 로그인한(익명 포함) 사용자만 호출할 수 있다(JWT 검증 켬).
// - transfer_paid: 방금(10분 안) 표시한 송금 완료 → 그 송금의 상대방
// - expense_added: 부른 사람이 넣은 지출 → 다른 참여자 모두
// - room_completed: 방장이 완료한 방 → 다른 참여자 모두
// - member_joined: 방에 들어온 사람 → 방장
// 부른 사람이 방 참여자이고 방에 실제로 그 일이 있을 때만, 같은 일은 한 번만(toong_push_sent) 보낸다.
//
// 비밀 값: FCM_SERVICE_ACCOUNT (Firebase 서비스 계정 JSON 전체). 없으면 아무것도 보내지 않는다.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { fcmMessage, googleAccessToken, type Link, plan, type Request } from "./push.ts";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return json({ error: "POST로 요청해주세요." }, 405);

  const authorization = req.headers.get("Authorization");
  if (!authorization) return json({ error: "로그인이 필요합니다." }, 401);

  let request: Request;
  let roomId: string;
  try {
    const body = await req.json();
    roomId = String(body.room_id ?? "");
    request = {
      kind: String(body.kind ?? ""),
      from: body.from == null ? undefined : String(body.from),
      to: body.to == null ? undefined : String(body.to),
      expense_id: body.expense_id == null ? undefined : String(body.expense_id),
    };
  } catch {
    return json({ error: "요청 형식이 올바르지 않아요." }, 400);
  }
  if (!/^[0-9a-f-]{36}$/i.test(roomId)) {
    return json({ error: "요청 형식이 올바르지 않아요." }, 400);
  }

  const url = Deno.env.get("SUPABASE_URL")!;
  const asUser = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: authorization } },
  });
  const { data: user } = await asUser.auth.getUser();
  const uid = user?.user?.id;
  if (!uid) return json({ error: "로그인이 필요합니다." }, 401);

  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: room } = await admin.from("rooms").select("id, data").eq("id", roomId).maybeSingle();
  if (!room) return json({ error: "방을 찾을 수 없어요." }, 404);
  const { data: rows } = await admin
    .from("room_members")
    .select("actor_id, member_id")
    .eq("room_id", roomId);
  const links = (rows ?? []).map((l) => ({
    actor_id: String(l.actor_id),
    member_id: String(l.member_id),
  })) as Link[];
  const me = links.find((l) => l.actor_id === uid)?.member_id;
  if (!me) return json({ error: "참여 중인 방만 알릴 수 있어요." }, 403);

  const p = plan(request, roomId, room.data ?? {}, links, uid, me, new Date());
  if ("reason" in p) {
    const status = p.reason === "unknown_kind" ? 400 : 200;
    return json({ sent: 0, reason: p.reason }, status);
  }
  if (p.targets.length === 0) return json({ sent: 0, reason: "no_target" });

  // 같은 일은 한 번만 알린다. 이미 적혀 있으면(키 중복) 보내지 않는다.
  const { error: dup } = await admin.from("toong_push_sent").insert({ room_id: roomId, key: p.key });
  if (dup) return json({ sent: 0, reason: "already_sent" });

  const { data: tokens } = await admin
    .from("toong_push_tokens")
    .select("token")
    .in("actor_id", p.targets);
  if (!tokens?.length) return json({ sent: 0, reason: "no_token" });

  const raw = Deno.env.get("FCM_SERVICE_ACCOUNT");
  if (!raw) return json({ sent: 0, reason: "not_configured" });
  const sa = JSON.parse(raw);
  const access = await googleAccessToken(sa);
  let sent = 0;
  const stale: string[] = [];
  for (const { token } of tokens) {
    const res = await fetch(
      `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`,
      {
        method: "POST",
        headers: { Authorization: `Bearer ${access}`, "Content-Type": "application/json" },
        body: JSON.stringify(fcmMessage(token, p.title, p.body, roomId, p.tag)),
      },
    );
    if (res.ok) {
      sent++;
    } else {
      const text = await res.text();
      // 앱을 지웠거나 토큰이 바뀐 기기는 지운다.
      if (res.status === 404 || text.includes("UNREGISTERED")) stale.push(token);
      else console.error("fcm", res.status, text.slice(0, 300));
    }
  }
  if (stale.length) await admin.from("toong_push_tokens").delete().in("token", stale);
  return json({ sent });
});
