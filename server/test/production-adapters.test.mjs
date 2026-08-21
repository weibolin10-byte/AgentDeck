import assert from "node:assert/strict";
import { generateKeyPairSync } from "node:crypto";
import test from "node:test";
import { APNsClient } from "../src/apns-client.mjs";
import { PostgresSyncStore } from "../src/postgres-sync-store.mjs";

test("APNs client creates a cached ES256 provider token", () => {
  const { privateKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  const client = new APNsClient({
    keyId: "KEY1234567",
    teamId: "TEAM123456",
    bundleId: "com.agentdeck.app",
    privateKey: privateKey.export({ type: "pkcs8", format: "pem" }),
    now: () => 1_800_000_000_000,
  });

  const first = client.providerToken();
  const second = client.providerToken();
  const [header, claims, signature] = first.split(".");

  assert.equal(first, second);
  assert.deepEqual(JSON.parse(Buffer.from(header, "base64url")), {
    alg: "ES256",
    kid: "KEY1234567",
  });
  assert.equal(JSON.parse(Buffer.from(claims, "base64url")).iss, "TEAM123456");
  assert.equal(Buffer.from(signature, "base64url").length, 64);
});

test("PostgreSQL store loads and persists account snapshots", async () => {
  const statements = [];
  const query = async (sql, values = []) => {
    statements.push({ sql, values });
    if (sql.includes("SELECT account")) return { rows: [] };
    return { rows: [] };
  };
  const store = new PostgresSyncStore({
    poolFactory: async () => ({
      query,
      async connect() {
        return { query, release() {} };
      },
    }),
  });

  const registration = await store.registerDevice({
    deviceId: "postgres-device",
    deviceName: "Database iPhone",
  });

  assert.ok(registration.syncToken);
  assert.ok(statements.some((item) => item.sql.includes("CREATE TABLE")));
  assert.ok(statements.some((item) => item.sql.includes("INSERT INTO agentdeck_accounts")));
  assert.ok(statements.some((item) => item.sql === "COMMIT"));
});
