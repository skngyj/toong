// 송금 완료 푸시 알림을 보내는 Edge Function.
//
// - 앱이 송금 완료를 표시한 직후 부른다. 로그인한(익명 포함) 사용자만 호출할 수 있다(JWT 검증 켬).
// - 호출한 사람이 방 참여자이고, 방에 그 사람이 방금(10분 안) 표시한 송금 완료가 있을 때만 보낸다.
// - 받는 사람: 그 송금의 보내는 사람·받는 사람 중 호출한 사람이 아닌 쪽.
//
// 비밀 값: FCM_SERVICE_ACCOUNT (Firebase 서비스 계정 JSON 전체). 없으면 아무것도 보내지 않는다.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { fcmMessage, freshMark, googleAccessToken, type Member, transferMessage } from "./push.ts";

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

  let roomId: string, from: string, to: string;
  try {
    const body = await req.json();
    if (body.kind !== "transfer_paid") return json({ error: "알 수 없는 알림이에요." }, 400);
    roomId = String(body.room_id ?? "");
    from = String(body.from ?? "");
    to = String(body.to ?? "");
  } catch {
    return json({ error: "요청 형식이 올바르지 않아요." }, 400);
  }
  if (!/^[0-9a-f-]{36}$/i.test(roomId) || !from || !to) {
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
  const { data: links } = await admin
    .from("room_members")
    .select("actor_id, member_id")
    .eq("room_id", roomId);
  const me = links?.find((l) => l.actor_id === uid)?.member_id;
  if (!me) return json({ error: "참여 중인 방만 알릴 수 있어요." }, 403);

  const mark = freshMark(room.data?.paid_transfers, from, to, String(me), new Date());
  if (!mark) return json({ sent: 0, reason: "no_fresh_mark" });

  const targets = [
    ...new Set(
      (links ?? [])
        .filter((l) => [from, to].includes(String(l.member_id)) && l.actor_id !== uid)
        .map((l) => l.actor_id as string),
    ),
  ];
  if (targets.length === 0) return json({ sent: 0, reason: "no_target" });
  const { data: tokens } = await admin
    .from("toong_push_tokens")
    .select("token")
    .in("actor_id", targets);
  if (!tokens?.length) return json({ sent: 0, reason: "no_token" });

  const raw = Deno.env.get("FCM_SERVICE_ACCOUNT");
  if (!raw) return json({ sent: 0, reason: "not_configured" });
  const sa = JSON.parse(raw);
  const access = await googleAccessToken(sa);
  const { title, body } = transferMessage(
    String(room.data?.name ?? ""),
    (room.data?.members ?? []) as Member[],
    mark,
  );
  let sent = 0;
  const stale: string[] = [];
  for (const { token } of tokens) {
    const res = await fetch(
      `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`,
      {
        method: "POST",
        headers: { Authorization: `Bearer ${access}`, "Content-Type": "application/json" },
        body: JSON.stringify(fcmMessage(token, title, body, roomId)),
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
