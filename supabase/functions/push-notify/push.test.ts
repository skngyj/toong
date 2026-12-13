import { assertEquals } from "jsr:@std/assert@1";
import { fcmMessage, freshMark, transferMessage } from "./push.ts";

const now = new Date("2026-12-13T12:00:00Z");
const marks = [{ from: "a", to: "b", amount: 15000, by: "a", at: "2026-12-13T11:59:00Z" }];

Deno.test("방금 그 사람이 표시한 송금만 알린다", () => {
  assertEquals(freshMark(marks, "a", "b", "a", now)?.amount, 15000);
  assertEquals(freshMark(marks, "a", "b", "b", now), null);
  assertEquals(freshMark(marks, "b", "a", "a", now), null);
  assertEquals(freshMark(marks, "a", "b", "a", new Date("2026-12-13T12:30:00Z")), null);
  assertEquals(freshMark(null, "a", "b", "a", now), null);
});

Deno.test("알림 글", () => {
  const m = transferMessage("금요일 모임", [{ id: "a", name: "민수" }, { id: "b", name: "지수" }], marks[0]);
  assertEquals(m.title, "「금요일 모임」 송금 완료");
  assertEquals(m.body, "민수 → 지수 15,000원이 송금 완료로 표시됐어요.");
  assertEquals(fcmMessage("t", "x", "y", "r").message.android.notification.channel_id, "toong_push");
});
