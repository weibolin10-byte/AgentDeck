import assert from "node:assert/strict";
import test from "node:test";
import { buildToolRequests, toolDefinitions } from "../src/tool-registry.mjs";

test("tool registry builds parameterized requests with stable retry keys", () => {
  const options = {
    card: {
      name: "会议准备",
      tools: [{ name: "日历" }, { name: "文件" }],
    },
    input: "明天下午开会",
    result: "会议议程",
    responseId: "response-one",
    now: new Date("2026-08-21T12:00:00.000Z"),
  };
  const first = buildToolRequests(options);
  const retry = buildToolRequests(options);

  assert.equal(first.length, 2);
  assert.equal(first[0].toolType, "calendar.create_event");
  assert.equal(first[0].parameters.target, "系统默认日历");
  assert.deepEqual(first[0].editableParameters, ["title", "startDate", "durationMinutes", "notes"]);
  assert.equal(first[0].idempotencyKey, retry[0].idempotencyKey);
  assert.notEqual(first[0].id, retry[0].id);
});

test("registry includes all existing tools and the Shortcuts connector sample", () => {
  assert.deepEqual(
    toolDefinitions.map((definition) => definition.name),
    ["网页搜索", "内容总结", "通知", "文件", "日历", "提醒事项", "快捷指令"],
  );
  const shortcut = toolDefinitions.find((definition) => definition.type === "shortcut.run");
  assert.equal(shortcut.requiresConfirmation, true);
  assert.equal(shortcut.executor, "ios");
});
