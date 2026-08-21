import assert from "node:assert/strict";
import test from "node:test";
import { AgentHarness } from "../src/agent-harness.mjs";

test("createDraft returns a normalized structured draft", async () => {
  const client = {
    async createResponse(payload) {
      assert.equal(payload.text.format.type, "json_schema");
      return {
        model: "test-model",
        output: [{
          type: "message",
          content: [{
            type: "output_text",
            text: JSON.stringify({
              name: "AI 产品早报",
              summary: "每天整理产品新闻",
              instructions: "搜索并总结可靠来源。",
              category: "Research",
              theme: "acid",
              tools: ["网页搜索", "内容总结"],
              schedule: null,
              requiresApproval: false,
            }),
          }],
        }],
      };
    },
  };

  const harness = new AgentHarness({ client });
  const draft = await harness.createDraft("每天整理 AI 产品新闻");

  assert.equal(draft.name, "AI 产品早报");
  assert.deepEqual(draft.tools, ["网页搜索", "内容总结"]);
  assert.equal(draft.schedule, "每天 09:00");
  assert.equal(draft.model, "test-model");
});

test("runAgent enables hosted web search only when selected", async () => {
  const client = {
    async createResponse(payload) {
      assert.deepEqual(payload.tools, [{ type: "web_search", search_context_size: "medium" }]);
      return {
        id: "resp_test",
        usage: { input_tokens: 10, output_tokens: 20, total_tokens: 30 },
        output: [
          {
            type: "web_search_call",
            action: {
              sources: [{ title: "测试来源", url: "https://example.com/source" }],
            },
          },
          {
            type: "message",
            content: [{ type: "output_text", text: "这是运行结果。", annotations: [] }],
          },
        ],
      };
    },
  };

  const harness = new AgentHarness({ client });
  const result = await harness.runAgent({
    name: "研究助手",
    summary: "研究主题",
    instructions: "查找资料并总结",
    tools: [{ name: "网页搜索" }, { name: "通知" }],
  });

  assert.equal(result.result, "这是运行结果。");
  assert.deepEqual(result.usedTools, ["网页搜索"]);
  assert.deepEqual(result.sources, [{ title: "测试来源", url: "https://example.com/source" }]);
  assert.deepEqual(result.pendingActions, ["通知"]);
  assert.equal(result.toolRequests.length, 1);
  assert.equal(result.toolRequests[0].toolType, "notification.create");
  assert.equal(result.toolRequests[0].parameters.title, "Agent 已完成");
  assert.equal(result.toolRequests[0].riskLevel, "low");
  assert.match(result.toolRequests[0].idempotencyKey, /^[a-f0-9]{64}$/);
  assert.equal(result.usage.totalTokens, 30);
});

test("Qwen web search uses chat completions search mode", async () => {
  let usedSearchRoute = false;
  const client = {
    provider: "qwen",
    async createResponse() {
      assert.fail("Qwen web search must not use the incompatible Responses tool route");
    },
    async createSearchResponse(payload) {
      usedSearchRoute = true;
      assert.match(payload.input, /微博热点/);
      return { id: "qwen_search", output_text: "实时热点结果", output: [], usage: null };
    },
  };
  const harness = new AgentHarness({ client });
  const result = await harness.runAgent({
    name: "微博热点",
    summary: "生成实时微博热点",
    instructions: "联网搜索并整理",
    tools: [{ name: "网页搜索" }],
  });
  assert.equal(usedSearchRoute, true);
  assert.equal(result.result, "实时热点结果");
});

test("local fallback keeps draft and run flows usable when the model is offline", async () => {
  const client = {
    model: "test-model",
    async createResponse() {
      throw new TypeError("fetch failed");
    },
  };
  const harness = new AgentHarness({ client, fallbackOnError: true });

  const draft = await harness.createDraft("每天整理三条 AI 产品新闻");
  assert.equal(draft.name, "AI 产品早报");
  assert.equal(draft.model, "local-fallback");
  assert.equal(draft.schedule, "每天 09:00");

  const run = await harness.runAgent({
    name: draft.name,
    summary: draft.summary,
    instructions: draft.instructions,
    tools: [{ name: "网页搜索" }, { name: "通知" }],
  });
  assert.match(run.result, /没有访问实时网页/);
  assert.deepEqual(run.sources, []);
  assert.deepEqual(run.pendingActions, ["通知"]);
  assert.equal(run.toolRequests[0].action, "通知");
});

test("runAgent includes only explicitly supplied long-term memories as context", async () => {
  let capturedInstructions = "";
  const client = {
    async createResponse(payload) {
      capturedInstructions = payload.instructions;
      return {
        id: "memory-response",
        output: [{
          type: "message",
          content: [{ type: "output_text", text: "已按偏好回答。", annotations: [] }],
        }],
      };
    },
  };
  const harness = new AgentHarness({ client });
  const card = {
    name: "写作助手",
    summary: "撰写内容",
    instructions: "生成简洁内容",
    tools: [],
  };
  await harness.runAgent(card, "开始", [
    { content: "我偏好简洁的中文回答" },
    { content: "   " },
    { invalid: "不会进入上下文" },
  ]);

  assert.match(capturedInstructions, /User-approved long-term context/);
  assert.match(capturedInstructions, /我偏好简洁的中文回答/);
  assert.doesNotMatch(capturedInstructions, /不会进入上下文/);
});
