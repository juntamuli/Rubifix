# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "rack/test"
require "tmpdir"
require "spec_helper"
require_relative "../../lib/rubifix/web"

RSpec.describe Rubifix::Web::App do
  include Rack::Test::Methods

  let(:default_llm_json) do
    '[{"type":"rename","old_receiver":"HTTP","old_method":"fetch","new_method":"request","replacement_note":null}]'
  end
  let(:llm_response) { default_llm_json }
  let(:fake_llm_client) do
    client = instance_double(Rubifix::LLMClient)
    allow(client).to receive(:complete) { llm_response }
    client
  end
  let(:health_checker) do
    checker = instance_double(Rubifix::Web::HealthChecker)
    allow(checker).to receive(:check).and_return(
      {
        server: "ok",
        provider: "ollama",
        base_url: "http://localhost:11434",
        provider_reachable: true,
        model: "qwen2.5-coder:7b",
        model_installed: true,
        available_models: ["qwen2.5-coder:7b"],
        error: nil
      }
    )
    allow(checker).to receive(:ensure_ready!).and_return(true)
    checker
  end
  let(:run_manager) do
    Rubifix::Web::RunManager.new(
      health_checker: health_checker,
      llm_client_factory: ->(**_kwargs) { fake_llm_client }
    )
  end

  def app
    @app ||= begin
      klass = Class.new(described_class)
      klass.set :server_port, 4567
      klass.set :serve_static, false
      klass.set :run_manager, run_manager
      klass.set :health_checker, health_checker
      klass
    end
  end

  around do |example|
    Dir.mktmpdir("rubifix-web-api-") do |tmpdir|
      @tmpdir = tmpdir
      @repo_copy = File.join(tmpdir, "demo_repo")
      create_fresh_demo_repo(@repo_copy)
      example.run
    end
  end

  def json_post(path, payload, host: "127.0.0.1:4567")
    post path, JSON.generate(payload), { "CONTENT_TYPE" => "application/json", "HTTP_HOST" => host }
  end

  def json_get(path, host: "127.0.0.1:4567")
    get path, {}, { "HTTP_HOST" => host }
  end

  def json_body
    JSON.parse(last_response.body)
  end

  def wait_until(timeout: 20)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    loop do
      result = yield
      return result if result
      raise "Timed out waiting for condition" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.05
    end
  end

  def parse_sse(raw)
    raw.split("\n\n").filter_map do |block|
      next if block.strip.empty? || block.start_with?(":")

      event_name = nil
      data_line = nil
      block.each_line do |line|
        line = line.chomp
        if line.start_with?("event: ")
          event_name = line.delete_prefix("event: ")
        elsif line.start_with?("data: ")
          data_line = line.delete_prefix("data: ")
        end
      end
      next unless data_line

      { event: event_name, payload: JSON.parse(data_line) }
    end
  end

  describe "Host header and CORS safety" do
    it "accepts 127.0.0.1:4567 and localhost:4567 without wildcard CORS" do
      json_get "/api/health", host: "127.0.0.1:4567"
      expect(last_response.status).to eq(200)
      expect(last_response.headers["Access-Control-Allow-Origin"]).to be_nil

      json_get "/api/health", host: "localhost:4567"
      expect(last_response.status).to eq(200)
      expect(json_body["server"]).to eq("ok")
    end

    it "rejects disallowed Host headers" do
      ["evil.com:4567", "127.0.0.1:9999", "127.0.0.1", "example.org"].each do |bad_host|
        json_get "/api/health", host: bad_host
        expect(last_response.status).to eq(403)
        expect(json_body["error"]).to eq("forbidden_host")
      end
    end
  end

  describe "request validation and error codes" do
    it "rejects missing or false trust_repo_code" do
      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        provider: "ollama",
        model: "qwen2.5-coder:7b",
        dry_run: false,
        trust_repo_code: false
      }
      expect(last_response.status).to eq(400)
      expect(json_body["error"]).to eq("bad_request")
    end

    it "rejects path traversal and symlink escape" do
      json_post "/api/runs", {
        repo: File.join(@repo_copy, "..", "demo_repo"),
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(400)
      expect(json_body["error"]).to eq("bad_request")

      symlink_repo = File.join(@tmpdir, "escape_link")
      File.symlink(@repo_copy, symlink_repo)
      json_post "/api/runs", {
        repo: symlink_repo,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(400)
      expect(json_body["error"]).to eq("bad_request")
    end

    it "rejects non-https git URLs" do
      ["http://github.com/a/b.git", "git://github.com/a/b.git", "git@github.com:a/b.git", "file:///tmp/repo"].each do |url|
        json_post "/api/runs", {
          repo: url,
          changelog_text: "HTTP.fetch renamed to HTTP.request",
          trust_repo_code: true
        }
        expect(last_response.status).to eq(400)
        expect(json_body["error"]).to eq("bad_request")
      end
    end

    it "rejects dirty working trees with dirty_tree" do
      File.write(File.join(@repo_copy, "lib", "http_client.rb"), "# dirty\n")
      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        trust_repo_code: true,
        allow_dirty: false
      }
      expect(last_response.status).to eq(422)
      expect(json_body["error"]).to eq("dirty_tree")
    end

    it "returns run_not_found for unknown run IDs" do
      json_get "/api/runs/does-not-exist"
      expect(last_response.status).to eq(404)
      expect(json_body["error"]).to eq("run_not_found")
    end

    it "surfaces provider_unreachable and model_not_found errors" do
      allow(health_checker).to receive(:ensure_ready!).and_raise(
        Rubifix::Web::ApiError.new("provider_unreachable", "Ollama down", http_status: 503)
      )
      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(503)
      expect(json_body["error"]).to eq("provider_unreachable")

      allow(health_checker).to receive(:ensure_ready!).and_raise(
        Rubifix::Web::ApiError.new("model_not_found", "Missing model", http_status: 422)
      )
      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(422)
      expect(json_body["error"]).to eq("model_not_found")
    end
  end

  describe "end-to-end runs via API" do
    it "pauses for confirm-rules, rejects concurrent run with 409, resumes to SUCCESS, streams ordered SSE, and serves report + patch" do
      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        provider: "ollama",
        model: "qwen2.5-coder:7b",
        dry_run: false,
        trust_repo_code: true
      }
      expect(last_response.status).to eq(201)
      run_id = json_body["id"]
      expect(run_id).to be_a(String)

      awaiting = wait_until do
        json_get "/api/runs/#{run_id}"
        body = json_body
        body if body["status"] == "AWAITING CONFIRMATION"
      end
      expect(awaiting["rules"].size).to eq(1)
      rule_id = awaiting["rules"].first["id"]

      # Concurrent run returns 409 run_in_progress
      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(409)
      expect(json_body["error"]).to eq("run_in_progress")

      # Confirm rules resumes pipeline
      json_post "/api/runs/#{run_id}/confirm-rules", { approved_rule_ids: [rule_id] }
      expect(last_response.status).to eq(200)
      expect(json_body["status"]).to eq("RUNNING")

      finished = wait_until do
        json_get "/api/runs/#{run_id}"
        body = json_body
        body if body["status"] == "SUCCESS"
      end

      expect(finished["findings_summary"]["applied_edits"].size).to eq(2)
      expect(finished["findings_summary"]["review_items"].size).to eq(2)
      expect(finished["result_paths"]["report_available"]).to be(true)
      expect(finished["result_paths"]["patch_available"]).to be(true)

      # GET /api/runs lists the session run
      json_get "/api/runs"
      expect(last_response.status).to eq(200)
      expect(json_body["runs"].map { |r| r["id"] }).to include(run_id)

      # SSE events in order and terminated with run_finished
      json_get "/api/runs/#{run_id}/events"
      expect(last_response.status).to eq(200)
      expect(last_response.headers["Content-Type"]).to include("text/event-stream")
      sse_events = parse_sse(last_response.body)
      event_names = sse_events.map { |e| e[:event] }
      expect(event_names).to eq(
        %w[
          changelog_started
          changelog_parsed
          confirmation_required
          rules_confirmed
          scan_started
          scan_finished
          baseline_started
          baseline_finished
          attempt_started
          patch_applied
          tests_started
          tests_finished
          attempt_finished
          report_written
          run_finished
        ]
      )

      # Report and patch downloads
      json_get "/api/runs/#{run_id}/report"
      expect(last_response.status).to eq(200)
      expect(last_response.headers["Content-Type"]).to include("text/markdown")
      expect(last_response.body).to include("**SUCCESS**")

      json_get "/api/runs/#{run_id}/patch"
      expect(last_response.status).to eq(200)
      expect(last_response.body).to include("+    HTTP.request(url)")
    end

    it "returns 404 patch_not_available on FAILED run while still serving the report" do
      http_client_path = File.join(@repo_copy, "lib", "http.rb")
      broken_source = File.read(http_client_path).sub(
        "def self.request(url)",
        "def self.request(url)\n    raise 'broken request'\n  end\n\n  def self.unused_request(url)"
      )
      File.write(http_client_path, broken_source)
      Open3.capture3("git", "add", "lib/http.rb", chdir: @repo_copy)
      Open3.capture3("git", "commit", "-m", "Break HTTP.request", chdir: @repo_copy)

      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(201)
      run_id = json_body["id"]

      awaiting = wait_until do
        json_get "/api/runs/#{run_id}"
        body = json_body
        body if body["status"] == "AWAITING CONFIRMATION"
      end

      json_post "/api/runs/#{run_id}/confirm-rules", {
        approved_rule_ids: awaiting["rules"].map { |r| r["id"] }
      }
      expect(last_response.status).to eq(200)

      finished = wait_until do
        json_get "/api/runs/#{run_id}"
        body = json_body
        body if body["status"] == "FAILED"
      end

      expect(finished["result_paths"]["patch_available"]).to be(false)
      expect(finished["result_paths"]["report_available"]).to be(true)

      json_get "/api/runs/#{run_id}/patch"
      expect(last_response.status).to eq(404)
      expect(json_body["error"]).to eq("patch_not_available")

      json_get "/api/runs/#{run_id}/report"
      expect(last_response.status).to eq(200)
      expect(last_response.body).to include("**FAILED**")
    end

    it "surfaces the zero-rule parser warning on a garbled changelog" do
      allow(fake_llm_client).to receive(:complete).and_return("[]")

      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "asdf qwer totally garbled changelog text",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(201)
      run_id = json_body["id"]

      finished = wait_until do
        json_get "/api/runs/#{run_id}"
        body = json_body
        body if body["status"] == "NO CHANGES NEEDED"
      end

      expect(finished["warnings"]).to include(
        "Non-empty changelog yielded zero rules and zero unsupported changes; verify changelog manually."
      )

      json_get "/api/runs/#{run_id}/events"
      events = parse_sse(last_response.body)
      expect(events.map { |e| e[:event] }).to include("warning")
    end

    it "surfaces unsupported entries and returns NEEDS REVIEW for unsupported-only changelogs" do
      allow(fake_llm_client).to receive(:complete).and_return(
        '[{"type":"signature_change","old_receiver":"HTTP","old_method":"timeout","new_method":null,"replacement_note":"Pass timeout keyword"}]'
      )

      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.timeout now requires timeout: keyword",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(201)
      run_id = json_body["id"]

      finished = wait_until do
        json_get "/api/runs/#{run_id}"
        body = json_body
        body if body["status"] == "NEEDS REVIEW"
      end

      expect(finished["rules"]).to eq([])
      expect(finished["unsupported"].size).to eq(1)
      expect(finished["unsupported"].first["label"]).to eq("unsupported, manual")
    end
  end
end
