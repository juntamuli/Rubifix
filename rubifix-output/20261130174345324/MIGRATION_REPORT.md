# Rubifix Migration Report

## Status

**SUCCESS**

## Files Scanned

- `lib/app.rb`
- `lib/http.rb`
- `spec/app_spec.rb`
- `spec/spec_helper.rb`

### Skipped Files

- None

## Deprecated APIs Found

Rules checked:
- `HTTP.fetch` -> `HTTP.request` (rename)
- `HTTP.get_json` -> `removed (Use HTTP.request(url, format: :json) instead)` (removed)

Findings (4):
- `lib/app.rb:8` `HTTP.fetch(url)` (confidence: `high`, status: `applicable`)
- `lib/app.rb:13` `client.fetch(url)` (confidence: `medium`, status: `applicable`)
- `lib/app.rb:18` `hash.fetch(:key)` (confidence: `low`, status: `needs_review`)
- `lib/app.rb:22` `http.fetch(url)` (confidence: `low`, status: `needs_review`)

## Patches Applied

- Branch: `rubifix/migration-20261130174350635`
- Files modified (1): `lib/app.rb`
- Total edits: 2

## Confidence Per Change

- `lib/app.rb:8` `fetch` -> `request` (`high`)
- `lib/app.rb:13` `fetch` -> `request` (`medium`)

## Before / After Snippets

### `lib/app.rb:8`

Before:
```ruby
    HTTP.fetch(url)
```
After:
```ruby
    HTTP.request(url)
```

### `lib/app.rb:13`

Before:
```ruby
    client.fetch(url)
```
After:
```ruby
    client.request(url)
```

## Manual Review Needed

- `lib/app.rb:18` `hash.fetch(:key)` — Local variable `hash` could not be proven to reference HTTP (confidence: `low`)
- `lib/app.rb:22` `http.fetch(url)` — Local variable `http` could not be proven to reference HTTP (confidence: `low`)

## Attempts

- **Attempt 1** (`PASSED`): Initial patch (2 edits)

## Test Results

### Baseline
- Outcome: **PASSED**
- Summary: 4 examples, 0 failures, 0 pending, 0 outside-example errors
- Duration: 0.134s

### Post-Patch
- Outcome: **PASSED**
- Summary: 4 examples, 0 failures, 0 pending, 0 outside-example errors
- Duration: 0.131s

## Disclaimer

Passing tests do not prove correctness. Please review `migration.patch` and all manual-review items before merging.
