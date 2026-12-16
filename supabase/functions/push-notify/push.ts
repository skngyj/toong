// 방 소식 푸시 알림(송금 완료, 새 지출, 정산 완료, 입장)을 정하고 만드는 함수들. index.ts가 쓰고 push.test.ts가 확인한다.

export type Mark = { from: string; to: string; amount: number; by: string; at: string };
export type Member = { id: string; name: string };

/// 방금 [by]가 표시한 [from] → [to] 송금 완료 표시. 오래된 표시(다시 보내기 방지)나 없는 표시면 null.
export function freshMark(
  marks: unknown,
  from: string,
  to: string,
  by: string,
  now: Date,
  maxAgeMs = 10 * 60 * 1000,
): Mark | null {
  if (!Array.isArray(marks)) return null;
  const mark = marks.find((m) => m?.from === from && m?.to === to) as Mark | undefined;
  if (!mark || mark.by !== by) return null;
  const at = Date.parse(mark.at);
  if (Number.isNaN(at) || now.getTime() - at > maxAgeMs || at - now.getTime() > 60_000) return null;
  return mark;
}

export function won(amount: number): string {
  return `${amount.toLocaleString("en-US")}원`;
}

export type Link = { actor_id: string; member_id: string };
export type Request = { kind: string; from?: string; to?: string; expense_id?: string };

/// 보낼 알림 한 건. 보내지 않을 때는 reason만 있다.
export type Plan =
  | { key: string; targets: string[]; title: string; body: string; tag: string }
  | { reason: string };

// deno-lint-ignore no-explicit-any
type RoomData = Record<string, any>;

/// 요청과 방의 지금 상태를 보고 누구에게 어떤 알림을 보낼지 정한다.
/// [uid]는 부른 사람, [me]는 그 사람의 방 참여자 id. 방에 실제로 그 일이 있을 때만 보낸다.
export function plan(
  req: Request,
  roomId: string,
  data: RoomData,
  links: Link[],
  uid: string,
  me: string,
  now: Date,
): Plan {
  const members = (data.members ?? []) as Member[];
  const name = (id: string) => members.find((m) => m.id === id)?.name ?? "알 수 없음";
  const room = String(data.name ?? "");
  const actorsOf = (ids: string[]) => [
    ...new Set(
      links.filter((l) => ids.includes(String(l.member_id)) && l.actor_id !== uid).map((l) =>
        l.actor_id
      ),
    ),
  ];
  const everyoneElse = [...new Set(links.filter((l) => l.actor_id !== uid).map((l) => l.actor_id))];

  switch (req.kind) {
    case "transfer_paid": {
      const from = String(req.from ?? "");
      const to = String(req.to ?? "");
      const mark = freshMark(data.paid_transfers, from, to, me, now);
      if (!mark) return { reason: "no_fresh_mark" };
      return {
        key: `transfer:${from}:${to}:${mark.at}`,
        targets: actorsOf([from, to]),
        title: `「${room}」 송금 완료`,
        body: `${name(from)} → ${name(to)} ${won(mark.amount)}이 송금 완료로 표시됐어요.`,
        tag: `room:${roomId}:transfer:${from}:${to}`,
      };
    }
    case "expense_added": {
      const id = String(req.expense_id ?? "");
      const expense = (data.expenses ?? []).find((e: RoomData) => e?.id === id);
      if (!expense) return { reason: "no_expense" };
      if (expense.added_by !== me) return { reason: "not_added_by_caller" };
      const total = (expense.items ?? []).reduce(
        (sum: number, item: RoomData) => sum + (Number(item?.amount) || 0),
        0,
      );
      return {
        key: `expense:${id}`,
        targets: everyoneElse,
        title: `「${room}」 새 지출`,
        body: `${name(me)} 님이 '${expense.title}' ${won(total)}을 넣었어요.`,
        tag: `room:${roomId}:expense`,
      };
    }
    case "room_completed": {
      if (!data.completed_at) return { reason: "not_completed" };
      if (data.owner_member_id !== me) return { reason: "not_owner" };
      return {
        key: "complete",
        targets: everyoneElse,
        title: `「${room}」 정산 완료`,
        body: "정산이 끝났어요. 보낼 돈과 받을 돈을 확인해 보세요.",
        tag: `room:${roomId}:complete`,
      };
    }
    case "member_joined": {
      return {
        key: `join:${me}`,
        targets: actorsOf([String(data.owner_member_id ?? "")]),
        title: `「${room}」`,
        body: `${name(me)} 님이 방에 들어왔어요.`,
        tag: `room:${roomId}:join`,
      };
    }
    default:
      return { reason: "unknown_kind" };
  }
}

/// FCM HTTP v1 메시지 한 건. 같은 [tag]의 알림은 새 것으로 바뀐다.
export function fcmMessage(token: string, title: string, body: string, roomId: string, tag: string) {
  return {
    message: {
      token,
      notification: { title, body },
      data: { room_id: roomId },
      android: { priority: "high", notification: { channel_id: "toong_push", tag } },
    },
  };
}

function base64url(bytes: Uint8Array | string): string {
  const raw = typeof bytes === "string" ? new TextEncoder().encode(bytes) : bytes;
  let s = "";
  for (const b of raw) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export type ServiceAccount = { client_email: string; private_key: string; project_id: string };

/// 서비스 계정으로 서명한 JWT를 Google OAuth 토큰으로 바꾼다.
export async function googleAccessToken(sa: ServiceAccount, now = Date.now()): Promise<string> {
  const iat = Math.floor(now / 1000);
  const header = base64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = base64url(JSON.stringify({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat,
    exp: iat + 3600,
  }));
  const pem = sa.private_key.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey(
    "pkcs8",
    der,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(
    await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(`${header}.${claims}`)),
  );
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${header}.${claims}.${base64url(signature)}`,
    }),
  });
  if (!res.ok) throw new Error(`google token ${res.status}`);
  return (await res.json()).access_token;
}
