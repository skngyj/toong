import { assertEquals } from "jsr:@std/assert@1";
import { fcmMessage, freshMark, plan } from "./push.ts";

const now = new Date("2026-12-13T12:00:00Z");
const marks = [{ from: "a", to: "b", amount: 15000, by: "a", at: "2026-12-13T11:59:00Z" }];
const links = [
  { actor_id: "ua", member_id: "a" },
  { actor_id: "ub", member_id: "b" },
  { actor_id: "uc", member_id: "c" },
];
const data = {
  name: "금요일 모임",
  owner_member_id: "a",
  members: [{ id: "a", name: "민수" }, { id: "b", name: "지수" }, { id: "c", name: "현우" }],
  paid_transfers: marks,
  expenses: [{
    id: "e1",
    title: "분식",
    added_by: "b",
    items: [{ amount: 9000 }, { amount: 18000 }],
  }],
};

Deno.test("방금 그 사람이 표시한 송금만 알린다", () => {
  assertEquals(freshMark(marks, "a", "b", "a", now)?.amount, 15000);
  assertEquals(freshMark(marks, "a", "b", "b", now), null);
  assertEquals(freshMark(marks, "a", "b", "a", new Date("2026-12-13T12:30:00Z")), null);
});

Deno.test("송금 완료는 상대방에게", () => {
  const p = plan({ kind: "transfer_paid", from: "a", to: "b" }, "r", data, links, "ua", "a", now);
  assertEquals("targets" in p && p.targets, ["ub"]);
  assertEquals("body" in p && p.body, "민수 → 지수 15,000원이 송금 완료로 표시됐어요.");
});

Deno.test("새 지출은 넣은 사람만 알리고 다른 참여자 모두에게", () => {
  const p = plan({ kind: "expense_added", expense_id: "e1" }, "r", data, links, "ub", "b", now);
  assertEquals("targets" in p && p.targets, ["ua", "uc"]);
  assertEquals("body" in p && p.body, "지수 님이 '분식' 27,000원을 넣었어요.");
  const other = plan({ kind: "expense_added", expense_id: "e1" }, "r", data, links, "uc", "c", now);
  assertEquals(other, { reason: "not_added_by_caller" });
});

Deno.test("정산 완료는 완료된 방의 방장만", () => {
  assertEquals(plan({ kind: "room_completed" }, "r", data, links, "ua", "a", now), {
    reason: "not_completed",
  });
  const done = { ...data, completed_at: "2026-12-13T11:00:00Z" };
  const p = plan({ kind: "room_completed" }, "r", done, links, "ua", "a", now);
  assertEquals("targets" in p && p.targets, ["ub", "uc"]);
  assertEquals(plan({ kind: "room_completed" }, "r", done, links, "ub", "b", now), {
    reason: "not_owner",
  });
});

Deno.test("입장은 방장에게", () => {
  const p = plan({ kind: "member_joined" }, "r", data, links, "uc", "c", now);
  assertEquals("targets" in p && p.targets, ["ua"]);
  assertEquals("body" in p && p.body, "현우 님이 방에 들어왔어요.");
  assertEquals(fcmMessage("t", "x", "y", "r", "g").message.android.notification.tag, "g");
});
