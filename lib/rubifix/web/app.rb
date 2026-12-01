# frozen_string_literal: true

require "json"
require "sinatra/base"
require "uri"

module Rubifix
  module Web
    # Sinatra JSON + SSE server wrapping Rubifix::Pipeline on 127.0.0.1.
    class App < Sinatra::Base
      DEFAULT_PORT = 4567
      SSE_KEEPALIVE_SECONDS = 15

      configure do
        set :show_exceptions, false
        set :raise_errors, false
        set :dump_errors, false
        set :protection, except: :host_authorization
        set :host_authorization, permitted_hosts: []
        set :server_port, DEFAULT_PORT
        set :allowed_hosts, []
        set :dist_dir, File.expand_path("../../../web/dist", __dir__)
        set :serve_static, true
        set :run_manager, -> { RunManager.new }
        set :health_checker, -> { HealthChecker.new }
      end

      before do
        validate_host_header!
        validate_origin_header!
        validate_post_content_type! if request.post?
      end

      get "/api/health" do
        json_response(
          200,
          health_checker.check(
            provider: params["provider"] || "ollama",
            model: params["model"] || LLMClient::DEFAULT_MODEL,
            base_url: params["base_url"]
          )
        )
      end

      post "/api/runs" do
        payload = parse_json_body!
        run = run_manager.start_run(payload)
        json_response(201, { id: run.id })
      end

      get "/api/runs" do
        json_response(200, { runs: run_manager.list_runs })
      end

      get "/api/runs/:id" do
        run = run_manager.find_run!(params["id"])
        json_response(200, run.detail_hash)
      end

      post "/api/runs/:id/confirm-rules" do
        payload = parse_json_body!
        unless payload.is_a?(Hash) && payload.key?("approved_rule_ids")
          raise ApiError.new("bad_request", "Body must include approved_rule_ids", http_status: 400)
        end

        run = run_manager.confirm_rules!(params["id"], payload["approved_rule_ids"])
        json_response(
          200,
          {
            id: run.id,
            status: "RUNNING",
            approved_rule_ids: payload["approved_rule_ids"]
          }
        )
      end

      post "/api/runs/:id/cancel" do
        run = run_manager.cancel_run!(params["id"])
        json_response(200, { id: run.id, status: run.detail_hash[:status] })
      end

      get "/api/runs/:id/events" do
        run = run_manager.find_run!(params["id"])
        last_event_id = request.env["HTTP_LAST_EVENT_ID"] || params["last_event_id"]

        content_type "text/event-stream", charset: "utf-8"
        headers(
          "Cache-Control" => "no-cache",
          "Connection" => "keep-alive",
          "X-Accel-Buffering" => "no"
        )

        snapshot, queue = run.subscribe(last_event_id: last_event_id)

        stream do |out|
          begin
            snapshot.each { |ev| write_sse_event(out, ev) }

            if queue
              loop do
                ev = queue.pop(timeout: SSE_KEEPALIVE_SECONDS)
                if ev.nil?
                  out << ": keepalive\n\n"
                  break if out.closed?
                elsif ev == :__close__
                  break
                else
                  write_sse_event(out, ev)
                end
              end
            end
          rescue IOError, Errno::EPIPE
            # Client disconnected cleanly.
          ensure
            run.unsubscribe(queue)
          end
        end
      end

      get "/api/runs/:id/report" do
        run = run_manager.find_run!(params["id"])
        report_path = run.report_path
        unless report_path && File.file?(report_path)
          raise ApiError.new("bad_request", "MIGRATION_REPORT.md is not available for this run", http_status: 404)
        end

        content_type "text/markdown", charset: "utf-8"
        headers "Content-Disposition" => 'inline; filename="MIGRATION_REPORT.md"'
        File.read(report_path)
      end

      get "/api/runs/:id/patch" do
        run = run_manager.find_run!(params["id"])
        patch_path = run.patch_path
        unless patch_path && File.file?(patch_path)
          raise ApiError.new("patch_not_available", "No migration.patch is available for this run", http_status: 404)
        end

        content_type "text/plain", charset: "utf-8"
        headers "Content-Disposition" => 'attachment; filename="migration.patch"'
        File.read(patch_path)
      end

      get "/*" do
        path_info = request.path_info.to_s
        if path_info.start_with?("/api/") || path_info == "/api"
          halt_json(404, "not_found", "Unknown API endpoint: #{path_info}")
        end

        if settings.serve_static?
          served = serve_static_asset(path_info)
          return served if served
        end

        halt_json(404, "not_found", "Not found")
      end

      not_found do
        halt_json(404, "not_found", "Not found")
      end

      error ApiError do
        err = env["sinatra.error"]
        halt_json(err.http_status, err.code, err.message)
      end

      error do
        err = env["sinatra.error"]
        halt_json(500, "internal_error", err&.message || "Internal server error")
      end

      helpers do
        def run_manager
          val = settings.run_manager
          val.respond_to?(:call) ? val.call : val
        end

        def health_checker
          val = settings.health_checker
          val.respond_to?(:call) ? val.call : val
        end

        def configured_allowed_hosts
          Array(settings.allowed_hosts)
            .map { |entry| entry.to_s.strip.downcase.sub(%r{\Ahttps?://}, "").split(":").first }
            .compact
            .reject(&:empty?)
        end

        def extract_hostname(host_value)
          raw = host_value.to_s.strip.downcase
          return "" if raw.empty?

          raw.split(",").first.to_s.strip.split(":").first.to_s
        end

        def validate_host_header!
          port = settings.server_port.to_i
          host = request.env["HTTP_HOST"].to_s.strip.downcase
          forwarded = request.env["HTTP_X_FORWARDED_HOST"].to_s.strip
          extra_hosts = configured_allowed_hosts

          if extra_hosts.empty?
            allowed = ["127.0.0.1:#{port}", "localhost:#{port}"]
            return if forwarded.empty? && allowed.include?(host)

            halt_json(
              403,
              "forbidden_host",
              "Rejected Host header #{host.inspect}; expected 127.0.0.1:#{port} or localhost:#{port}"
            )
          end

          permitted = extra_hosts + %w[127.0.0.1 localhost]
          host_name = extract_hostname(host)
          forwarded_ok = forwarded.empty? || permitted.include?(extract_hostname(forwarded))
          return if forwarded_ok && permitted.include?(host_name)

          halt_json(
            403,
            "forbidden_host",
            "Rejected Host header #{host.inspect}; not in allowed_hosts"
          )
        end

        def validate_origin_header!
          origin = request.env["HTTP_ORIGIN"]
          return if origin.nil? || origin.empty?

          port = settings.server_port.to_i
          extra_hosts = configured_allowed_hosts

          if extra_hosts.empty?
            allowed = ["http://127.0.0.1:#{port}", "http://localhost:#{port}"]
            return if allowed.include?(origin.strip.downcase)

            halt_json(
              403,
              "forbidden_origin",
              "Rejected Origin header #{origin.inspect}; expected http://127.0.0.1:#{port} or http://localhost:#{port}"
            )
          end

          uri = URI.parse(origin.strip)
          permitted = extra_hosts + %w[127.0.0.1 localhost]
          if %w[http https].include?(uri.scheme) && uri.host && permitted.include?(uri.host.downcase)
            return
          end

          halt_json(
            403,
            "forbidden_origin",
            "Rejected Origin header #{origin.inspect}; not in allowed_hosts"
          )
        rescue URI::InvalidURIError
          halt_json(403, "forbidden_origin", "Rejected invalid Origin header #{origin.inspect}")
        end

        def validate_post_content_type!
          media_type = request.media_type.to_s.downcase
          return if media_type == "application/json"

          halt_json(
            415,
            "unsupported_media_type",
            "Content-Type must be application/json (got #{request.content_type.inspect})"
          )
        end

        def parse_json_body!
          raw = request.body.read.to_s
          raise ApiError.new("bad_request", "Request body must not be empty", http_status: 400) if raw.strip.empty?

          JSON.parse(raw)
        rescue JSON::ParserError => e
          raise ApiError.new("bad_request", "Invalid JSON body: #{e.message}", http_status: 400)
        end

        def json_response(status_code, payload)
          status status_code
          content_type :json, charset: "utf-8"
          JSON.generate(payload)
        end

        def halt_json(status_code, code, message)
          content_type :json, charset: "utf-8"
          halt status_code, JSON.generate({ error: code, message: message })
        end

        def write_sse_event(out, event)
          out << "id: #{event[:id]}\n"
          out << "event: #{event[:type]}\n"
          out << "data: #{JSON.generate(event)}\n\n"
        end

        def serve_static_asset(path_info)
          dist = settings.dist_dir
          return nil unless dist && Dir.exist?(dist)

          real_dist = File.realpath(dist)
          rel = path_info.sub(%r{\A/+}, "")
          rel = "index.html" if rel.empty?

          candidate = File.expand_path(rel, real_dist)
          if File.file?(candidate) && File.realpath(candidate).start_with?("#{real_dist}/")
            send_file(candidate)
            return body
          end

          index_file = File.join(real_dist, "index.html")
          if File.file?(index_file)
            send_file(index_file)
            return body
          end

          nil
        end
      end
    end
  end
end
