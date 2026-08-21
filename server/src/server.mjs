import { createServer } from "node:http";
import { AgentHarness, ClientError } from "./agent-harness.mjs";
import { OpenAIClient } from "./openai-client.mjs";
import { DeviceSyncStore } from "./sync-store.mjs";
import { resolveModelConfiguration } from "./configuration.mjs";

const MAX_BODY_BYTES = 128 * 1024;

export function makeServer({
  harness,
  appToken = "",
  logger = console,
  syncStore = new DeviceSyncStore(),
  appleIdentityVerifier = null,
  scheduler = null,
  pushNotifications = false,
  schedulerEnabled = false,
  diagnostics = null,
}) {
  const recentRequests = new Map();

  return createServer(async (request, response) => {
    setCommonHeaders(response);

    if (request.method === "OPTIONS") {
      response.writeHead(204).end();
      return;
    }

    try {
      if (request.method === "GET" && request.url === "/health") {
        sendJSON(response, 200, {
          ok: true,
          service: "agentdeck-server",
          model: harness?.client?.model || null,
          provider: harness?.client?.provider || null,
          cloudSync: true,
          appleSignIn: Boolean(appleIdentityVerifier),
          cloudScheduler: Boolean(scheduler),
          schedulerEnabled,
          pushNotifications,
        });
        return;
      }

      if (request.method === "GET" && request.url === "/diagnostics") {
        const value = typeof diagnostics === "function" ? diagnostics() : diagnostics;
        sendJSON(response, 200, {
          ok: true,
          service: "agentdeck-server",
          uptimeSeconds: Math.floor(process.uptime()),
          ...(value || {}),
        });
        return;
      }

      if (request.method === "POST" && request.url === "/v1/account/device") {
        rateLimit(request, recentRequests);
        const body = await readJSON(request);
        sendJSON(response, 200, await syncStore.registerDevice(body));
        return;
      }

      authorize(request, appToken);
      rateLimit(request, recentRequests);

      if (request.method === "GET" && request.url === "/v1/sync/cards") {
        sendJSON(response, 200, await syncStore.getSnapshot(syncToken(request)));
        return;
      }

      if (request.method === "POST" && request.url === "/v1/account/apple") {
        if (!appleIdentityVerifier) throw new ClientError("Sign in with Apple is not configured", 503);
        const body = await readJSON(request);
        const identity = await appleIdentityVerifier.verify(body.identityToken, body.nonce);
        sendJSON(
          response,
          200,
          await syncStore.linkApple(syncToken(request), identity, body.displayName),
        );
        return;
      }

      if (request.method === "PUT" && request.url === "/v1/account/push-token") {
        const body = await readJSON(request);
        sendJSON(
          response,
          200,
          await syncStore.registerPushToken(syncToken(request), body),
        );
        return;
      }

      if (request.method === "POST" && request.url === "/v1/scheduler/tick") {
        if (!scheduler) throw new ClientError("Cloud scheduler is not configured", 503);
        sendJSON(response, 200, await scheduler.tick());
        return;
      }

      if (request.method === "PUT" && request.url === "/v1/sync/cards") {
        const body = await readJSON(request);
        sendJSON(response, 200, await syncStore.putSnapshot(syncToken(request), body));
        return;
      }

      if (request.method === "POST" && request.url === "/v1/agents/draft") {
        const body = await readJSON(request);
        sendJSON(response, 200, await harness.createDraft(body.request));
        return;
      }

      if (request.method === "POST" && request.url === "/v1/agents/run") {
        const body = await readJSON(request);
        sendJSON(response, 200, await harness.runAgent(body.card, body.input, body.memories));
        return;
      }

      sendJSON(response, 404, { error: { code: "not_found", message: "Route not found" } });
    } catch (error) {
      const status = Number.isInteger(error.status) ? error.status : 500;
      if (status >= 500) logger.error(error);
      sendJSON(response, status, {
        error: {
          code: status >= 500 ? "server_error" : "invalid_request",
          message: status >= 500 ? "Agent service is temporarily unavailable" : error.message,
        },
      });
    }
  });
}

export function createProductionHarness(environment = process.env) {
  const configuration = resolveModelConfiguration(environment);
  const client = new OpenAIClient({
    apiKey: configuration.apiKey,
    model: configuration.model,
    baseURL: configuration.baseURL,
  });
  client.provider = configuration.provider;
  return new AgentHarness({
    client,
    fallbackOnError: environment.AGENTDECK_LOCAL_FALLBACK === "true",
  });
}

function authorize(request, appToken) {
  if (!appToken) return;
  if (request.headers.authorization !== `Bearer ${appToken}`) {
    throw new ClientError("Unauthorized", 401);
  }
}

function syncToken(request) {
  return request.headers["x-agentdeck-sync-token"] || "";
}

function rateLimit(request, buckets) {
  const key = request.socket.remoteAddress || "unknown";
  const now = Date.now();
  const bucket = buckets.get(key) || [];
  const active = bucket.filter((timestamp) => now - timestamp < 60_000);
  if (active.length >= 30) throw new ClientError("Too many requests", 429);
  active.push(now);
  buckets.set(key, active);
}

async function readJSON(request) {
  let bytes = 0;
  const chunks = [];
  for await (const chunk of request) {
    bytes += chunk.length;
    if (bytes > MAX_BODY_BYTES) throw new ClientError("Request body is too large", 413);
    chunks.push(chunk);
  }

  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8") || "{}");
  } catch {
    throw new ClientError("Request body must be valid JSON");
  }
}

function setCommonHeaders(response) {
  response.setHeader("Content-Type", "application/json; charset=utf-8");
  response.setHeader("Access-Control-Allow-Origin", "*");
  response.setHeader(
    "Access-Control-Allow-Headers",
    "Authorization, Content-Type, X-AgentDeck-Sync-Token",
  );
  response.setHeader("Access-Control-Allow-Methods", "GET, POST, PUT, OPTIONS");
  response.setHeader("Cache-Control", "no-store");
}

function sendJSON(response, status, value) {
  response.writeHead(status);
  response.end(JSON.stringify(value));
}
