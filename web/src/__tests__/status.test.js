import { describe, expect, it } from "vitest";
import {
  describeApiError,
  getStatusTone,
  isActiveStatus,
  isTerminalStatus
} from "../utils/status.js";

describe("status mapping", () => {
  it("maps SUCCESS exclusively to green", () => {
    expect(getStatusTone("SUCCESS")).toBe("green");
  });

  it("maps NEEDS REVIEW, DRY RUN, NO CHANGES NEEDED, and CANCELLED to amber", () => {
    expect(getStatusTone("NEEDS REVIEW")).toBe("amber");
    expect(getStatusTone("DRY RUN")).toBe("amber");
    expect(getStatusTone("NO CHANGES NEEDED")).toBe("amber");
    expect(getStatusTone("CANCELLED")).toBe("amber");
  });

  it("maps FAILED and BASELINE FAILED to red", () => {
    expect(getStatusTone("FAILED")).toBe("red");
    expect(getStatusTone("BASELINE FAILED")).toBe("red");
  });

  it("maps transient states to info and distinguishes active vs terminal", () => {
    expect(getStatusTone("RUNNING")).toBe("info");
    expect(getStatusTone("AWAITING CONFIRMATION")).toBe("info");
    expect(isActiveStatus("RUNNING")).toBe(true);
    expect(isActiveStatus("AWAITING CONFIRMATION")).toBe(true);
    expect(isTerminalStatus("CANCELLED")).toBe(true);
    expect(isTerminalStatus("SUCCESS")).toBe(true);
    expect(isTerminalStatus("RUNNING")).toBe(false);
  });

  it("provides distinct error metadata per API error code", () => {
    const codes = [
      "repo_not_found",
      "not_git",
      "dirty_tree",
      "provider_unreachable",
      "model_not_found",
      "run_in_progress",
      "bad_request",
      "patch_not_available",
      "run_not_found"
    ];
    const titles = codes.map((code) => describeApiError({ code, message: "err" }).title);
    expect(new Set(titles).size).toBe(codes.length);
  });
});
