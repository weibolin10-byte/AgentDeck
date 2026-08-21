import { inspectRuntimeConfiguration } from "./configuration.mjs";

const report = inspectRuntimeConfiguration();
for (const check of report.checks) {
  console.log(`${check.ok ? "✓" : "✗"} ${check.name} — ${check.detail}`);
}

if (!report.ok) {
  console.error("AgentDeck configuration check failed. No secret values were printed.");
  process.exit(1);
}
console.log("AgentDeck configuration check passed. No secret values were printed.");
