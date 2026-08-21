import { randomUUID } from "node:crypto";

export class CloudJobScheduler {
  constructor({ harness, syncStore, notifier = null, logger = console, timeZone = "Asia/Shanghai" }) {
    this.harness = harness;
    this.syncStore = syncStore;
    this.logger = logger;
    this.timeZone = timeZone;
    this.notifier = notifier;
    this.timer = null;
    this.isTicking = false;
  }

  start(intervalMilliseconds = 60_000) {
    if (this.timer) return;
    this.timer = setInterval(() => this.tick(), intervalMilliseconds);
    this.timer.unref?.();
    void this.tick();
  }

  stop() {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
  }

  async tick(now = new Date()) {
    if (this.isTicking) return { claimed: 0, completed: 0 };
    this.isTicking = true;
    let completed = 0;
    try {
      const jobs = await this.syncStore.claimDueRuns(now, this.timeZone);
      for (const job of jobs) {
        try {
          const response = await this.harness.runAgent(job.card, "");
          await this.syncStore.completeScheduledRun(job, makeRun({ response, now, job }));
          await this.notify(job, "任务已完成", `${job.card.name} 已生成新结果`);
          completed += 1;
        } catch (error) {
          this.logger.error(error);
          await this.syncStore.completeScheduledRun(job, makeFailureRun({ error, now, job }));
          await this.notify(job, "任务执行失败", `${job.card.name} 需要你的关注`);
        }
      }
      return { claimed: jobs.length, completed };
    } finally {
      this.isTicking = false;
    }
  }

  async notify(job, title, body) {
    if (!this.notifier) return;
    for (const token of job.pushTokens || []) {
      try {
        await this.notifier.send(token.deviceToken, {
          title,
          body,
          data: { cardId: job.cardId },
        });
      } catch (error) {
        this.logger.error(error);
      }
    }
  }
}

function makeRun({ response, now, job }) {
  return {
    id: randomUUID(),
    date: swiftReferenceDate(now),
    input: null,
    summary: "云端定时任务已完成",
    result: response.result,
    sources: response.sources || [],
    pendingActions: response.pendingActions || [],
    toolRequests: response.toolRequests || [],
    usedTools: response.usedTools || [],
    totalTokens: response.usage?.totalTokens || null,
    scheduledExecutionID: job.claimKey,
    succeeded: true,
    errorMessage: null,
  };
}

function makeFailureRun({ error, now, job }) {
  return {
    id: randomUUID(),
    date: swiftReferenceDate(now),
    input: null,
    summary: "云端定时任务失败",
    result: null,
    sources: [],
    pendingActions: [],
    toolRequests: [],
    usedTools: [],
    totalTokens: null,
    scheduledExecutionID: job.claimKey,
    succeeded: false,
    errorMessage: error.message || "Unknown error",
  };
}

function swiftReferenceDate(date) {
  return date.getTime() / 1_000 - 978_307_200;
}
