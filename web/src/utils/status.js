export const TERMINAL_STATUSES = [
  "SUCCESS",
  "FAILED",
  "BASELINE FAILED",
  "NEEDS REVIEW",
  "NO CHANGES NEEDED",
  "DRY RUN",
  "CANCELLED"
];

export const ACTIVE_STATUSES = ["RUNNING", "AWAITING CONFIRMATION"];

const STATUS_TONE_MAP = {
  SUCCESS: "green",
  "NEEDS REVIEW": "amber",
  "DRY RUN": "amber",
  "NO CHANGES NEEDED": "amber",
  CANCELLED: "amber",
  FAILED: "red",
  "BASELINE FAILED": "red",
  RUNNING: "info",
  "AWAITING CONFIRMATION": "info"
};

export function getStatusTone(status) {
  return STATUS_TONE_MAP[status] || "amber";
}

export function isActiveStatus(status) {
  return ACTIVE_STATUSES.includes(status);
}

export function isTerminalStatus(status) {
  return TERMINAL_STATUSES.includes(status);
}

export const ERROR_CATALOG = {
  repo_not_found: {
    title: "Repository Not Found",
    hint: "Verify the local directory path exists or that the https:// git URL is reachable."
  },
  not_git: {
    title: "Not a Valid Git Repository Root",
    hint: "Point Rubifix to the root directory of a git repository (not a subdirectory)."
  },
  dirty_tree: {
    title: "Working Tree Has Uncommitted Changes",
    hint: "Commit or stash your changes first, or enable 'Allow dirty working tree'."
  },
  provider_unreachable: {
    title: "LLM Provider Unreachable",
    hint: "Start Ollama (`ollama serve`) or LM Studio's Local Server and verify the base URL."
  },
  model_not_found: {
    title: "Model Not Installed or Loaded",
    hint: "Pull the model in Ollama (`ollama pull <model>`) or load it in LM Studio."
  },
  run_in_progress: {
    title: "Another Run Is Already Active",
    hint: "Wait for the current migration run to finish or cancel it before starting a new one."
  },
  bad_request: {
    title: "Invalid Request",
    hint: "Check all required fields, safety acknowledgement, and rule selections."
  },
  patch_not_available: {
    title: "Patch Not Available",
    hint: "No migration.patch is generated when a run fails, hits baseline failure, or is cancelled."
  },
  run_not_found: {
    title: "Run Not Found",
    hint: "Runs are kept in memory for the current server session only."
  },
  forbidden_host: {
    title: "Host Header Rejected",
    hint: "Access Rubifix only via 127.0.0.1 or localhost on the server port."
  },
  forbidden_origin: {
    title: "Origin Rejected",
    hint: "Cross-origin requests are blocked for security."
  },
  unsupported_media_type: {
    title: "Unsupported Content-Type",
    hint: "API POST requests must send Content-Type: application/json."
  },
  network_error: {
    title: "Server Connection Error",
    hint: "Confirm `bin/rubifix-web` is running on 127.0.0.1."
  }
};

export function describeApiError(error) {
  const code = error?.code || "network_error";
  const meta = ERROR_CATALOG[code] || {
    title: `Error (${code})`,
    hint: "Review the error details below."
  };
  return {
    code,
    title: meta.title,
    hint: meta.hint,
    message: error?.message || "Unexpected error"
  };
}
