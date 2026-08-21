import { appendFileSync, existsSync, renameSync, statSync, unlinkSync } from "node:fs";
import { dirname } from "node:path";
import { mkdirSync } from "node:fs";

export function createLogger({ fileURL = "", maxBytes = 2 * 1024 * 1024, retainedFiles = 3 } = {}) {
  if (!fileURL) return console;
  mkdirSync(dirname(fileURL), { recursive: true });

  function write(level, values) {
    try {
      rotateIfNeeded(fileURL, maxBytes, retainedFiles);
      const message = values.map(formatValue).join(" ");
      appendFileSync(fileURL, `${new Date().toISOString()} ${level} ${redact(message)}\n`, "utf8");
    } catch {
      console.error("AgentDeck file logging failed");
    }
  }

  return {
    info: (...values) => write("INFO", values),
    warn: (...values) => write("WARN", values),
    error: (...values) => write("ERROR", values),
  };
}

function rotateIfNeeded(fileURL, maxBytes, retainedFiles) {
  if (!existsSync(fileURL) || statSync(fileURL).size < maxBytes) return;
  const oldest = `${fileURL}.${retainedFiles}`;
  if (existsSync(oldest)) unlinkSync(oldest);
  for (let index = retainedFiles - 1; index >= 1; index -= 1) {
    const source = `${fileURL}.${index}`;
    if (existsSync(source)) renameSync(source, `${fileURL}.${index + 1}`);
  }
  renameSync(fileURL, `${fileURL}.1`);
}

function formatValue(value) {
  if (value instanceof Error) return value.stack || value.message;
  if (typeof value === "string") return value;
  try {
    return JSON.stringify(value);
  } catch {
    return String(value);
  }
}

function redact(value) {
  return value
    .replace(/Bearer\s+[A-Za-z0-9._~-]+/gi, "Bearer [REDACTED]")
    .replace(/sk-[A-Za-z0-9._-]{8,}/g, "[REDACTED_API_KEY]")
    .replace(/(api[_-]?key["'=:\s]+)[^\s,}"']+/gi, "$1[REDACTED]");
}
