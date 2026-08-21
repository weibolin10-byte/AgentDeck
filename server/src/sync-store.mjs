import { randomBytes, randomUUID } from "node:crypto";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { dirname } from "node:path";
import { ClientError } from "./agent-harness.mjs";

export class DeviceSyncStore {
  constructor({ fileURL = null } = {}) {
    this.fileURL = fileURL;
    this.accounts = new Map();
    this.tokens = new Map();
    this.loaded = false;
  }

  async registerDevice({ deviceId, deviceName }) {
    await this.load();
    const normalizedId = clean(deviceId, "deviceId", 120);
    const normalizedName = clean(deviceName || "iPhone", "deviceName", 80);
    let account = [...this.accounts.values()].find((item) => item.deviceId === normalizedId);

    if (!account) {
      account = {
        id: randomUUID(),
        deviceId: normalizedId,
        displayName: normalizedName,
        token: randomBytes(24).toString("base64url"),
        cards: [],
        version: 0,
        updatedAt: new Date(0).toISOString(),
        accountKind: "device",
        pushTokens: [],
        scheduledClaims: [],
      };
      this.accounts.set(account.id, account);
      this.tokens.set(account.token, account.id);
      await this.persist();
    }

    return {
      account: publicAccount(account),
      syncToken: account.token,
    };
  }

  async getSnapshot(token) {
    const account = await this.authorize(token);
    return snapshot(account);
  }

  async linkApple(token, identity, displayName) {
    const account = await this.authorize(token);
    const existing = [...this.accounts.values()].find(
      (item) => item.appleSubject === identity.subject && item.id !== account.id,
    );
    if (existing) throw new ClientError("This Apple ID is already linked", 409);

    account.appleSubject = identity.subject;
    account.email = identity.email;
    account.accountKind = "apple";
    if (typeof displayName === "string" && displayName.trim()) {
      account.displayName = displayName.trim().slice(0, 80);
    } else if (identity.email) {
      account.displayName = identity.email.split("@")[0];
    }
    await this.persist();
    return { account: publicAccount(account) };
  }

  async registerPushToken(token, { deviceToken, environment = "development" }) {
    const account = await this.authorize(token);
    const normalized = clean(deviceToken, "deviceToken", 256).toLowerCase();
    account.pushTokens ||= [];
    account.pushTokens = account.pushTokens.filter((item) => item.deviceToken !== normalized);
    account.pushTokens.push({ deviceToken: normalized, environment, updatedAt: new Date().toISOString() });
    await this.persist();
    return { ok: true, registeredDevices: account.pushTokens.length };
  }

  async claimDueRuns(now, timeZone) {
    await this.load();
    const jobs = [];
    for (const account of this.accounts.values()) {
      account.scheduledClaims ||= [];
      for (const card of account.cards || []) {
        const occurrence = scheduledOccurrence(card, now, timeZone);
        if (!card.isEnabled || card.requiresApproval || !occurrence) continue;
        const claimKey = `${card.id}:${occurrence.key}`;
        if (account.scheduledClaims.includes(claimKey)) continue;
        account.scheduledClaims.push(claimKey);
        account.scheduledClaims = account.scheduledClaims.slice(-500);
        jobs.push({
          accountId: account.id,
          cardId: card.id,
          claimKey,
          card: structuredClone(card),
          pushTokens: structuredClone(account.pushTokens || []),
          once: occurrence.once,
        });
      }
    }
    if (jobs.length) await this.persist();
    return jobs;
  }

  async completeScheduledRun(job, run) {
    await this.load();
    const account = this.accounts.get(job.accountId);
    const card = account?.cards?.find((item) => item.id === job.cardId);
    if (!account || !card) return;
    card.runs ||= [];
    card.runs.unshift(run);
    card.runs = card.runs.slice(0, 50);
    if (job.once) {
      card.schedule = null;
      card.scheduleRule = null;
    }
    account.version += 1;
    account.updatedAt = new Date().toISOString();
    await this.persist();
  }

  async putSnapshot(token, { cards, baseVersion }) {
    const account = await this.authorize(token);
    if (!Array.isArray(cards)) throw new ClientError("cards must be an array");
    if (cards.length > 250) throw new ClientError("A maximum of 250 cards can be synced", 413);

    const expectedVersion = Number.isInteger(baseVersion) ? baseVersion : 0;
    if (expectedVersion !== account.version) {
      return { conflict: true, ...snapshot(account) };
    }

    account.cards = structuredClone(cards);
    account.version += 1;
    account.updatedAt = new Date().toISOString();
    await this.persist();
    return { conflict: false, ...snapshot(account) };
  }

  async authorize(token) {
    await this.load();
    const accountId = this.tokens.get(token || "");
    const account = accountId ? this.accounts.get(accountId) : null;
    if (!account) throw new ClientError("Invalid sync token", 401);
    return account;
  }

