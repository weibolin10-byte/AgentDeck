import assert from "node:assert/strict";
import test from "node:test";
import { CloudJobScheduler } from "../src/job-scheduler.mjs";
import { DeviceSyncStore } from "../src/sync-store.mjs";

test("cloud scheduler executes each due card once and stores its result", async () => {
  const syncStore = new DeviceSyncStore();
  const registration = await syncStore.registerDevice({
    deviceId: "scheduler-device",
    deviceName: "Scheduler iPhone",
  });
  await syncStore.putSnapshot(registration.syncToken, {
    baseVersion: 0,
    cards: [{
      id: "scheduled-card",
      name: "AI 早报",
      summary: "生成早报",
      instructions: "生成简洁早报",
      schedule: "每天 09:00",
      isEnabled: true,
      requiresApproval: false,
      tools: [],
      runs: [],
    }],
  });
  await syncStore.registerPushToken(registration.syncToken, {
    deviceToken: "aabbcc",
    environment: "development",
  });

  let calls = 0;
  const notifications = [];
  const scheduler = new CloudJobScheduler({
    syncStore,
    timeZone: "Asia/Shanghai",
    logger: { error() {} },
    harness: {
      async runAgent() {
        calls += 1;
        return { result: "今日早报", sources: [], usedTools: [], pendingActions: [] };
      },
    },
    notifier: {
      async send(token, payload) {
        notifications.push({ token, payload });
      },
    },
  });
  const now = new Date("2026-08-21T01:05:00.000Z");

  const first = await scheduler.tick(now);
  const second = await scheduler.tick(now);
  const snapshot = await syncStore.getSnapshot(registration.syncToken);

  assert.deepEqual(first, { claimed: 1, completed: 1 });
  assert.deepEqual(second, { claimed: 0, completed: 0 });
  assert.equal(calls, 1);
  assert.equal(snapshot.cards[0].runs[0].result, "今日早报");
  assert.match(snapshot.cards[0].runs[0].scheduledExecutionID, /scheduled-card:2026-08-21:9:0/);
  assert.equal(snapshot.version, 2);
  assert.equal(notifications.length, 1);
  assert.equal(notifications[0].token, "aabbcc");
});

test("structured schedules respect weekdays and clear one-time rules", async () => {
  const syncStore = new DeviceSyncStore();
  const registration = await syncStore.registerDevice({
    deviceId: "structured-scheduler-device",
    deviceName: "Structured Scheduler iPhone",
  });
  const onceDate = new Date("2026-08-22T01:00:00.000Z");
  const swiftOnceDate = onceDate.getTime() / 1_000 - 978_307_200;
  await syncStore.putSnapshot(registration.syncToken, {
    baseVersion: 0,
    cards: [
      {
        id: "weekday-card",
        name: "工作日报",
        instructions: "生成日报",
        schedule: "工作日 09:00",
        scheduleRule: {
          kind: "weekdays",
          hour: 9,
          minute: 0,
          weekdays: [2],
          onceDate: null,
          missedRunPolicy: "skip",
        },
        isEnabled: true,
        requiresApproval: false,
        tools: [],
        runs: [],
      },
      {
        id: "once-card",
        name: "一次任务",
        instructions: "执行一次",
        schedule: "一次性",
        scheduleRule: {
          kind: "once",
          hour: 9,
          minute: 0,
          weekdays: [2],
          onceDate: swiftOnceDate,
          missedRunPolicy: "runWhenAvailable",
        },
        isEnabled: true,
        requiresApproval: false,
        tools: [],
        runs: [],
      },
    ],
  });

  const saturday = new Date("2026-08-22T01:05:00.000Z");
  const jobs = await syncStore.claimDueRuns(saturday, "Asia/Shanghai");
  assert.equal(jobs.length, 1);
  assert.equal(jobs[0].cardId, "once-card");
  await syncStore.completeScheduledRun(jobs[0], { id: "run", scheduledExecutionID: jobs[0].claimKey });

  const snapshot = await syncStore.getSnapshot(registration.syncToken);
  const onceCard = snapshot.cards.find((card) => card.id === "once-card");
  assert.equal(onceCard.schedule, null);
  assert.equal(onceCard.scheduleRule, null);
});
