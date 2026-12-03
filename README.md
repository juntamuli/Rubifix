# Rubifix

Rubifix is a local, changelog-driven code-migration tool for Ruby repositories (CLI + Web UI). Given a git repository and a changelog, it extracts deprecated API rules via a local LLM, locates usages through Ruby AST analysis, applies validated patches inside an isolated temporary git worktree, verifies tests with `bundle exec rspec` (up to 3 attempts total when revising `:removed` failures), and produces `MIGRATION_REPORT.md` and `migration.patch`.

## Features

- **Local LLM rule extraction**: Extracts `:rename` and `:removed` rules with strict schema validation and retries; flags unsupported breaking changes as `"unsupported, manual"` and emits a warning if a non-empty changelog yields zero rules.
- **AST-based scanning (`Parser`)**: Inspects tracked `.rb` files (`send` / `csend`) and classifies findings as `:high`, `:medium`, or `:low` confidence. Low-confidence calls are never auto-patched.
- **Isolated git worktrees**: Runs baseline and post-patch tests in a temporary git worktree on a `rubifix/*` branch—your original branch and working tree are never modified.
- **CLI & Local Web App**: Run headlessly via `bin/rubifix` or interactively via `bin/rubifix-web` (Sinatra JSON/SSE API + React/Vite UI bound to `127.0.0.1`).

---

## Screenshots

### Launch & Repository Input
![Rubifix Hero Launch Screen](docs/screenshots/hero.jpg)

### Agent Pipeline
![Rubifix Horizontal Agent Pipeline](docs/screenshots/pipeline.jpg)

### Migration Workbench
![Rubifix Migration Workbench](docs/screenshots/workbench.jpg)

---

## Requirements & Installation

