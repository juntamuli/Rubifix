# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "rack/test"
require "tmpdir"
require "spec_helper"
require_relative "../../lib/rubifix/web"

RSpec.describe Rubifix::Web::App, "CSRF protection and cancellation" do
  include Rack::Test::Methods

  let(:default_llm_json) do
    '[{"type":"rename","old_receiver":"HTTP","old_method":"fetch","new_method":"request","replacement_note":null}]'
  end
  let(:fake_llm_client) do
    client = instance_double(Rubifix::LLMClient)
    allow(client).to receive(:complete).and_return(default_llm_json)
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
  let(:confirmation_timeout) { 600 }
  let(:run_manager) do
    Rubifix::Web::RunManager.new(
      health_checker: health_checker,
      llm_client_factory: ->(**_kwargs) { fake_llm_client },
      confirmation_timeout: confirmation_timeout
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
    Dir.mktmpdir("rubifix-csrf-cancel-") do |tmpdir|
      @tmpdir = tmpdir
      @repo_copy = File.join(tmpdir, "demo_repo")
      create_fresh_demo_repo(@repo_copy)
      example.run
    end
  end

  def json_post(path, payload, headers = {})
    env = {
      "CONTENT_TYPE" => "application/json",
      "HTTP_HOST" => "127.0.0.1:4567"
    }.merge(headers)
    post path, JSON.generate(payload), env
  end

  def json_get(path, headers = {})
    get path, {}, { "HTTP_HOST" => "127.0.0.1:4567" }.merge(headers)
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

  describe "CSRF / Origin / Content-Type enforcement" do
    it "rejects wrong Origin on POST /api/runs with 403 forbidden_origin and starts no run" do
      json_post(
        "/api/runs",
        { repo: @repo_copy, changelog_text: "HTTP.fetch renamed", trust_repo_code: true },
        "HTTP_ORIGIN" => "https://evil.example.com"
      )

      expect(last_response.status).to eq(403)
      expect(json_body["error"]).to eq("forbidden_origin")
      expect(last_response.headers.keys.grep(/\AAccess-Control-/i)).to be_empty

      json_get "/api/runs"
      expect(json_body["runs"]).to eq([])
    end

    it "rejects text/plain body on POST /api/runs with 415 unsupported_media_type and starts no run" do
      post(
        "/api/runs",
        '{"repo":"/tmp/nope","changelog_text":"x","trust_repo_code":true}',
        { "CONTENT_TYPE" => "text/plain", "HTTP_HOST" => "127.0.0.1:4567" }
      )

      expect(last_response.status).to eq(415)
      expect(json_body["error"]).to eq("unsupported_media_type")

      json_get "/api/runs"
      expect(json_body["runs"]).to eq([])
    end

    it "rejects POST cancel without application/json Content-Type" do
      post "/api/runs/abc/cancel", "", { "CONTENT_TYPE" => "text/plain", "HTTP_HOST" => "127.0.0.1:4567" }
      expect(last_response.status).to eq(415)
      expect(json_body["error"]).to eq("unsupported_media_type")
    end

    it "allows correct Origin (http://127.0.0.1:4567) with application/json" do
      json_post(
        "/api/runs",
        { repo: @repo_copy, changelog_text: "HTTP.fetch renamed to HTTP.request", trust_repo_code: true },
        "HTTP_ORIGIN" => "http://127.0.0.1:4567"
      )
      expect(last_response.status).to eq(201)
      expect(last_response.headers.keys.grep(/\AAccess-Control-/i)).to be_empty
      run_id = json_body["id"]

      wait_until do
        json_get "/api/runs/#{run_id}"
        json_body["status"] == "AWAITING CONFIRMATION"
      end
      json_post "/api/runs/#{run_id}/cancel", {}
      expect(last_response.status).to eq(200)
    end

    it "allows configured allowed_hosts for reverse-proxied deployments while still blocking unknown hosts and origins" do
      app.set :allowed_hosts, ["rubifix.onrender.com"]

      get "/api/health", {}, {
        "HTTP_HOST" => "rubifix.onrender.com",
        "HTTP_X_FORWARDED_HOST" => "rubifix.onrender.com"
      }
      expect(last_response.status).to eq(200)

      get "/api/health", {}, {
        "HTTP_HOST" => "evil.example.com"
      }
      expect(last_response.status).to eq(403)
      expect(json_body["error"]).to eq("forbidden_host")

      post(
        "/api/runs",
        JSON.generate({ repo: @repo_copy, changelog_text: "HTTP.fetch renamed", trust_repo_code: true }),
        {
          "CONTENT_TYPE" => "application/json",
          "HTTP_HOST" => "rubifix.onrender.com",
          "HTTP_ORIGIN" => "https://evil.example.com"
        }
      )
      expect(last_response.status).to eq(403)
      expect(json_body["error"]).to eq("forbidden_origin")

      post(
        "/api/runs",
        JSON.generate({ repo: @repo_copy, changelog_text: "HTTP.fetch renamed to HTTP.request", trust_repo_code: true }),
        {
          "CONTENT_TYPE" => "application/json",
          "HTTP_HOST" => "rubifix.onrender.com",
          "HTTP_ORIGIN" => "https://rubifix.onrender.com"
        }
      )
      expect(last_response.status).to eq(201)
      run_id = json_body["id"]

      wait_until do
        get "/api/runs/#{run_id}", {}, { "HTTP_HOST" => "rubifix.onrender.com" }
        json_body["status"] == "AWAITING CONFIRMATION"
      end
      post "/api/runs/#{run_id}/cancel", "{}", {
        "CONTENT_TYPE" => "application/json",
        "HTTP_HOST" => "rubifix.onrender.com",
        "HTTP_ORIGIN" => "https://rubifix.onrender.com"
      }
      expect(last_response.status).to eq(200)
    end
  end

  describe "run cancellation and confirmation timeout" do
    it "cancels an AWAITING CONFIRMATION run, releases the lock, leaves no branches/worktrees, and rejects re-cancel with 409" do
      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(201)
      run_id = json_body["id"]

      wait_until do
        json_get "/api/runs/#{run_id}"
        json_body["status"] == "AWAITING CONFIRMATION"
      end

      json_post "/api/runs/#{run_id}/cancel", {}
      expect(last_response.status).to eq(200)
      expect(json_body["status"]).to eq("CANCELLED")

      branches, = Open3.capture3("git", "branch", "--list", "rubifix/*", chdir: @repo_copy)
      expect(branches.strip).to eq("")
      worktrees, = Open3.capture3("git", "worktree", "list", chdir: @repo_copy)
      expect(worktrees.lines.size).to eq(1)

      # Cancelling a finished run returns 409 / bad_request
      json_post "/api/runs/#{run_id}/cancel", {}
      expect(last_response.status).to eq(409)
      expect(json_body["error"]).to eq("bad_request")

      # Lock is released so next POST succeeds
      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(201)
      second_id = json_body["id"]
      wait_until do
        json_get "/api/runs/#{second_id}"
        json_body["status"] == "AWAITING CONFIRMATION"
      end
      json_post "/api/runs/#{second_id}/cancel", {}
      expect(last_response.status).to eq(200)
    end

    it "cancels a RUNNING run mid-test, cleans up worktree and rubifix/* branch, and releases the lock" do
      slow_spec_path = File.join(@repo_copy, "spec", "slow_spec.rb")
      File.write(slow_spec_path, <<~RUBY)
        # frozen_string_literal: true
        RSpec.describe "Slow test" do
          it "sleeps long enough for cancel" do
            sleep 5
            expect(1).to eq(1)
          end
        end
      RUBY
      Open3.capture3("git", "add", "spec/slow_spec.rb", chdir: @repo_copy)
      Open3.capture3("git", "commit", "-m", "Add slow spec", chdir: @repo_copy)

      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(201)
      run_id = json_body["id"]

      awaiting = wait_until do
        json_get "/api/runs/#{run_id}"
        json_body if json_body["status"] == "AWAITING CONFIRMATION"
      end

      json_post "/api/runs/#{run_id}/confirm-rules", {
        approved_rule_ids: awaiting["rules"].map { |r| r["id"] }
      }
      expect(last_response.status).to eq(200)

      wait_until do
        json_get "/api/runs/#{run_id}"
        %w[baseline apply test].include?(json_body["phase"])
      end

      json_post "/api/runs/#{run_id}/cancel", {}
      expect(last_response.status).to eq(200)
      expect(json_body["status"]).to eq("CANCELLED")

      branches, = Open3.capture3("git", "branch", "--list", "rubifix/*", chdir: @repo_copy)
      expect(branches.strip).to eq("")
      worktrees, = Open3.capture3("git", "worktree", "list", chdir: @repo_copy)
      expect(worktrees.lines.size).to eq(1)

      # Next POST succeeds immediately
      json_post "/api/runs", {
        repo: @repo_copy,
        changelog_text: "HTTP.fetch renamed to HTTP.request",
        trust_repo_code: true
      }
      expect(last_response.status).to eq(201)
      next_id = json_body["id"]
      wait_until do
        json_get "/api/runs/#{next_id}"
        json_body["status"] == "AWAITING CONFIRMATION"
      end
      json_post "/api/runs/#{next_id}/cancel", {}
    end

    context "when confirmation times out" do
      let(:confirmation_timeout) { 0.2 }

      it "auto-cancels with CANCELLED and releases the lock" do
        json_post "/api/runs", {
          repo: @repo_copy,
          changelog_text: "HTTP.fetch renamed to HTTP.request",
          trust_repo_code: true
        }
        expect(last_response.status).to eq(201)
        run_id = json_body["id"]

        cancelled = wait_until do
          json_get "/api/runs/#{run_id}"
          json_body if json_body["status"] == "CANCELLED"
        end
        expect(cancelled["warnings"].join(" ")).to include("timed out")

        json_post "/api/runs", {
          repo: @repo_copy,
          changelog_text: "HTTP.fetch renamed to HTTP.request",
          trust_repo_code: true
        }
        expect(last_response.status).to eq(201)
        second_id = json_body["id"]
        wait_until do
          json_get "/api/runs/#{second_id}"
          json_body["status"] == "CANCELLED"
        end
      end
    end
  end
end
