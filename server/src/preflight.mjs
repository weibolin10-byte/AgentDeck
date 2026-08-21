const modelProvider = process.env.MODEL_PROVIDER
  || (process.env.DASHSCOPE_API_KEY ? "qwen" : "openai");
const modelKeyConfigured = modelProvider === "qwen"
  ? Boolean(process.env.DASHSCOPE_API_KEY)
  : Boolean(process.env.OPENAI_API_KEY);

const checks = [
  ["MODEL_API_KEY", modelKeyConfigured, `${modelProvider} model API key`],
  ["DATABASE_URL", /^postgres(ql)?:\/\//.test(process.env.DATABASE_URL || ""), "PostgreSQL connection URL"],
  ["APPLE_CLIENT_ID", Boolean(process.env.APPLE_CLIENT_ID), "Sign in with Apple client ID"],
  ["APPLE_TEAM_ID", Boolean(process.env.APPLE_TEAM_ID), "Apple developer team ID"],
  ["APNS_KEY_ID", Boolean(process.env.APNS_KEY_ID), "APNs key ID"],
  ["APNS_PRIVATE_KEY", Boolean(process.env.APNS_PRIVATE_KEY || process.env.APNS_KEY_PATH), "APNs .p8 key source"],
  ["APNS_BUNDLE_ID", Boolean(process.env.APNS_BUNDLE_ID), "APNs topic / bundle ID"],
  ["AGENTDECK_DOMAIN", Boolean(process.env.AGENTDECK_DOMAIN), "public HTTPS domain"],
  ["AGENTDECK_SCHEDULER_ENABLED", process.env.AGENTDECK_SCHEDULER_ENABLED === "true", "explicit scheduler opt-in"],
];

let failed = false;
for (const [name, ok, detail] of checks) {
  console.log(`${ok ? "✓" : "✗"} ${name} — ${detail}`);
  failed ||= !ok;
}

if (failed) {
  console.error("Production preflight failed. No secrets were printed.");
  process.exit(1);
}
console.log("Production preflight passed.");
