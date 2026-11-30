export class ApiClientError extends Error {
  constructor(code, message, status = 0) {
    super(message);
    this.name = "ApiClientError";
    this.code = code;
    this.status = status;
  }
}

async function requestJson(url, options = {}) {
  let response;
  try {
    response = await fetch(url, options);
  } catch (err) {
    throw new ApiClientError("network_error", err?.message || "Network request failed", 0);
  }

  let data = null;
  const contentType = response.headers.get("content-type") || "";
  if (contentType.includes("application/json")) {
    try {
      data = await response.json();
    } catch {
      data = null;
    }
  } else {
    const text = await response.text();
    data = text ? { message: text } : null;
  }

  if (!response.ok) {
    const code = data?.error || (response.status >= 500 ? "internal_error" : "bad_request");
    const message = data?.message || `Request failed with HTTP ${response.status}`;
    throw new ApiClientError(code, message, response.status);
  }

  return data;
}

export function getHealth({ provider = "ollama", model = "qwen2.5-coder:7b", baseUrl = "" } = {}) {
  const params = new URLSearchParams({ provider, model });
  if (baseUrl && baseUrl.trim()) {
    params.set("base_url", baseUrl.trim());
  }
  return requestJson(`/api/health?${params.toString()}`);
}

export function startRun(payload) {
  return requestJson("/api/runs", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(payload)
  });
}

export function listRuns() {
  return requestJson("/api/runs");
}

export function getRun(runId) {
  return requestJson(`/api/runs/${encodeURIComponent(runId)}`);
}

export function confirmRules(runId, approvedRuleIds) {
  return requestJson(`/api/runs/${encodeURIComponent(runId)}/confirm-rules`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ approved_rule_ids: approvedRuleIds })
  });
}

export function cancelRun(runId) {
  return requestJson(`/api/runs/${encodeURIComponent(runId)}/cancel`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: "{}"
  });
}

export async function getReportText(runId) {
  let response;
  try {
    response = await fetch(`/api/runs/${encodeURIComponent(runId)}/report`);
  } catch (err) {
    throw new ApiClientError("network_error", err?.message || "Failed to fetch report", 0);
  }

  if (!response.ok) {
    let data = null;
    try {
      data = await response.json();
    } catch {
      data = null;
    }
    throw new ApiClientError(
      data?.error || "bad_request",
      data?.message || `Failed to load report (${response.status})`,
      response.status
    );
  }

  return response.text();
}

export function reportDownloadUrl(runId) {
  return `/api/runs/${encodeURIComponent(runId)}/report`;
}

export function patchDownloadUrl(runId) {
  return `/api/runs/${encodeURIComponent(runId)}/patch`;
}

export const SSE_EVENT_NAMES = [
  "changelog_started",
  "changelog_parsed",
  "confirmation_required",
  "rules_confirmed",
  "warning",
  "scan_started",
  "scan_finished",
  "baseline_started",
  "baseline_finished",
  "revision_requested",
  "attempt_started",
  "patch_applied",
  "tests_started",
  "tests_finished",
  "attempt_finished",
  "report_written",
  "run_finished",
  "run_failed"
];

export function subscribeRunEvents(runId, { onEvent, onTerminal, onError }) {
  const source = new EventSource(`/api/runs/${encodeURIComponent(runId)}/events`);
  let closed = false;

  SSE_EVENT_NAMES.forEach((eventName) => {
    source.addEventListener(eventName, (rawEvent) => {
      try {
        const parsed = JSON.parse(rawEvent.data);
        onEvent?.(parsed);
        if (eventName === "run_finished" || eventName === "run_failed") {
          closed = true;
          source.close();
          onTerminal?.(parsed);
        }
      } catch {
        // Ignore malformed frame
      }
    });
  });

  source.onerror = () => {
    if (!closed) {
      onError?.();
    }
  };

  return () => {
    closed = true;
    source.close();
  };
}
