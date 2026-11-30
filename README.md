# Rubifix

Rubifix is a changelog-driven code-migration CLI for Ruby repositories. Given a git repository and a changelog, it extracts deprecated API rules using a local LLM, locates usages via Ruby AST analysis, applies validated patches inside an isolated temporary git worktree, runs `bundle exec rspec` (with up to 3 attempts total when revising failures), and writes `MIGRATION_REPORT.md` and `migration.patch`.

## Requirements & Installation

- Ruby **3.2+**
- Git
- Bundler
- Node.js **18+** & npm (for building the Web UI)
- A local LLM runtime ([Ollama](https://ollama.com) or [LM Studio](https://lmstudio.ai))

```bash
bundle install
chmod +x bin/rubifix bin/rubifix-web bin/smoke
cd web && npm install && npm run build && cd ..
```

## LLM Provider Setup

### Ollama (default)
Rubifix defaults to `ollama` (`--provider ollama`, `--model qwen2.5-coder:7b`, base URL `http://localhost:11434`):

```bash
ollama serve
ollama pull qwen2.5-coder:7b
```

### LM Studio
Rubifix supports LM Studio via its OpenAI-compatible local server (`http://localhost:1234/v1`):

1. Open LM Studio, download/load a model, and start the **Local Server** on port `1234`.
2. Run Rubifix with:

```bash
bundle exec bin/rubifix --repo /path/to/repo --changelog CHANGELOG.md \
  --provider lmstudio --model <loaded-model-id>
```

Use `--base-url <url>` to override either provider's endpoint.

## Usage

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
Run an end-to-end smoke check against a temporary copy of `demo_repo/` using your real local model and print the generated report:

```bash
bundle exec bin/smoke
# Optional overrides:
RUBIFIX_PROVIDER=lmstudio RUBIFIX_MODEL=qwen2.5-coder bundle exec bin/smoke
```

## Web UI Usage (`bin/rubifix-web`)

Build the React/Vite frontend into `web/dist/` and start the local Sinatra/Puma server:

```bash
cd web && npm install && npm run build && cd ..
bundle exec bin/rubifix-web --port 4567
```

Open `http://127.0.0.1:4567` in your browser.

### Web Options
- `--port PORT`: TCP port to bind on `127.0.0.1` (default: `4567`).
- `--api-only`: Start only the `/api/*` server without requiring `web/dist` (useful alongside `cd web && npm run dev` during frontend development).

If `web/dist` has not been built yet, `bin/rubifix-web` prints build instructions and exits with status `1`.

### Web Workflow
1. Check the `/api/health` badge to confirm your local LLM provider and model (`qwen2.5-coder:7b` by default) are reachable.
2. Enter a local git repository root path or `https://` git URL, paste or upload a changelog, choose provider/model/options, and check **"I understand tests execute this repo's code"**.
3. Review the extracted `rename`/`removed` rules (alongside any non-selectable unsupported items and parser warnings), select rules to apply, and click **Continue** (or **Cancel Run**; unconfirmed runs auto-cancel after 10 minutes).
4. Watch live SSE progress (`parse`, `confirm_rules`, `scan`, `baseline`, `apply`, `test`, `report`) and inspect or download `MIGRATION_REPORT.md` and `migration.patch` (when available).

## How Confidence Works

Rubifix classifies every matching `send` / safe-navigation (`csend`) call site:

- **`:high`** (`:applicable`): Receiver is literally the target constant (e.g., `HTTP.fetch(url)` or `HTTP&.fetch(url)`).
- **`:medium`** (`:applicable`): Receiver is a local variable with **one** straight-line assignment to that constant in the same lexical scope preceding the call (not inside `if`/`case`/loops/`rescue`/blocks), e.g. `client = HTTP; client.fetch(url)`. Edits for `:removed` rules are also capped at `:medium`.
- **`:low`** (`:needs_review`): Anything else—conditional/block/multiple assignments, decoys like `hash.fetch(:key)`, method parameters like `http.fetch(url)`, or unknown receivers. Low-confidence calls are **never** auto-patched and **never** sent to the LLM.

## Statuses & Exit Codes

| Status | Meaning | Exit Code |
| :--- | :--- | :--- |
| `SUCCESS` | Edits applied and final test run passed (`examples > 0` and `examples >= baseline`) | `0` |
| `NO CHANGES NEEDED` | Zero rules extracted or zero findings in repository | `0` |
| `DRY RUN` | `--dry-run` completed scan and wrote report | `0` |
| `NEEDS REVIEW` | Findings could not be auto-applied or failure was unrelated to edited lines | `1` (nonzero) |
| `FAILED` | Post-patch tests failed, timed out, dropped examples, or exhausted 3 attempts | `1` (nonzero) |
| `BASELINE FAILED` | Untouched `HEAD` baseline tests failed or had 0 examples (no patch generated) | `1` (nonzero) |
| `CANCELLED` | Web UI run cancelled by the user or confirmation timed out after 10 minutes | — (Web UI) |

Transient web run states: `RUNNING` and `AWAITING CONFIRMATION`.

CLI errors (missing repo, non-git or subdirectory path, dirty working tree without `--allow-dirty`, Ollama/LM Studio unreachable, model not found, malformed changelog/LLM JSON after retries, declined confirmation, or non-TTY without `--yes`) print an `Error:` message to stderr and exit with code `1`.

## Limitations

- **Only tracked `.rb` files are scanned** (`git ls-files '*.rb'`). Files such as `.erb`, `.rake`, `.gemspec`, `Rakefile`, or YAML configs, as well as untracked `.rb` files and `vendor/` paths, are not scanned.
- **v1 scope**: Automated migrations cover method `:rename` and single-expression `:removed` replacements only; argument-shape or class renames are listed as `"unsupported, manual"`.
- **Tests do not prove correctness**: Passing RSpec runs mean the test suite passed, not that every edge case or production behavior is verified—always review `migration.patch` and `MIGRATION_REPORT.md` before merging.

## Safety Warning

> **Do not run Rubifix on untrusted repositories.**
> - Running `bundle exec rspec` inside the baseline or migration worktree executes the target repository's Ruby code (`Gemfile`, `spec_helper.rb`, application code, and tests) with your local environment, filesystem, and network permissions.
> - `bin/rubifix-web` binds strictly to `127.0.0.1`, validates `Host` and `Origin` headers, rejects non-`application/json` `POST` requests, and has no wildcard CORS. Do not expose it beyond localhost.
> - Passing tests do not prove correctness; always review `migration.patch` and `MIGRATION_REPORT.md` before merging.
