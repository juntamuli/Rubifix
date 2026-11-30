import { afterEach, describe, expect, it, vi } from "vitest";
import {
  ApiClientError,
  cancelRun,
  confirmRules,
  getHealth,
  getRun,
  listRuns,
  startRun
} from "../api/client.js";

function mockFetchResponse(status, jsonBody) {
  return {
    ok: status >= 200 && status < 300,
    status,
    headers: {
      get: (name) => (name.toLowerCase() === "content-type" ? "application/json" : null)
    },
    json: async () => jsonBody,
    text: async () => JSON.stringify(jsonBody)
  };
}

describe("API client", () => {
  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("calls GET /api/health with provider and model query params", async () => {
    const fetchSpy = vi
      .spyOn(globalThis, "fetch")
      .mockResolvedValue(mockFetchResponse(200, { server: "ok", provider_reachable: true }));

    const result = await getHealth({ provider: "ollama", model: "qwen2.5-coder:7b" });
    expect(result.server).toBe("ok");
    expect(fetchSpy).toHaveBeenCalledWith(
      "/api/health?provider=ollama&model=qwen2.5-coder%3A7b",
      {}
    );
  });

  it("posts JSON to /api/runs, /confirm-rules, and /cancel", async () => {
    const fetchSpy = vi
      .spyOn(globalThis, "fetch")
      .mockResolvedValueOnce(mockFetchResponse(201, { id: "run123" }))
      .mockResolvedValueOnce(mockFetchResponse(200, { id: "run123", status: "RUNNING" }))
      .mockResolvedValueOnce(mockFetchResponse(200, { id: "run123", status: "CANCELLED" }));

    const created = await startRun({ repo: "/tmp/repo", changelog_text: "x", trust_repo_code: true });
    expect(created.id).toBe("run123");
    expect(fetchSpy.mock.calls[0][1].headers["Content-Type"]).toBe("application/json");

    const confirmed = await confirmRules("run123", ["rule-0"]);
    expect(confirmed.status).toBe("RUNNING");
    expect(fetchSpy.mock.calls[1][0]).toBe("/api/runs/run123/confirm-rules");

    const cancelled = await cancelRun("run123");
    expect(cancelled.status).toBe("CANCELLED");
    expect(fetchSpy.mock.calls[2][0]).toBe("/api/runs/run123/cancel");
  });

  it("fetches run list and run detail", async () => {
    vi.spyOn(globalThis, "fetch")
      .mockResolvedValueOnce(mockFetchResponse(200, { runs: [{ id: "r1" }] }))
      .mockResolvedValueOnce(mockFetchResponse(200, { id: "r1", status: "SUCCESS" }));

    const runsRes = await listRuns();
    expect(runsRes.runs).toHaveLength(1);
    const runRes = await getRun("r1");
    expect(runRes.status).toBe("SUCCESS");
  });

  it("throws ApiClientError with server error code on non-2xx responses", async () => {
    vi.spyOn(globalThis, "fetch").mockResolvedValue(
      mockFetchResponse(409, { error: "run_in_progress", message: "Busy" })
    );

    await expect(startRun({ repo: "/tmp/repo" })).rejects.toMatchObject({
      name: "ApiClientError",
      code: "run_in_progress",
      message: "Busy",
      status: 409
    });
  });
});
