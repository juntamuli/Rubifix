# frozen_string_literal: true

# Fake HTTP client module with deprecated `fetch` and replacement `request`.
module HTTP
  Response = Struct.new(:url, :status, :body, keyword_init: true)

  def self.fetch(url)
    Response.new(url: url, status: 200, body: "fetched:#{url}")
  end

  def self.request(url)
    Response.new(url: url, status: 200, body: "fetched:#{url}")
  end
end
