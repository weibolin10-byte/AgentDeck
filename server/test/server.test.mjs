import assert from "node:assert/strict";
import test from "node:test";
import { createProductionHarness, makeServer } from "../src/server.mjs";

test("production harness selects Qwen from environment configuration", () => {
  const harness = createProductionHarness({
    MODEL_PROVIDER: "qwen",
    DASHSCOPE_API_KEY: "test-key",
    DASHSCOPE_BASE_URL: "https://dashscope.example/v1",
    DASHSCOPE_MODEL: "qwen-plus",
    AGENTDECK_LOCAL_FALLBACK: "true",
  });

  assert.equal(harness.client.provider, "qwen");
  assert.equal(harness.client.model, "qwen-plus");
  assert.equal(harness.client.baseURL, "https://dashscope.example/v1");
  assert.equal(harness.fallbackOnError, true);
});

test("production harness reports a provider-specific missing key without exposing secrets", () => {
  assert.throws(
    () => createProductionHarness({ MODEL_PROVIDER: "qwen" }),
    /DASHSCOPE_API_KEY is required when MODEL_PROVIDER=qwen/,
  );
  assert.throws(
    () => createProductionHarness({ MODEL_PROVIDER: "unsupported", DASHSCOPE_API_KEY: "hidden" }),
    /MODEL_PROVIDER must be one of: qwen, openai/,
  );
});

test("HTTP server exposes health and draft endpoints", async (context) => {
  const harness = {
    async createDraft(request) {
      return { name: request, tools: [] };
    },
  };
  const server = makeServer({ harness, logger: { error() {} } });
  server.listen(0, "127.0.0.1");
  await new Promise((resolve) => server.once("listening", resolve));
  context.after(() => server.close());

  const address = server.address();
  const baseURL = `http://127.0.0.1:${address.port}`;

  const health = await fetch(`${baseURL}/health`).then((response) => response.json());
  assert.equal(health.ok, true);

  const draftResponse = await fetch(`${baseURL}/v1/agents/draft`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ request: "研究助手" }),
  });
  assert.equal(draftResponse.status, 200);
  assert.deepEqual(await draftResponse.json(), { name: "研究助手", tools: [] });
});

test("diagnostics reports runtime state without secret values", async (context) => {
  const server = makeServer({
    harness: {},
    logger: { error() {} },
    schedulerEnabled: true,
    diagnostics: () => ({
      provider: "qwen",
      model: "qwen-plus",
      appTokenConfigured: true,
      logRotation: "2 MB × 3 files",
    }),
  });
  server.listen(0, "127.0.0.1");
  await new Promise((resolve) => server.once("listening", resolve));
  context.after(() => server.close());

  const address = server.address();
  const response = await fetch(`http://127.0.0.1:${address.port}/diagnostics`);
  const text = await response.text();
  const diagnostics = JSON.parse(text);
  assert.equal(diagnostics.ok, true);
  assert.equal(diagnostics.provider, "qwen");
  assert.equal(diagnostics.appTokenConfigured, true);
  assert.doesNotMatch(text, /api[_-]?key|bearer|sk-/i);
});

test("HTTP server rejects an invalid app token", async (context) => {
  const server = makeServer({
    harness: {},
    appToken: "secret",
    logger: { error() {} },
  });
  server.listen(0, "127.0.0.1");
  await new Promise((resolve) => server.once("listening", resolve));
  context.after(() => server.close());

  const address = server.address();
  const response = await fetch(`http://127.0.0.1:${address.port}/v1/agents/draft`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ request: "test" }),
  });

  assert.equal(response.status, 401);
});

test("device account syncs cards and reports version conflicts", async (context) => {
  const server = makeServer({
    harness: {},
    logger: { error() {} },
    appleIdentityVerifier: {
      async verify() {
        return { subject: "apple-user-1", email: "user@example.com" };
      },
    },
  });
  server.listen(0, "127.0.0.1");
  await new Promise((resolve) => server.once("listening", resolve));
  context.after(() => server.close());

  const address = server.address();
  const baseURL = `http://127.0.0.1:${address.port}`;
  const registration = await fetch(`${baseURL}/v1/account/device`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ deviceId: "device-test", deviceName: "Test iPhone" }),
  }).then((response) => response.json());

  assert.ok(registration.account.id);
  assert.ok(registration.syncToken);

  const firstSync = await fetch(`${baseURL}/v1/sync/cards`, {
    method: "PUT",
    headers: {
      "Content-Type": "application/json",
      "X-AgentDeck-Sync-Token": registration.syncToken,
    },
    body: JSON.stringify({ baseVersion: 0, cards: [{ id: "card-1", name: "早报" }] }),
  }).then((response) => response.json());

  assert.equal(firstSync.conflict, false);
  assert.equal(firstSync.version, 1);

  const conflict = await fetch(`${baseURL}/v1/sync/cards`, {
    method: "PUT",
    headers: {
      "Content-Type": "application/json",
      "X-AgentDeck-Sync-Token": registration.syncToken,
    },
    body: JSON.stringify({ baseVersion: 0, cards: [] }),
  }).then((response) => response.json());

  assert.equal(conflict.conflict, true);
  assert.equal(conflict.cards[0].name, "早报");

  const appleLink = await fetch(`${baseURL}/v1/account/apple`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "X-AgentDeck-Sync-Token": registration.syncToken,
    },
    body: JSON.stringify({ identityToken: "test-token", nonce: "test-nonce" }),
  }).then((response) => response.json());
  assert.equal(appleLink.account.accountKind, "apple");

  const push = await fetch(`${baseURL}/v1/account/push-token`, {
    method: "PUT",
    headers: {
      "Content-Type": "application/json",
      "X-AgentDeck-Sync-Token": registration.syncToken,
    },
    body: JSON.stringify({ deviceToken: "aabbcc", environment: "development" }),
  }).then((response) => response.json());
  assert.equal(push.ok, true);
  assert.equal(push.registeredDevices, 1);
});
