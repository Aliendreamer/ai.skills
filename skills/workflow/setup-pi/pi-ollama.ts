// Offers Pi the models in Ollama that have a context large enough for an agent (see ollama-64k.sh).
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const url = process.env.OLLAMA_URL || "http://127.0.0.1:11434";

async function ollama(path: string, body?: object) {
  const response = await fetch(url + path, {
    signal: AbortSignal.timeout(3000),
    ...(body && { method: "POST", body: JSON.stringify(body) }),
  });
  if (!response.ok) throw new Error(`Ollama ${path}: ${response.status}`);
  return response.json();
}

export default async function (pi: ExtensionAPI) {
  let names: string[];
  try {
    names = (await ollama("/api/tags")).models.map((m: { name: string }) => m.name);
  } catch {
    return; // Ollama is off: Pi still starts with its other models.
  }
  const infos = await Promise.all(names.map((id) => ollama("/api/show", { model: id }).catch(() => undefined)));
  const models = [];
  for (const [i, id] of names.entries()) {
    const info = infos[i];
    const contextWindow = Number(/^num_ctx\s+(\d+)/m.exec(info?.parameters ?? "")?.[1] ?? 0);
    if (contextWindow < 32768 || !info.capabilities?.includes("tools")) continue;
    models.push({
      id,
      name: id,
      reasoning: info.capabilities.includes("thinking"),
      input: (info.capabilities.includes("vision") ? ["text", "image"] : ["text"]) as ("text" | "image")[],
      cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
      contextWindow,
      maxTokens: 8192,
    });
  }
  if (models.length) {
    pi.registerProvider("ollama", { baseUrl: `${url}/v1`, apiKey: "ollama", api: "openai-completions", models });
  }
}
