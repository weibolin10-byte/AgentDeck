const providers = new Set(["qwen", "openai"]);

export class ModelConfigurationError extends Error {
  constructor(message) {
    super(message);
    this.name = "ModelConfigurationError";
  }
}

export function resolveModelConfiguration(environment = process.env) {
  const provider = environment.MODEL_PROVIDER
    || (environment.DASHSCOPE_API_KEY ? "qwen" : "openai");
  if (!providers.has(provider)) {
    throw new ModelConfigurationError(
      `MODEL_PROVIDER must be one of: ${[...providers].join(", ")}`,
    );
  }

  const isQwen = provider === "qwen";
  const keyName = isQwen ? "DASHSCOPE_API_KEY" : "OPENAI_API_KEY";
  const apiKey = environment[keyName]?.trim();
  if (!apiKey) {
    throw new ModelConfigurationError(
      `${keyName} is required when MODEL_PROVIDER=${provider}`,
    );
  }

  const model = isQwen
    ? environment.DASHSCOPE_MODEL || "qwen-turbo"
    : environment.OPENAI_MODEL || "gpt-5.4-mini";
  const baseURL = isQwen
    ? environment.DASHSCOPE_BASE_URL || "https://dashscope.aliyuncs.com/compatible-mode/v1"
    : environment.OPENAI_BASE_URL || "https://api.openai.com/v1";

  let parsedURL;
  try {
    parsedURL = new URL(baseURL);
  } catch {
    throw new ModelConfigurationError(`${isQwen ? "DASHSCOPE" : "OPENAI"}_BASE_URL is invalid`);
  }
  if (!new Set(["http:", "https:"]).has(parsedURL.protocol)) {
    throw new ModelConfigurationError("Model base URL must use http or https");
  }

  return {
    provider,
    apiKey,
    keyName,
    model,
    baseURL: baseURL.replace(/\/$/, ""),
  };
}

export function inspectRuntimeConfiguration(environment = process.env) {
  const checks = [];
  let model = null;
  try {
    const configuration = resolveModelConfiguration(environment);
    model = {
      provider: configuration.provider,
      model: configuration.model,
      baseURL: configuration.baseURL,
    };
    checks.push({ name: "模型配置", ok: true, detail: `${configuration.provider} / ${configuration.model}` });
  } catch (error) {
    checks.push({ name: "模型配置", ok: false, detail: error.message });
  }

  checks.push({
    name: "本地降级",
    ok: true,
    detail: environment.AGENTDECK_LOCAL_FALLBACK === "true" ? "已启用" : "未启用",
  });
  checks.push({
    name: "定时调度",
    ok: true,
    detail: environment.AGENTDECK_SCHEDULER_ENABLED === "true" ? "已启用" : "安全关闭",
  });
  checks.push({
    name: "App 访问令牌",
    ok: true,
    detail: environment.AGENTDECK_APP_TOKEN ? "已配置" : "未配置，仅适合受信任的本地网络",
  });

  return {
    ok: checks.every((check) => check.ok),
    model,
    checks,
  };
}
