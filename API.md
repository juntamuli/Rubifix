# Rubifix Local Web API Contract

Base URL: `http://127.0.0.1:4567` (configurable via `--port`; bound strictly to `127.0.0.1`).

## Transport & Security Rules

- **Host header**: Every request must send `Host: 127.0.0.1:<port>` or `Host: localhost:<port>` (case-insensitive) and no `X-Forwarded-Host`. Otherwise the server responds `403 Forbidden` with `{"error":"forbidden_host","message":...}`.
- **Origin header (CSRF protection)**: If `Origin` is present and non-empty, it must equal `http://127.0.0.1:<port>` or `http://localhost:<port>`. Otherwise `403 Forbidden` with `{"error":"forbidden_origin","message":...}`. Requests without an `Origin` header (such as `curl`) are allowed.
- **Content-Type on POST**: Every `POST` request must send `Content-Type: application/json` (media type `application/json`). Otherwise `415 Unsupported Media Type` with `{"error":"unsupported_media_type","message":...}`.
- **CORS**: No `Access-Control-Allow-*` CORS headers are emitted.
- **Single-run lock**: Only one run may be active (`RUNNING` or `AWAITING CONFIRMATION`) at a time. A concurrent `POST /api/runs` returns `409 Conflict` with `{"error":"run_in_progress","message":...}`.
- **Confirmation timeout**: A run waiting at `AWAITING CONFIRMATION` auto-cancels to `CANCELLED` after `RunManager::CONFIRMATION_TIMEOUT_SECONDS` (`600` seconds).

---

## Status Values

### Transient Statuses
- `RUNNING`
- `AWAITING CONFIRMATION`

### Terminal Statuses
- `SUCCESS`
- `FAILED`
- `BASELINE FAILED`
- `NEEDS REVIEW`
- `NO CHANGES NEEDED`
- `DRY RUN`
- `CANCELLED`

### Phases (`phase` field)
`starting`, `parse`, `confirm_rules`, `scan`, `baseline`, `apply`, `test`, `report`, `done`, `error`.

---

## Error Codes

All JSON error responses have the shape:

```json
{
  "error": "<code_string>",
  "message": "<human-readable detail>"
}
```

| Code | HTTP Status | Meaning |
| :--- | :--- | :--- |
| `repo_not_found` | `404` | Local repository path does not exist or `https://` git clone failed |
| `not_git` | `422` | Path is not a git repository root (or is a subdirectory) |
| `dirty_tree` | `422` | Repository has uncommitted changes and `allow_dirty` is `false` |
| `provider_unreachable` | `503` | Ollama or LM Studio endpoint could not be reached |
| `model_not_found` | `422` | Configured model is not installed/loaded on the provider |
| `run_in_progress` | `409` | Another migration run is currently `RUNNING` or `AWAITING CONFIRMATION` |
| `bad_request` | `400` / `409` | Invalid JSON/fields, missing `trust_repo_code: true`, path traversal (`..`), symlink escape, non-`https://` URL, invalid rule IDs, or `409` when cancelling an already finished run |
| `patch_not_available` | `404` | No `migration.patch` exists for the run (e.g. `FAILED`, `BASELINE FAILED`, `CANCELLED`, or still running) |
| `run_not_found` | `404` | Run ID does not exist in this server session |
| `forbidden_host` | `403` | Disallowed `Host` or `X-Forwarded-Host` header |
| `forbidden_origin` | `403` | Disallowed `Origin` header |
| `unsupported_media_type` | `415` | `POST` request missing `Content-Type: application/json` |

---

## Endpoints

### `GET /api/health`

Query parameters (optional): `provider` (default `"ollama"`), `model` (default `"qwen2.5-coder:7b"`), `base_url`.

Response `200 OK`:
```json
{
  "server": "ok",
  "provider": "ollama",
  "base_url": "http://localhost:11434",
  "provider_reachable": true,
  "model": "qwen2.5-coder:7b",
  "model_installed": true,
  "available_models": ["qwen2.5-coder:7b"],
  "error": null
}
```

### `POST /api/runs`

Starts a new migration run asynchronously.

Request body (`application/json`):
```json
{
  "repo": "/path/to/repo or https://github.com/org/repo.git",
  "changelog_text": "- HTTP.fetch(url) renamed to HTTP.request(url)",
  "provider": "ollama",
  "model": "qwen2.5-coder:7b",
  "base_url": null,
  "dry_run": false,
  "trust_repo_code": true,
  "allow_dirty": false
}
```
- `trust_repo_code` must be boolean `true`.
- `provider`, `model`, `base_url`, `dry_run`, and `allow_dirty` are optional (defaulting to `"ollama"`, `"qwen2.5-coder:7b"`, `null`, `false`, `false`).

Response `201 Created`:
```json
{
  "id": "5892e141abcead0b"
}
```

### `GET /api/runs`

Lists runs created in the current server session (newest first).

