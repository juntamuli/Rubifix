# frozen_string_literal: true

require_relative "../lib/app"

RSpec.describe App do
  subject(:app) { described_class.new }

  describe "#fetch_direct" do
    it "fetches directly using HTTP" do
      response = app.fetch_direct("https://example.com")

      expect(response.status).to eq(200)
      expect(response.body).to eq("fetched:https://example.com")
    end
  end

  describe "#fetch_via_alias" do
    it "fetches using a local alias to HTTP" do
      response = app.fetch_via_alias("https://example.com/alias")

      expect(response.status).to eq(200)
      expect(response.body).to eq("fetched:https://example.com/alias")
    end
  end

  describe "#read_config" do
    it "fetches a key from a Hash" do
      expect(app.read_config).to eq("configured-value")
    end
  end

  describe "#fetch_with_client" do
    it "fetches using an injected client parameter" do
      response = app.fetch_with_client(HTTP, "https://example.com/param")

      expect(response.status).to eq(200)
      expect(response.body).to eq("fetched:https://example.com/param")
    end
  end
end
