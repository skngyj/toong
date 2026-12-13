// 송금 완료 푸시 알림을 만드는 순수 함수들. index.ts가 쓰고 push.test.ts가 확인한다.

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

export function transferMessage(roomName: string, members: Member[], mark: Mark) {
  const name = (id: string) => members.find((m) => m.id === id)?.name ?? "알 수 없음";
  return {
    title: `「${roomName}」 송금 완료`,
    body: `${name(mark.from)} → ${name(mark.to)} ${won(mark.amount)}이 송금 완료로 표시됐어요.`,
  };
}

/// FCM HTTP v1 메시지 한 건.
export function fcmMessage(token: string, title: string, body: string, roomId: string) {
  return {
    message: {
      token,
      notification: { title, body },
      data: { room_id: roomId },
      android: { priority: "high", notification: { channel_id: "toong_push" } },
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