Response `200 OK`:
```json
{
  "runs": [
    {
      "id": "5892e141abcead0b",
      "repo": "/private/tmp/demo_repo",
      "status": "SUCCESS",
      "started_at": "2026-11-30T19:12:25Z"
    }
  ]
}
```

### `GET /api/runs/:id`

Returns full state, extracted rules, unsupported entries, parser warnings, findings summary, retry attempts, and output paths for a run.

Response `200 OK`:
```json
{
  "id": "5892e141abcead0b",
  "repo": "/private/tmp/demo_repo",
  "provider": "ollama",
  "model": "qwen2.5-coder:7b",
  "dry_run": false,
  "started_at": "2026-11-30T19:12:25Z",
  "finished_at": "2026-11-30T19:12:36Z",
  "status": "SUCCESS",
  "phase": "done",
  "error": null,
  "rules": [
    {
      "id": "rule-0",
      "type": "rename",
      "old_receiver": "HTTP",
      "old_method": "fetch",
      "new_method": "request",
      "replacement_note": null,
      "approved": true
    }
  ],
  "unsupported": [
    {
      "type": "signature_change",
      "old_receiver": "HTTP",
      "old_method": "timeout",
      "new_method": null,
      "replacement_note": "Pass timeout: keyword",
      "label": "unsupported, manual"
    }
  ],
  "warnings": [],
  "findings_summary": {
    "scanned_files": 4,
    "skipped_files": 0,
    "total_findings": 4,
    "applicable": 2,
    "needs_review": 2,
    "applied_edits": [
      {
        "file": "lib/app.rb",
        "line": 8,
        "old_text": "fetch",
        "new_text": "request",
        "confidence": "high",
        "kind": "rename"
      }
    ],
    "review_items": [
      {
        "file": "lib/app.rb",
        "line": 18,
        "source": "hash.fetch(:key)",
        "confidence": "low",
        "reason": "Local variable `hash` could not be proven to reference HTTP (confidence: `low`)"
      }
    ]
  },
  "attempts": [
    {
      "number": 1,
      "what_changed": "Initial patch (2 edits)",
      "status": "passed",
      "applied": true,
      "error": null,
      "examples": 4,
      "failures": 0
    }
  ],
  "result_paths": {
    "output_dir": "/var/folders/.../rubifix-web-run-...",
    "report_path": "/var/folders/.../MIGRATION_REPORT.md",
    "patch_path": "/var/folders/.../migration.patch",
    "report_available": true,
    "patch_available": true,
    "branch": "rubifix/migration-20261130191235813"
  }
}
```

### `POST /api/runs/:id/confirm-rules`

Resumes a run paused at `AWAITING CONFIRMATION` with the selected rule IDs.

Request body (`application/json`):
```json
{
  "approved_rule_ids": ["rule-0"]
}
```

Response `200 OK`:
```json
{
  "id": "5892e141abcead0b",
  "status": "RUNNING",
  "approved_rule_ids": ["rule-0"]
}
```

### `POST /api/runs/:id/cancel`

Cancels an active (`AWAITING CONFIRMATION` or `RUNNING`) run, cleans up any temporary worktree and `rubifix/*` branch, transitions status to `CANCELLED`, and releases the single-run lock.

Request body (`application/json`): `{}`

Response `200 OK`:
```json
{
  "id": "5892e141abcead0b",
  "status": "CANCELLED"
}
```

### `GET /api/runs/:id/events`

Server-Sent Events (`Content-Type: text/event-stream; charset=utf-8`). Replays buffered events (respecting optional `Last-Event-ID` header or `last_event_id` query param) and streams live events until a terminal event closes the stream. Sends `: keepalive` comments every 15 seconds while idle.

Each SSE frame payload (`data: ...`) is JSON:
```json
{
  "id": 1,
  "type": "changelog_started",
  "status": "RUNNING",
  "phase": "parse",
  "timestamp": "2026-11-30T19:12:25Z",
  "data": { "provider": "ollama", "model": "qwen2.5-coder:7b" }
}
```

Emitted SSE `event:` names:
- `changelog_started`
- `changelog_parsed`
- `confirmation_required`
- `rules_confirmed`
- `warning`
- `scan_started`
- `scan_finished`
- `baseline_started`
- `baseline_finished`
- `revision_requested`
- `attempt_started`
- `patch_applied`
- `tests_started`
- `tests_finished`
- `attempt_finished`
- `report_written`
- `run_finished` (terminal; stream closes)
- `run_failed` (terminal; stream closes)

### `GET /api/runs/:id/report`

Returns `MIGRATION_REPORT.md` (`Content-Type: text/markdown; charset=utf-8`), or `404` if not yet written.

### `GET /api/runs/:id/patch`

Returns `migration.patch` (`Content-Type: text/plain; charset=utf-8`), or `404` `{"error":"patch_not_available",...}` if no patch exists (such as on `FAILED`, `BASELINE FAILED`, or `CANCELLED`).
