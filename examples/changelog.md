# HTTP 3.0.0

## Breaking changes

- `HTTP.fetch(url)` has been renamed to `HTTP.request(url)`.
- `HTTP.get_json(url)` has been removed. Use `HTTP.request(url, format: :json)` instead.
