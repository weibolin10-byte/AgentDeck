import { createProductionHarness, makeServer } from "./server.mjs";
import { DeviceSyncStore } from "./sync-store.mjs";
import { AppleIdentityVerifier } from "./apple-identity.mjs";
import { CloudJobScheduler } from "./job-scheduler.mjs";
import { PostgresSyncStore } from "./postgres-sync-store.mjs";
import { APNsClient } from "./apns-client.mjs";
import { networkInterfaces } from "node:os";
import { createLogger } from "./logger.mjs";
import { inspectRuntimeConfiguration } from "./configuration.mjs";

const port = Number.parseInt(process.env.PORT || "8787", 10);
const startedAt = new Date();
const logger = createLogger({ fileURL: process.env.AGENTDECK_LOG_FILE || "" });

let harness;
try {
  harness = createProductionHarness();
} catch (error) {
  logger.error(`Configuration error: ${error.message}`);
  logger.error("Copy .env.example to .env, configure the selected provider, then run npm run doctor.");
  process.exit(1);
}

const syncStore = process.env.DATABASE_URL
  ? new PostgresSyncStore({ databaseURL: process.env.DATABASE_URL })
  : new DeviceSyncStore({
      fileURL: process.env.AGENTDECK_DATA_FILE || "./data/agentdeck-sync.json",
    });
const appleIdentityVerifier = new AppleIdentityVerifier({
  clientId: process.env.APPLE_CLIENT_ID || "com.agentdeck.app",
});
const apnsClient = await APNsClient.fromEnvironment();
const scheduler = new CloudJobScheduler({
  harness,
  syncStore,
  notifier: apnsClient,
  timeZone: process.env.AGENTDECK_TIME_ZONE || "Asia/Shanghai",
  logger,
});
const schedulerEnabled = process.env.AGENTDECK_SCHEDULER_ENABLED === "true";

const server = makeServer({
  harness,
  appToken: process.env.AGENTDECK_APP_TOKEN || "",
  syncStore,
  appleIdentityVerifier,
  scheduler,
  pushNotifications: Boolean(apnsClient),
  schedulerEnabled,
  diagnostics: () => ({
    startedAt: startedAt.toISOString(),
    provider: harness.client.provider,
    model: harness.client.model,
    schedulerEnabled,
    timeZone: process.env.AGENTDECK_TIME_ZONE || "Asia/Shanghai",
    localFallback: process.env.AGENTDECK_LOCAL_FALLBACK === "true",
    appTokenConfigured: Boolean(process.env.AGENTDECK_APP_TOKEN),
    storage: process.env.DATABASE_URL ? "postgresql" : "local-json",
    logRotation: process.env.AGENTDECK_LOG_FILE ? "2 MB × 3 files" : "console",
    configurationOK: inspectRuntimeConfiguration().ok,
  }),
});

server.listen(port, "0.0.0.0", () => {
  logger.info(`AgentDeck server listening on http://0.0.0.0:${port}`);
  for (const address of localIPv4Addresses()) {
    logger.info(`iPhone local URL: http://${address}:${port}`);
  }
  if (schedulerEnabled) {
    scheduler.start();
    logger.info("Scheduler enabled");
  } else {
    logger.info("Scheduler ready but disabled");
  }
});

for (const signal of ["SIGINT", "SIGTERM"]) {
  process.on(signal, () => {
    server.close(() => process.exit(0));
    scheduler.stop();
    void syncStore.close?.();
  });
}

function localIPv4Addresses() {
  return Object.values(networkInterfaces())
    .flatMap((entries) => entries || [])
    .filter(
      (entry) => entry.family === "IPv4"
        && !entry.internal
        && !entry.address.startsWith("169.254."),
    )
    .map((entry) => entry.address);
}