- **Ruby** 3.2+
- **Git**
- **Bundler**
- **Node.js** 18+ and **npm** (for building/running the Web UI)
- A local LLM runtime: [Ollama](https://ollama.com) or [LM Studio](https://lmstudio.ai)

```bash
bundle install
chmod +x bin/rubifix bin/rubifix-web bin/smoke
cd web && npm install && npm run build && cd ..
```

---

## LLM Provider Setup

### Ollama (default)
Rubifix defaults to `ollama`, model `qwen2.5-coder:7b`, base URL `http://localhost:11434`:

```bash
ollama serve
ollama pull qwen2.5-coder:7b
```

### LM Studio
Rubifix supports LM Studio via its OpenAI-compatible local server (`http://localhost:1234/v1`):

1. Open LM Studio, load a model, and start the **Local Server** on port `1234`.
2. Pass `--provider lmstudio --model <loaded-model-id>` (or select **LM Studio** in the Web UI's top-right settings menu).

Use `--base-url <url>` (or the Web UI **Base URL** setting) to override either provider's endpoint.

---

## Web UI Usage (`bin/rubifix-web`)

Build the frontend into `web/dist/` and start the local Sinatra/Puma server:

```bash
cd web && npm install && npm run build && cd ..
bundle exec bin/rubifix-web --port 4567
```

Open **http://127.0.0.1:4567** in your browser.

### Options
- `--port PORT`: Port to bind on `127.0.0.1` (default: `4567`).
- `--api-only`: Start only the `/api/*` server without requiring `web/dist` (used with Vite dev mode).

If `web/dist` has not been built and `--api-only` is not passed, `bin/rubifix-web` prints build instructions and exits with status `1`.

### Frontend Development Mode (Vite HMR)
Run the API server and Vite dev server in two terminals:

```bash
# Terminal 1
bundle exec bin/rubifix-web --api-only --port 4567

# Terminal 2
cd web && npm run dev
```

Vite proxies `/api/*` requests to `http://127.0.0.1:4567`.

### Web Workflow
1. **Check health**: The top-right status pill queries `/api/health` and opens a popover for Provider, Model (`qwen2.5-coder:7b` default), and Base URL settings.
2. **Step 1 — Repository**: Enter a clean local git repository root path or an `https://` git URL.
3. **Step 2 — Changelog**: Paste changelog text or upload a `.md` / `.txt` file.
4. **Step 3 — Confirm & Run**: Toggle optional `Dry run` / `Allow dirty working tree`, check **"I understand tests execute this repo's code"**, and click **Run Migration**.
5. **Confirm Rules**: Review extracted `rename`/`removed` rules (alongside non-selectable unsupported items and parser warnings), select rules to apply, and click **Continue** (or **Cancel Run**; unconfirmed runs auto-cancel after 10 minutes).
6. **Inspect & Download**: Follow live SSE progress (`parse`, `confirm_rules`, `scan`, `baseline`, `apply`, `test`, `report`), review patched diffs and manual-review reasons, and download `MIGRATION_REPORT.md` and `migration.patch` (when available).

### Web Security & Isolation Controls
- Binds strictly to `127.0.0.1` by default (no wildcard CORS headers).
- Rejects requests with disallowed `Host` / `X-Forwarded-Host` (`403 forbidden_host`) or cross-site `Origin` (`403 forbidden_origin`) headers unless `RUBIFIX_ALLOWED_HOSTS` / `RENDER_EXTERNAL_HOSTNAME` is configured for a reverse proxy.
- Requires `Content-Type: application/json` on all `POST` endpoints (`415 unsupported_media_type`).
- Rejects path traversal (`..`), symlink escapes, non-`https://` git URLs, and missing `trust_repo_code: true`.
- Enforces a single active run at a time (`409 run_in_progress`) and supports `POST /api/runs/:id/cancel`.

---

## Deploying on Render (Free Tier)

This repo includes [Dockerfile](Dockerfile) and [render.yaml](render.yaml) configured for Render's free Docker Web Service plan:

1. Push this repository to GitHub.
2. In the [Render Dashboard](https://dashboard.render.com), click **New +** -> **Blueprint** (or **Web Service** -> **Docker**) and select your repo.
3. Render automatically builds the Vite frontend (`web/dist`) and Ruby backend (`bin/rubifix-web`), binds to `0.0.0.0:$PORT`, and allows `RENDER_EXTERNAL_HOSTNAME`.
4. To run actual migrations on Render, open the top-right **LLM Settings** (`ready` / `offline` pill) and point **Provider** + **Base URL** to a reachable Ollama or OpenAI-compatible LM Studio/LLM endpoint (since Render's free container has no local GPU/Ollama daemon). For custom domains, set `RUBIFIX_ALLOWED_HOSTS` in Render's Environment tab.

---

## CLI Usage (`bin/rubifix`)

```bash
bundle exec bin/rubifix \
  --repo /path/to/target_repo \
  --changelog /path/to/CHANGELOG.md \
  [--provider ollama|lmstudio] \
  [--model qwen2.5-coder:7b] \
  [--base-url URL] \
  [--dry-run] \
  [--allow-dirty] \
  [--yes] \
  [--output-dir ./rubifix-output/<timestamp>/]
```

### Options
- `--repo`: Path to the root of a clean git repository (must match `git rev-parse --show-toplevel`).
- `--changelog`: Path to the changelog file.
- `--provider`: LLM provider (`ollama` default, or `lmstudio`).
- `--model`: Model name/tag (`qwen2.5-coder:7b` default).
- `--base-url`: Override the provider base URL.
- `--dry-run`: Parse changelog, scan `.rb` files, and write `MIGRATION_REPORT.md` without creating a worktree/branch or running tests.
- `--allow-dirty`: Override the dirty-working-tree guard with a warning (untracked files are still not scanned).
- `--yes`: Skip the interactive rule confirmation prompt (required for non-interactive/CI runs).
- `--output-dir`: Directory for `MIGRATION_REPORT.md` and `migration.patch` (default `./rubifix-output/<timestamp>/`; must not be inside `--repo`).

### Smoke Script (`bin/smoke`)
Run an end-to-end CLI smoke check against a temporary copy of `demo_repo/` using your local LLM:

```bash
bundle exec bin/smoke
# Optional overrides:
RUBIFIX_PROVIDER=lmstudio RUBIFIX_MODEL=qwen2.5-coder bundle exec bin/smoke
```

---

## How Confidence Works

Rubifix classifies every matching `send` / safe-navigation (`csend`) call site:

- **`:high`** (`:applicable`): Receiver is literally the target constant (e.g., `HTTP.fetch(url)` or `HTTP&.fetch(url)`).
- **`:medium`** (`:applicable`): Receiver is a local variable with **one** straight-line assignment to that constant in the same lexical scope preceding the call (not inside `if`/`case`/loops/`rescue`/blocks), e.g. `client = HTTP; client.fetch(url)`. Edits for `:removed` rules are also capped at `:medium`.
- **`:low`** (`:needs_review`): Anything else—conditional/block/multiple assignments, decoys like `hash.fetch(:key)`, method parameters like `http.fetch(url)`, or unknown receivers. Low-confidence calls are **never** auto-patched and **never** sent to the LLM.

---

## Statuses & Exit Codes

| Status | Meaning | CLI Exit Code |
| :--- | :--- | :--- |
| `SUCCESS` | Edits applied and final test run passed (`examples > 0` and `examples >= baseline`) | `0` |
| `NO CHANGES NEEDED` | Zero rules extracted or zero findings in repository | `0` |
| `DRY RUN` | `--dry-run` completed scan and wrote report | `0` |
| `NEEDS REVIEW` | Findings could not be auto-applied, unsupported-only changelog, or failure unrelated to edited lines | `1` |
| `FAILED` | Post-patch tests failed, timed out, dropped examples, or exhausted 3 attempts (no patch generated) | `1` |
| `BASELINE FAILED` | Untouched `HEAD` baseline tests failed or had 0 examples (no patch generated) | `1` |
| `CANCELLED` | Web run cancelled by the user or confirmation timed out after 10 minutes | — (Web UI) |

Transient web run statuses: `RUNNING` and `AWAITING CONFIRMATION`.

CLI errors (missing repo, non-git or subdirectory path, dirty working tree without `--allow-dirty`, provider unreachable, model not found, malformed changelog/LLM JSON after retries, declined confirmation, or non-TTY without `--yes`) print `Error: ...` to stderr and exit with code `1`.

---

## Project Structure

```text
bin/
  rubifix              # Thor CLI entrypoint
  rubifix-web          # Puma web server launcher (127.0.0.1)
  smoke                # End-to-end demo_repo smoke test
lib/rubifix/
  pipeline.rb          # Migration orchestrator (print-free, event-driven)
  changelog_parser.rb  # LLM rule extraction & strict schema validation
  repo_scanner.rb      # Parser AST scanner & confidence scorer
  patch_generator.rb   # Deterministic :rename & validated :removed edits
  patch_applier.rb     # Temporary git worktree & branch manager
  test_runner.rb       # Subprocess RSpec runner with timeout & cancellation
  failure_analyzer.rb  # Failure classification & 3-attempt retry logic
  report_builder.rb    # MIGRATION_REPORT.md & migration.patch writer
  web/                 # Sinatra JSON/SSE API, RunManager, RepoResolver, HealthChecker
web/                   # Plain-JS React + Vite frontend
spec/                  # RSpec suite (core engine + Rack::Test web API specs)
demo_repo/             # Sample Ruby fixture repository
examples/              # Sample changelog
```

---

## Development & Testing

```bash
# Backend + web API specs
bundle exec rspec

# Frontend Vitest suite
cd web && npm test

# Production frontend build
cd web && npm run build
```

---

## Limitations

- **Only tracked `.rb` files are scanned** (`git ls-files '*.rb'`). Files such as `.erb`, `.rake`, `.gemspec`, `Rakefile`, or YAML configs, as well as untracked `.rb` files and `vendor/` paths, are not scanned.
- **v1 scope**: Automated migrations cover method `:rename` and single-expression `:removed` replacements only; argument-shape or class renames are listed as `"unsupported, manual"`.
- **Tests do not prove correctness**: Passing RSpec runs mean the test suite passed, not that every edge case or production behavior is verified—always review `migration.patch` and `MIGRATION_REPORT.md` before merging.

## Safety Warning

> **Do not run Rubifix on untrusted repositories.**
> - Running `bundle exec rspec` inside the baseline or migration worktree executes the target repository's Ruby code (`Gemfile`, `spec_helper.rb`, application code, and tests) with your local environment, filesystem, and network permissions.
> - `bin/rubifix-web` binds strictly to `127.0.0.1`, validates `Host` and `Origin` headers, rejects non-`application/json` `POST` requests, and emits no wildcard CORS headers. Do not expose it beyond localhost.
> - Passing tests do not prove correctness; always review `migration.patch` and `MIGRATION_REPORT.md` before merging.
>
> - by JUN
