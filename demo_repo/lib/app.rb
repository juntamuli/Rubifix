# frozen_string_literal: true

require_relative "http"

# Sample application exercising different `fetch` call shapes.
class App
  def fetch_direct(url)
    HTTP.fetch(url)
  end

  def fetch_via_alias(url)
    client = HTTP
    client.fetch(url)
  end

  def read_config
    hash = { key: "configured-value" }
    hash.fetch(:key)
  end

  def fetch_with_client(http, url)
    http.fetch(url)
  end
end
