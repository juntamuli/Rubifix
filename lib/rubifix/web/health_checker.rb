# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module Rubifix
  module Web
    # Checks local LLM provider reachability and whether the requested model is available.
    class HealthChecker
      OPEN_TIMEOUT = 2
      READ_TIMEOUT = 3

      def check(provider: "ollama", model: LLMClient::DEFAULT_MODEL, base_url: nil)
        normalized_provider = validate_provider!(provider)
        normalized_model = validate_model!(model)
        resolved_base = resolve_base_url(normalized_provider, base_url)

        models = fetch_models(normalized_provider, resolved_base)
        installed = model_installed?(normalized_provider, normalized_model, models)

        {
          server: "ok",
          provider: normalized_provider,
          base_url: resolved_base,
          provider_reachable: true,
          model: normalized_model,
          model_installed: installed,
          available_models: models,
          error: nil
        }
      rescue ApiError
        raise
      rescue StandardError => e
        {
          server: "ok",
          provider: normalized_provider,
          base_url: resolved_base,
          provider_reachable: false,
          model: normalized_model,
          model_installed: false,
          available_models: [],
          error: e.message
        }
      end

      def ensure_ready!(provider:, model:, base_url: nil)
        status = check(provider: provider, model: model, base_url: base_url)
        unless status[:provider_reachable]
          raise ApiError.new(
            "provider_unreachable",
            "Could not reach #{status[:provider]} at #{status[:base_url]}: #{status[:error]}",
            http_status: 503
          )
        end

        return status if status[:model_installed]

        raise ApiError.new(
          "model_not_found",
          "Model `#{status[:model]}` is not available on #{status[:provider]} (#{status[:base_url]})",
          http_status: 422
        )
      end

      private

      def validate_provider!(provider)
        normalized = provider.to_s.strip.downcase
        return normalized if LLMClient::SUPPORTED_PROVIDERS.include?(normalized)

        raise ApiError.new(
          "bad_request",
          "Unsupported provider #{provider.inspect}. Supported: #{LLMClient::SUPPORTED_PROVIDERS.join(', ')}",
          http_status: 400
        )
      end

      def validate_model!(model)
        trimmed = model.to_s.strip
        return trimmed unless trimmed.empty?

        raise ApiError.new("bad_request", "model must be a non-empty string", http_status: 400)
      end

      def resolve_base_url(provider, override)
        raw = if override.nil? || override.to_s.strip.empty?
                provider == "lmstudio" ? LLMClient::DEFAULT_LMSTUDIO_BASE : LLMClient::DEFAULT_OLLAMA_BASE
              else
                override.to_s.strip
              end

        cleaned = raw.chomp("/")
        uri = URI.parse(cleaned)
        unless uri.is_a?(URI::HTTP) && uri.host && !uri.host.empty?
          raise ApiError.new("bad_request", "base_url must be a valid http(s) URL", http_status: 400)
        end

        cleaned
      rescue URI::InvalidURIError
        raise ApiError.new("bad_request", "base_url must be a valid http(s) URL", http_status: 400)
      end

      def fetch_models(provider, base_url)
        endpoint = if provider == "lmstudio"
                     v1 = base_url.end_with?("/v1") ? base_url : "#{base_url}/v1"
                     "#{v1}/models"
                   else
                     ollama_root = base_url.sub(%r{/v1\z}, "")
                     "#{ollama_root}/api/tags"
                   end

        body = http_get_json!(endpoint)
        if provider == "lmstudio"
          Array(body["data"]).filter_map { |entry| entry["id"]&.to_s }
        else
          Array(body["models"]).filter_map { |entry| entry["name"]&.to_s }
        end
      end

      def http_get_json!(endpoint)
        uri = URI.parse(endpoint)
        response = Net::HTTP.start(
          uri.host,
          uri.port,
          use_ssl: uri.scheme == "https",
          open_timeout: OPEN_TIMEOUT,
          read_timeout: READ_TIMEOUT
        ) do |http|
          http.request(Net::HTTP::Get.new(uri))
        end

        unless response.is_a?(Net::HTTPSuccess)
          raise "HTTP #{response.code} from #{endpoint}"
        end

        JSON.parse(response.body.to_s)
      end

      def model_installed?(provider, model, available_models)
        return true if available_models.include?(model)
        return available_models.include?("#{model}:latest") if provider == "ollama" && !model.include?(":")

        false
      end
    end
  end
end
