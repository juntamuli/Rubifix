# frozen_string_literal: true

require "ruby_llm"

module Rubifix
  # Configures isolated RubyLLM contexts for local providers (Ollama / LM Studio)
  # and exposes a simple #complete(prompt) -> String interface.
  class LLMClient
    class Error < StandardError; end
    class ConnectionError < Error; end
    class ModelNotFoundError < Error; end

    DEFAULT_OLLAMA_BASE = "http://localhost:11434"
    DEFAULT_LMSTUDIO_BASE = "http://localhost:1234/v1"
    DEFAULT_MODEL = "qwen2.5-coder:7b"
    SUPPORTED_PROVIDERS = %w[ollama lmstudio].freeze

    attr_reader :provider, :model, :base_url

    def initialize(provider: "ollama", model: DEFAULT_MODEL, base_url: nil)
      @provider = provider.to_s.downcase
      @model = model.to_s
      unless SUPPORTED_PROVIDERS.include?(@provider)
        raise Error, "Unsupported provider #{@provider.inspect}. Supported providers: #{SUPPORTED_PROVIDERS.join(', ')}"
      end

      @base_url = resolve_base_url(base_url)
    end

    def complete(prompt)
      ctx, provider_sym = build_context
      chat = ctx.chat(model: @model, provider: provider_sym, assume_model_exists: true)
      response = chat.ask(prompt)
      response.content.to_s
    rescue RubyLLM::ConnectionError, Errno::ECONNREFUSED, Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise ConnectionError, friendly_connection_error(e)
    rescue RubyLLM::ModelNotFoundError => e
      raise ModelNotFoundError, friendly_model_not_found_error(e)
    rescue RubyLLM::Error => e
      if e.message.match?(/model.*not found|does not exist|not loaded/i)
        raise ModelNotFoundError, friendly_model_not_found_error(e)
      end

      raise Error, "LLM request failed (#{@provider}/#{@model}): #{e.message}"
    end

    private

    def resolve_base_url(override)
      raw = override.nil? || override.to_s.strip.empty? ? default_base_url : override.to_s.strip
      raw.chomp("/")
    end

    def default_base_url
      @provider == "lmstudio" ? DEFAULT_LMSTUDIO_BASE : DEFAULT_OLLAMA_BASE
    end

    def ensure_v1(url)
      url.end_with?("/v1") ? url : "#{url}/v1"
    end

    def build_context
      api_base = ensure_v1(@base_url)

      if @provider == "lmstudio"
        ctx = RubyLLM.context do |config|
          config.openai_api_base = api_base
          config.openai_api_key = "lm-studio"
        end
        [ctx, :openai]
      else
        ctx = RubyLLM.context do |config|
          config.ollama_api_base = api_base
        end
        [ctx, :ollama]
      end
    end

    def friendly_connection_error(error)
      hint = if @provider == "lmstudio"
               "Start LM Studio and enable the Local Server on #{@base_url}."
             else
               "Start Ollama with `ollama serve` (and ensure model `#{@model}` is pulled with `ollama pull #{@model}`)."
             end

      "Could not connect to #{@provider} at #{@base_url}: #{error.message}. #{hint}"
    end

    def friendly_model_not_found_error(error)
      hint = if @provider == "lmstudio"
               "Load model `#{@model}` in LM Studio before running Rubifix."
             else
               "Pull it first with `ollama pull #{@model}` (or pass `--model` with an installed model)."
             end

      "Model `#{@model}` was not found on #{@provider} (#{@base_url}): #{error.message}. #{hint}"
    end
  end
end
