# Rubifix project rules

Rubifix is a changelog-driven code-migration CLI for Ruby repos. Given a repo
and a changelog, it finds deprecated API usage via AST analysis, patches it in
an isolated git worktree, runs RSpec, retries failed patches up to 3 times,
and writes migration.patch + MIGRATION_REPORT.md.

## Stack
Ruby 3.2+, parser + rubocop-ast, Thor, RSpec, ruby_llm (Ollama default
provider), diff-lcs only if needed. No other gems without asking me.
- Web UI: Sinatra serves a JSON API only (lib/rubifix/web/), React + Vite
  frontend lives in web/ (plain JavaScript). Dev: Vite proxies /api to
  Sinatra. Prod: Sinatra serves web/dist. Bind to 127.0.0.1 only.
- Frontend: function components with hooks, no Redux, no Next.js, no UI kit,
  no TypeScript. Keep components small. Allowed libs: react, react-router-dom,
  react-diff-viewer-continued. Ask before adding anything else.

## Structure
bin/rubifix, lib/rubifix.rb, lib/rubifix/{cli,changelog_parser,repo_scanner,
patch_generator,patch_applier,test_runner,failure_analyzer,report_builder}.rb,
spec/, demo_repo/, examples/changelog.md, Gemfile, README.md.
All code lives in the `Rubifix` module namespace.

## Working rules
- Build ONLY the phase I ask for. Do not scaffold future modules.
- Every module gets RSpec specs. Run `bundle exec rspec` and show the real
  output before saying a phase is done. Never claim something works unless you ran it.
- Keep code simple and readable. No metaprogramming tricks.
- Show the implementation plan first and wait for my approval.

## Safety rules (product requirements)
- Never modify the user's original branch or working tree. All edits happen
  in a temporary git worktree on a new branch. Clean up the worktree afterwards.
- LLM output is untrusted. Validate before applying: it must parse as Ruby, and
  it may only change the detected deprecated-API node.
- Ambiguous matches are marked "needs human review" and NOT applied.
- Rubifix must never report success unless the test suite passes.
- Run the test suite on the untouched code first (baseline). If the baseline
  fails, report that and do not attribute failures to the migration.
- v1 scope: method renames and removed-method replacements only.
