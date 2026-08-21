export class OpenAIClient {
  constructor({
    apiKey,
    model = "gpt-5.4-mini",
    baseURL = "https://api.openai.com/v1",
    fetchImpl = fetch,
  }) {
    if (!apiKey) {
      throw new Error("Model API key is not configured");
    }
    this.apiKey = apiKey;
    this.model = model;
    this.baseURL = baseURL.replace(/\/$/, "");
    this.fetchImpl = fetchImpl;
  }

  async createResponse(payload) {
    const response = await this.fetchImpl(`${this.baseURL}/responses`, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${this.apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model: this.model,
        store: false,
        ...payload,
      }),
      signal: AbortSignal.timeout(90_000),
    });

    const body = await response.json().catch(() => ({}));
    if (!response.ok) {
      const message = body?.error?.message || `OpenAI request failed (${response.status})`;
      const error = new Error(message);
      error.status = response.status;
      throw error;
    }
    return body;
  }

  async createSearchResponse({ instructions, input, max_output_tokens = 3_000 }) {
    const response = await this.fetchImpl(`${this.baseURL}/chat/completions`, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${this.apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model: this.model,
        messages: [
          { role: "system", content: instructions },
          { role: "user", content: input },
        ],
        max_tokens: max_output_tokens,
        enable_search: true,
        search_options: { search_strategy: "max", enable_source: true },
      }),
      signal: AbortSignal.timeout(90_000),
    });

    const body = await response.json().catch(() => ({}));
    if (!response.ok) {
      const message = body?.error?.message || `Qwen search request failed (${response.status})`;
      const error = new Error(message);
      error.status = response.status;
      throw error;
    }
    const message = body?.choices?.[0]?.message || {};
    const searchResults = message?.search_info?.search_results
      || body?.search_info?.search_results
      || [];
    return {
      id: body.id,
      output_text: typeof message.content === "string" ? message.content : "",
      output: [{
        type: "web_search_call",
        action: {
          sources: searchResults.flatMap((item) => item?.url ? [{
            url: item.url,
            title: item.title || item.url,
          }] : []),
        },
      }],
      usage: body.usage,
    };
  }
}

export function outputText(response) {
  if (typeof response.output_text === "string") {
    return response.output_text;
  }

  return (response.output || [])
    .filter((item) => item.type === "message")
    .flatMap((item) => item.content || [])
    .filter((content) => content.type === "output_text")
    .map((content) => content.text || "")
    .join("\n")
    .trim();
}

export function outputSources(response) {
  const seen = new Set();
  const sources = [];

  for (const item of response.output || []) {
    for (const source of item.action?.sources || []) {
      addSource(source);
    }
    for (const content of item.content || []) {
      for (const annotation of content.annotations || []) {
        const citation = annotation.type === "url_citation" ? annotation : annotation.url_citation;
        addSource(citation);
      }
    }
  }
  return sources;

  function addSource(source) {
    const url = source?.url;
    if (!url || seen.has(url)) return;
    seen.add(url);
    let fallbackTitle = url;
    try {
      fallbackTitle = new URL(url).hostname;
    } catch {}
    sources.push({
      title: source.title || fallbackTitle,
      url,
    });
  }
}