  async load() {
    if (this.loaded) return;
    this.loaded = true;
    if (!this.fileURL) return;

    try {
      const values = JSON.parse(await readFile(this.fileURL, "utf8"));
      for (const account of values.accounts || []) {
        this.accounts.set(account.id, account);
        this.tokens.set(account.token, account.id);
      }
    } catch (error) {
      if (error.code !== "ENOENT") throw error;
    }
  }

  async persist() {
    if (!this.fileURL) return;
    await mkdir(dirname(this.fileURL), { recursive: true });
    await writeFile(
      this.fileURL,
      JSON.stringify({ accounts: [...this.accounts.values()] }, null, 2),
      "utf8",
    );
  }
}

function publicAccount(account) {
  return {
    id: account.id,
    displayName: account.displayName,
    createdForDevice: true,
    accountKind: account.accountKind || (account.appleSubject ? "apple" : "device"),
  };
}

function parseDailySchedule(schedule) {
  if (typeof schedule !== "string") return null;
  const match = schedule.match(/(\d{2}):(\d{2})/);
  if (!match) return null;
  const hour = Number(match[1]);
  const minute = Number(match[2]);
  return hour < 24 && minute < 60 ? { hour, minute } : null;
}

function scheduledOccurrence(card, now, timeZone) {
  const rule = normalizeScheduleRule(card);
  if (!rule) return null;

  if (rule.kind === "once") {
    const onceDate = swiftDate(rule.onceDate);
    if (!onceDate || onceDate > now) return null;
    return { key: `once:${Math.floor(onceDate.getTime() / 1_000)}`, once: true };
  }

  const current = zonedClock(now, timeZone);
  const catchUp = rule.missedRunPolicy !== "skip";
  for (let offset = 0; offset <= (catchUp ? 8 : 0); offset += 1) {
    const candidateDate = new Date(now.getTime() - offset * 86_400_000);
    const clock = zonedClock(candidateDate, timeZone);
    if (!runsOnWeekday(rule, clock.weekday)) continue;

    if (offset === 0) {
      const nowMinutes = current.hour * 60 + current.minute;
      const scheduledMinutes = rule.hour * 60 + rule.minute;
      if (nowMinutes < scheduledMinutes) continue;
      if (!catchUp && nowMinutes - scheduledMinutes > 15) continue;
    }
    return {
      key: `${clock.date}:${rule.hour}:${rule.minute}`,
      once: false,
    };
  }
  return null;
}

function normalizeScheduleRule(card) {
  const rule = card.scheduleRule;
  if (rule && ["daily", "weekdays", "weekly", "once"].includes(rule.kind)) {
    const hour = Number(rule.hour);
    const minute = Number(rule.minute);
    if (hour >= 0 && hour < 24 && minute >= 0 && minute < 60) {
      return {
        kind: rule.kind,
        hour,
        minute,
        weekdays: Array.isArray(rule.weekdays) ? rule.weekdays.map(Number) : [2],
        onceDate: rule.onceDate,
        missedRunPolicy: rule.missedRunPolicy || "runWhenAvailable",
      };
    }
  }

  const legacy = parseDailySchedule(card.schedule);
  return legacy
    ? { kind: "daily", ...legacy, weekdays: [], missedRunPolicy: "runWhenAvailable" }
    : null;
}

function runsOnWeekday(rule, weekday) {
  if (rule.kind === "daily") return true;
  if (rule.kind === "weekdays") return weekday >= 2 && weekday <= 6;
  if (rule.kind === "weekly") return rule.weekdays.includes(weekday);
  return false;
}

function swiftDate(value) {
  if (typeof value === "number" && Number.isFinite(value)) {
    return new Date((value + 978_307_200) * 1_000);
  }
  if (typeof value === "string") {
    const date = new Date(value);
    return Number.isNaN(date.getTime()) ? null : date;
  }
  return null;
}

function zonedClock(date, timeZone) {
  const values = Object.fromEntries(
    new Intl.DateTimeFormat("en-CA", {
      timeZone,
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
      hour: "2-digit",
      minute: "2-digit",
      hourCycle: "h23",
    }).formatToParts(date).map((item) => [item.type, item.value]),
  );
  return {
    date: `${values.year}-${values.month}-${values.day}`,
    hour: Number(values.hour),
    minute: Number(values.minute),
    weekday: weekdayNumber(date, timeZone),
  };
}

function weekdayNumber(date, timeZone) {
  const name = new Intl.DateTimeFormat("en-US", { timeZone, weekday: "short" }).format(date);
  return { Sun: 1, Mon: 2, Tue: 3, Wed: 4, Thu: 5, Fri: 6, Sat: 7 }[name];
}

function snapshot(account) {
  return {
    account: publicAccount(account),
    cards: structuredClone(account.cards),
    version: account.version,
    updatedAt: account.updatedAt,
  };
}

function clean(value, field, maxLength) {
  if (typeof value !== "string" || !value.trim()) {
    throw new ClientError(`${field} is required`);
  }
  return value.trim().slice(0, maxLength);
}
