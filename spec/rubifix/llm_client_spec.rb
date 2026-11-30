# frozen_string_literal: true

require "spec_helper"

RSpec.describe Rubifix::LLMClient do
  def build_fake_context(response_content: "[]", error_to_raise: nil)
    recorded = {}
    config = Struct.new(
      :ollama_api_base,
      :ollama_api_key,
      :openai_api_base,
      :openai_api_key
    ).new

    chat_double = instance_double(RubyLLM::Chat)
    if error_to_raise
      allow(chat_double).to receive(:ask).and_raise(error_to_raise)
    else
      message_double = instance_double(RubyLLM::Message, content: response_content)
      allow(chat_double).to receive(:ask).and_return(message_double)
    end

    ctx_double = instance_double(RubyLLM::Context)
    allow(ctx_double).to receive(:chat) do |**kwargs|
      recorded[:chat_kwargs] = kwargs
      chat_double
    end

    allow(RubyLLM).to receive(:context) do |&block|
      block.call(config)
      recorded[:config] = config
      ctx_double
    end

    recorded
  end

  it "configures ollama by default at http://localhost:11434 with qwen2.5-coder:7b and assume_model_exists" do
    recorded = build_fake_context(response_content: "[]")

    client = described_class.new
    expect(client.complete("hello")).to eq("[]")

    expect(recorded[:config].ollama_api_base).to eq("http://localhost:11434/v1")
    expect(recorded[:chat_kwargs]).to eq(
      model: "qwen2.5-coder:7b",
      provider: :ollama,
      assume_model_exists: true
    )
  end

  it "configures lmstudio using OpenAI provider at http://localhost:1234/v1 with a dummy API key" do
    recorded = build_fake_context(response_content: "[]")

    client = described_class.new(provider: "lmstudio", model: "qwen2.5-coder")
    expect(client.complete("hello")).to eq("[]")

    expect(recorded[:config].openai_api_base).to eq("http://localhost:1234/v1")
    expect(recorded[:config].openai_api_key).not_to be_nil
    expect(recorded[:config].openai_api_key).not_to be_empty
    expect(recorded[:chat_kwargs]).to eq(
      model: "qwen2.5-coder",
      provider: :openai,
      assume_model_exists: true
    )
  end

  it "allows --base-url to override the provider base URL" do
    recorded_ollama = build_fake_context(response_content: "[]")
    described_class.new(provider: "ollama", model: "qwen2.5-coder:7b", base_url: "http://127.0.0.1:11500").complete("hi")
    expect(recorded_ollama[:config].ollama_api_base).to eq("http://127.0.0.1:11500/v1")

    recorded_lm = build_fake_context(response_content: "[]")
    described_class.new(provider: "lmstudio", model: "local-model", base_url: "http://127.0.0.1:9999/v1").complete("hi")
    expect(recorded_lm[:config].openai_api_base).to eq("http://127.0.0.1:9999/v1")
  end

  it "raises a friendly ConnectionError naming the URL and how to start Ollama/LM Studio" do
    build_fake_context(error_to_raise: Errno::ECONNREFUSED.new("Connection refused - localhost:11434"))

    ollama_client = described_class.new(provider: "ollama", model: "qwen2.5-coder:7b")
    expect do
      ollama_client.complete("hi")
    end.to raise_error(Rubifix::LLMClient::ConnectionError) { |err|
      expect(err.message).to include("http://localhost:11434")
      expect(err.message).to match(/ollama serve/i)
    }

    build_fake_context(error_to_raise: RubyLLM::ConnectionError.new("Failed to open TCP connection"))

    lm_client = described_class.new(provider: "lmstudio", model: "local-model")
    expect do
      lm_client.complete("hi")
    end.to raise_error(Rubifix::LLMClient::ConnectionError) { |err|
      expect(err.message).to include("http://localhost:1234/v1")
      expect(err.message).to match(/LM Studio/i)
    }
  end

  it "raises a friendly ModelNotFoundError when the model is missing" do
    build_fake_context(error_to_raise: RubyLLM::ModelNotFoundError.new("model 'missing-tag' not found"))

    ollama_client = described_class.new(provider: "ollama", model: "missing-tag")
    expect do
      ollama_client.complete("hi")
    end.to raise_error(Rubifix::LLMClient::ModelNotFoundError) { |err|
      expect(err.message).to include("missing-tag")
      expect(err.message).to match(/ollama pull missing-tag/i)
    }

    build_fake_context(error_to_raise: RubyLLM::BadRequestError.new("The model `missing-lm` does not exist"))

    lm_client = described_class.new(provider: "lmstudio", model: "missing-lm")
    expect do
      lm_client.complete("hi")
    end.to raise_error(Rubifix::LLMClient::ModelNotFoundError) { |err|
      expect(err.message).to include("missing-lm")
      expect(err.message).to match(/LM Studio/i)
    }
  end
end
