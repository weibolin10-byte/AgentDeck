import { createHash, randomUUID } from "node:crypto";

export const toolDefinitions = [
  {
    type: "web_search",
    name: "网页搜索",
    icon: "globe",
    permission: "network",
    riskLevel: "low",
    requiresConfirmation: false,
    executor: "model",
    parameters: [{ key: "query", title: "搜索内容", required: true, editable: true }],
  },
  {
    type: "summarize",
    name: "内容总结",
    icon: "text.alignleft",
    permission: "none",
    riskLevel: "low",
    requiresConfirmation: false,
    executor: "model",
    parameters: [{ key: "content", title: "待总结内容", required: true, editable: false }],
  },
  {
    type: "notification.create",
    name: "通知",
    icon: "bell.badge",
    permission: "notifications",
    riskLevel: "low",
    requiresConfirmation: false,
    executor: "ios",
    parameters: [
      { key: "title", title: "标题", required: true, editable: true, maxLength: 120 },
      { key: "body", title: "内容", required: true, editable: true, maxLength: 500 },
    ],
  },
  {
    type: "file.create",
    name: "文件",
    icon: "doc.text",
    permission: "app_storage",
    riskLevel: "low",
    requiresConfirmation: false,
    executor: "ios",
    parameters: [
      { key: "fileName", title: "文件名", required: true, editable: true, maxLength: 120 },
      { key: "content", title: "写入内容", required: true, editable: false },
      { key: "target", title: "保存位置", required: true, editable: false },
    ],
  },
  {
    type: "calendar.create_event",
    name: "日历",
    icon: "calendar.badge.plus",
    permission: "calendar.write",
    riskLevel: "medium",
    requiresConfirmation: true,
    executor: "ios",
    parameters: [
      { key: "title", title: "标题", required: true, editable: true, maxLength: 120 },
      { key: "startDate", title: "开始时间", required: true, editable: true },
      { key: "durationMinutes", title: "时长（分钟）", required: true, editable: true },
      { key: "notes", title: "备注", required: false, editable: true, maxLength: 2000 },
      { key: "target", title: "目标日历", required: true, editable: false },
    ],
  },
  {
    type: "reminder.create",
    name: "提醒事项",
    icon: "checklist",
    permission: "reminders.write",
    riskLevel: "medium",
    requiresConfirmation: true,
    executor: "ios",
    parameters: [
      { key: "title", title: "标题", required: true, editable: true, maxLength: 120 },
      { key: "dueDate", title: "提醒时间", required: true, editable: true },
      { key: "notes", title: "备注", required: false, editable: true, maxLength: 2000 },
      { key: "target", title: "目标列表", required: true, editable: false },
    ],
  },
  {
    type: "shortcut.run",
    name: "快捷指令",
    icon: "square.stack.3d.up.fill",
    permission: "shortcuts",
    riskLevel: "medium",
    requiresConfirmation: true,
    executor: "ios",
    parameters: [
      { key: "shortcutName", title: "快捷指令名称", required: true, editable: true, maxLength: 120 },
      { key: "input", title: "传入内容", required: true, editable: false },
    ],
  },
];

const definitionsByName = new Map(toolDefinitions.map((definition) => [definition.name, definition]));

export const toolNames = toolDefinitions.map((definition) => definition.name);

export function buildToolRequests({ card, input, result, responseId = null, now = new Date() }) {
  const runNonce = responseId || randomUUID();
  return (card.tools || [])
    .map((tool) => definitionsByName.get(tool.name))
    .filter((definition) => definition?.executor === "ios")
    .map((definition) => makeRequest({ definition, card, input, result, runNonce, now }));
}

function makeRequest({ definition, card, input, result, runNonce, now }) {
  const parameters = parametersFor(definition.type, card, input, result, now);
  const idempotencyKey = createHash("sha256")
    .update(`${runNonce}:${definition.type}:${JSON.stringify(parameters)}`)
    .digest("hex");
  return {
    id: randomUUID(),
    toolType: definition.type,
    action: definition.name,
    parameters,
    riskLevel: definition.riskLevel,
    previewText: previewFor(definition.type, parameters),
    idempotencyKey,
    createdAt: now.getTime() / 1_000 - 978_307_200,
    editableParameters: definition.parameters
      .filter((parameter) => parameter.editable)
      .map((parameter) => parameter.key),
  };
}

function parametersFor(type, card, input, result, now) {
  const suggestedDate = new Date(now.getTime() + 60 * 60 * 1_000).toISOString();
  switch (type) {
    case "notification.create":
      return { title: "Agent 已完成", body: `“${card.name}”的结果已经准备好。` };
    case "file.create":
      return {
        fileName: `${safeFileName(card.name)}.md`,
        content: result,
        target: "AgentDeck Exports",
      };
    case "calendar.create_event":
      return {
        title: card.name,
        startDate: suggestedDate,
        durationMinutes: "60",
        notes: result.slice(0, 2_000),
        target: "系统默认日历",
      };
    case "reminder.create":
      return {
        title: (input || card.name).slice(0, 120),
        dueDate: suggestedDate,
        notes: result.slice(0, 2_000),
        target: "系统默认提醒列表",
      };
    case "shortcut.run":
      return { shortcutName: "AgentDeck 接收结果", input: result };
    default:
      return {};
  }
}

function previewFor(type, parameters) {
  switch (type) {
    case "notification.create": return `发送通知：${parameters.title}`;
    case "file.create": return `在 ${parameters.target} 创建 ${parameters.fileName}`;
    case "calendar.create_event": return `在 ${parameters.target} 创建“${parameters.title}”`;
    case "reminder.create": return `在 ${parameters.target} 创建“${parameters.title}”`;
    case "shortcut.run": return `运行快捷指令“${parameters.shortcutName}”`;
    default: return "执行设备工具";
  }
}

function safeFileName(value) {
  return String(value || "Agent")
    .replace(/[^\p{L}\p{N}_-]+/gu, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 80) || "Agent";
}
