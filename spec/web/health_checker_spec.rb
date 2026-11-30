# frozen_string_literal: true

require "net/http"
require "spec_helper"
require_relative "../../lib/rubifix/web"

RSpec.describe Rubifix::Web::HealthChecker do
  subject(:checker) { described_class.new }

  it "reports reachable Ollama and installed model" do
    ok_response = instance_double(
      Net::HTTPSuccess,
      body: '{"models":[{"name":"qwen2.5-coder:7b"},{"name":"llama3:8b"}]}'
    )
    allow(ok_response).to receive(:is_a?).with(Net::HTTPSuccess).and_return(true)
    allow(Net::HTTP).to receive(:start).and_return(ok_response)

    status = checker.check(provider: "ollama", model: "qwen2.5-coder:7b")
    expect(status[:server]).to eq("ok")
    expect(status[:provider_reachable]).to be(true)
    expect(status[:model_installed]).to be(true)
    expect(status[:available_models]).to include("qwen2.5-coder:7b")
  end

  it "reports model_installed false and raises model_not_found when model is absent" do
    ok_response = instance_double(Net::HTTPSuccess, body: '{"models":[{"name":"other:7b"}]}')
    allow(ok_response).to receive(:is_a?).with(Net::HTTPSuccess).and_return(true)
    allow(Net::HTTP).to receive(:start).and_return(ok_response)

    status = checker.check(provider: "ollama", model: "qwen2.5-coder:7b")
    expect(status[:provider_reachable]).to be(true)
    expect(status[:model_installed]).to be(false)

    expect { checker.ensure_ready!(provider: "ollama", model: "qwen2.5-coder:7b") }
      .to raise_error(Rubifix::Web::ApiError) do |err|
        expect(err.code).to eq("model_not_found")
        expect(err.http_status).to eq(422)
      end
  end

  it "reports provider_unreachable when connection fails" do
    allow(Net::HTTP).to receive(:start).and_raise(Errno::ECONNREFUSED, "Connection refused")

    status = checker.check(provider: "ollama", model: "qwen2.5-coder:7b")
    expect(status[:provider_reachable]).to be(false)
    expect(status[:model_installed]).to be(false)

    expect { checker.ensure_ready!(provider: "ollama", model: "qwen2.5-coder:7b") }
      .to raise_error(Rubifix::Web::ApiError) do |err|
        expect(err.code).to eq("provider_unreachable")
        expect(err.http_status).to eq(503)
      end
  end
end
