#!/usr/bin/env ruby -rbundler/setup
# frozen_string_literal: true

require "minitest/autorun"
require "minitest/mock"
require "async/http/protocol"
require "tmpdir"

require_relative "app"
require_relative "../runtime/commands"

class Mayu::Server::AppTest < Minitest::Test
  class Page < Mayu::Component::Base
  end

  class Handler < Mayu::Route
    def GET(request)
      [
        200,
        {"content-type" => "application/json"},
        request.query.fetch("format")
      ]
    end

    def PUT(request)
      [202, {}, request.params.fetch(:id)]
    end

    def POST(_request)
      [303, {"location" => "/", "set-cookie" => ["identity=alice; Path=/", "transaction=; Max-Age=0; Path=/"]}, ""]
    end
  end

  class ErroringHandler < Mayu::Route
    def GET(_request) = raise "handler boom"
  end

  MatchedRoute = Data.define(:page_module_id)
  Match = Data.define(:page, :handler, :params) do
    def route = MatchedRoute.new(page && "app:/pages/+page.haml")
  end
  # A page whose module raises when it is loaded.
  FailingPageMatch = Data.define do
    def route = MatchedRoute.new("app:/pages/+page.haml")
    def page = raise("could not connect to the database")
    def handler = nil
    def params = {}
  end
  Environment = Data.define(:module_provider)
  Provider =
    Data.define(:exports_module) do
      def entry(name) = name

      def exports(entry)
        raise KeyError unless entry == "virtual:router"

        exports_module
      end
    end

  class RewritingProvider
    attr_reader :rewritten_error

    def initialize(exports_module)
      @exports_module = exports_module
    end

    def entry(name) = name

    def exports(entry)
      raise KeyError unless entry == "virtual:router"

      @exports_module
    end

    def rewrite_exception(error)
      @rewritten_error = error
      error.set_backtrace(["app:/pages/api/+route.rb:3"])
    end
  end
  Request =
    Data.define(:method, :path, :headers, :body) do
      def read = body

      def version = "HTTP/1.1"

      def scheme = "https"
      def authority = "app.example"
    end

  class StreamSession
    DomIdTree = Data.define(:value) { def to_msgpack(packer) = packer.write(value) }

    attr_reader :id, :dom_id_tree

    def startup_commands = []

    def initialize
      @id = "test-session"
      @dom_id_tree = DomIdTree.new([])
      @started = Async::Promise.new
      @stopped = Async::Promise.new
    end

    def running? = false
    def transferring? = false
    def batch_seq = 0

    def listener_commands
      [Mayu::Runtime::Commands::SetListener["button", "click", "listener"]]
    end

    def initialize_batch
      Mayu::Runtime::Batch[
        [Mayu::Runtime::Commands::Initialize[dom_id_tree], *listener_commands]
      ]
    end

    def stamp_batch(batch)
      Mayu::Session::SentBatch[
        1,
        Mayu::Server::EventStream.pack_batch(batch, 1),
        batch.commands.size
      ]
    end

    def start
      @started.resolve(true)
    end

    def wait
      @stopped.wait
    end

    def wait_until_started
      @started.wait
    end

    def stop
      @stopped.resolve(true) unless @stopped.resolved?
    end

    def dequeue_batch
      Async::Promise.new.wait
    end
  end

  def test_html_page_requests_do_not_dispatch_the_handler
    response = dispatch("GET", "/api/42", {"accept" => "text/html"})

    assert_nil(response)
  end

  def test_non_html_requests_dispatch_the_handler_with_route_data
    response =
      dispatch("GET", "/api/42?format=json", {"accept" => "application/json"})

    assert_equal(200, response.status)
    assert_equal("json", response.body.read)
    assert_equal(["accept"], response.headers.to_h.fetch("vary"))
  end

  def test_mutating_requests_dispatch_the_handler_even_when_html_is_accepted
    response = dispatch("PUT", "/api/42", {"accept" => "text/html"})

    assert_equal(202, response.status)
    assert_equal("42", response.body.read)
  end

  def test_html_post_requests_keep_the_live_page_path
    response = dispatch("POST", "/api/42", {"accept" => "text/html"})

    assert_nil(response)
  end

  def test_pages_redirect_to_the_path_without_a_trailing_slash
    {
      "/docs/" => "/docs",
      "/docs/?a=1&b=/" => "/docs?a=1&b=/",
      "/docs/state//" => "/docs/state",
      "//evil.example/" => "/evil.example",
      "//" => "/"
    }.each do |path, location|
      %w[GET HEAD].each do |method|
        response = dispatch_to(Match.new(Page, nil, {}), method, path)

        assert_equal(308, response.status, path)
        assert_equal(location, response.headers["location"], path)
      end
    end
  end

  def test_only_pages_with_a_trailing_slash_redirect
    page = Match.new(Page, nil, {})
    app = Mayu::Server::App.allocate
    redirect = ->(match, path) do
      app.instance_variable_set(:@environment, Environment.new(provider_for(match)))
      app.send(:trailing_slash_redirect, Request.new("GET", path, {}, ""))
    end

    assert_nil(redirect.call(page, "/"))
    assert_nil(redirect.call(page, "/?a=/"))
    assert_nil(redirect.call(page, "/docs"))
    assert_nil(redirect.call(nil, "/missing/"))
    assert_equal(
      200,
      dispatch_to(Match.new(nil, Handler, {}), "GET", "/api/?format=json").status
    )
  end

  def test_unsupported_handler_methods_return_405
    response = dispatch("DELETE", "/api/42", {"accept" => "application/json"})

    assert_equal(405, response.status)
    assert_equal(%w[GET POST PUT], response.headers.to_h.fetch("allow"))
  end

  def test_handler_cookie_arrays_become_separate_header_fields
    response = dispatch("POST", "/api/42", {"accept" => "application/json"})

    assert_equal(303, response.status)
    assert_equal("/", response.headers["location"])
    assert_equal(
      [["set-cookie", "identity=alice; Path=/"], ["set-cookie", "transaction=; Max-Age=0; Path=/"]],
      response.headers.to_a.select { |field| field.first == "set-cookie" }
    )
  end

  def test_route_handler_errors_are_rewritten_before_the_server_logs_them
    router = Module.new
    router.define_singleton_method(:match) do |_path|
      Match.new(nil, ErroringHandler, {})
    end
    exports = Module.new
    exports.const_set(:Default, router)
    provider = RewritingProvider.new(exports)
    app = Mayu::Server::App.allocate
    app.instance_variable_set(
      :@environment,
      Environment.new(provider)
    )

    response =
      app.dispatch(
        Request.new("GET", "/api", {"accept" => "application/json"}, "")
      )

    assert_equal(500, response.status)
    refute_nil(provider.rewritten_error)
    assert_equal(
      ["app:/pages/api/+route.rb:3"],
      provider.rewritten_error.backtrace
    )
  end

  ErrorConfig = Data.define(:render_exceptions) do
    def server = self
    def render_exceptions? = render_exceptions
    def public_origin = nil
    def trusted_proxies = []
  end
  ErrorEnvironment = Data.define(:module_provider, :config) do
    def prepare_session_for(_) = Mayu::Session::Preparation.new
  end

  # Only reached when the error page itself fails to render.
  def test_a_render_error_that_escapes_the_session_is_an_html_500
    failure =
      Mayu::Runtime::VNodes::VComponent::UnhandledRenderError.new(
        RuntimeError.new("render boom"),
        nil
      )
    failure.error.set_backtrace(["app/pages/+page.haml:3:in 'render'"])
    app = Mayu::Server::App.allocate
    app.instance_variable_set(
      :@environment,
      ErrorEnvironment.new(nil, ErrorConfig.new(true))
    )
    request = Request.new("GET", "/", {"accept" => "text/html"}, "")

    response =
      Mayu::Session.stub(:new, ->(**) { raise failure }) { app.dispatch(request) }

    assert_equal(500, response.status)
    body = response.body.join
    assert_includes(body, "RuntimeError: render boom")
    assert_includes(body, "app/pages/+page.haml:3")

    app.instance_variable_set(
      :@environment,
      ErrorEnvironment.new(nil, ErrorConfig.new(false))
    )
    response =
      Mayu::Session.stub(:new, ->(**) { raise failure }) { app.dispatch(request) }

    assert_equal(500, response.status)
    assert_equal("Internal Server Error", response.body.join)
  end

  class BuildErrorProvider
    def entry(name) = name

    def exports(_entry) = raise(ArgumentError, "Invalid attribute list")

    def build_error_report(error) = "Haml parse error: #{error.message}"
  end

  def test_a_build_error_is_rendered_as_its_report_in_development
    app = Mayu::Server::App.allocate
    app.instance_variable_set(
      :@environment,
      ErrorEnvironment.new(BuildErrorProvider.new, ErrorConfig.new(true))
    )

    response = app.dispatch(Request.new("GET", "/", {"accept" => "text/html"}, ""))

    assert_equal(500, response.status)
    assert_equal("Haml parse error: Invalid attribute list", response.body.join)
  end

  def test_a_build_error_is_a_json_500_for_non_browser_requests
    app = Mayu::Server::App.allocate
    app.instance_variable_set(
      :@environment,
      ErrorEnvironment.new(BuildErrorProvider.new, ErrorConfig.new(true))
    )

    response =
      app.dispatch(Request.new("GET", "/", {"accept" => "application/json"}, ""))

    assert_equal(500, response.status)
    assert_includes(response.body.join, "INTERNAL_SERVER_ERROR")
  end

  def test_a_build_error_is_not_rendered_without_render_exceptions
    app = Mayu::Server::App.allocate
    app.instance_variable_set(
      :@environment,
      ErrorEnvironment.new(BuildErrorProvider.new, ErrorConfig.new(false))
    )

    response = app.dispatch(Request.new("GET", "/", {"accept" => "text/html"}, ""))

    assert_equal(500, response.status)
    refute_includes(response.body.join, "Invalid attribute list")
  end

  PageSession = Data.define(:id, :route_status) do
    def render = "<html></html>"
  end
  PageEnvironment = Data.define(:module_provider, :metrics) do
    def runtime_preload_paths = %w[/.mayu/runtime/main-testhash.js /.mayu/runtime/registry-testhash.js]
    def config = self
    def server = self
    def public_origin = nil
    def trusted_proxies = []
    def prepare_session_for(_) = Mayu::Session::Preparation.new
  end
  PageRequest =
    Data.define(:method, :path, :headers, :body, :version) do
      def scheme = "https"
      def authority = "app.example"
      def read = body
    end

  def test_pages_are_served_to_non_browser_clients_without_storing_the_session
    stored, response = start_page("/page", "*/*")

    assert_equal(200, response.status)
    assert_equal("<html></html>", response.body.join)
    assert_equal("Accept", response.headers.to_a.to_h.fetch("vary"))
    assert_empty(stored)
  end

  def test_browser_navigations_store_the_session
    stored, response = start_page("/page", "text/html,*/*;q=0.8")

    assert_equal(200, response.status)
    assert_equal("Accept", response.headers.to_a.to_h.fetch("vary"))
    assert_equal(["page-session"], stored.map(&:id))
  end

  def test_missing_pages_are_a_plain_404_for_non_browser_clients
    stored, response = start_page("/missing.png", "image/*,*/*;q=0.8")

    assert_equal(404, response.status)
    assert_equal("file not found", response.body.join)
    assert_empty(stored)
  end

  # The session renders the app's error page when the page fails to load, so
  # the request must reach it without loading the page first.
  def test_a_page_that_fails_to_load_still_starts_a_session
    stored, response =
      start_page("/page", "text/html", route_status: 500, match: FailingPageMatch.new)

    assert_equal(500, response.status)
    assert_equal("<html></html>", response.body.join)
    assert_equal(1, stored.size)
  end

  def test_missing_pages_render_the_not_found_page_for_browsers
    _stored, response =
      start_page("/missing", "text/html", route_status: 404)

    assert_equal(404, response.status)
    assert_equal("<html></html>", response.body.join)
  end

  def test_malformed_paths_are_a_400_without_starting_a_session
    router = Module.new
    router.const_set(:MalformedPathError, Class.new(StandardError))
    routed = []
    %i[match not_found error].each do |method|
      router.define_singleton_method(method) do |path|
        routed << [method, path]
        raise router::MalformedPathError, "malformed"
      end
    end
    exports = Module.new
    exports.const_set(:Default, router)

    app = Mayu::Server::App.allocate
    app.instance_variable_set(:@environment, Environment.new(Provider.new(exports)))
    request = Request.new("GET", "/users/%FF", {"accept" => "text/html"}, "")
    response =
      Mayu::Session.stub(:new, ->(**) { flunk "started a session" }) do
        app.dispatch(request)
      end

    assert_equal(400, response.status)
    assert_equal("Bad Request", response.body.join)
    assert_equal([[:match, "/users/%FF"]], routed)
  end

  class RobotsProvider
    def initialize(robots_txt) = @robots_txt = robots_txt

    def entry(name) = name

    def exports(entry)
      raise KeyError unless entry == "robots.txt" && @robots_txt

      exports = Module.new
      exports.const_set(:Default, @robots_txt)
      exports
    end
  end

  def test_serves_robots_txt_from_the_module_provider
    response = robots_txt_response(RobotsProvider.new("User-agent: *\n"))

    assert_equal(200, response.status)
    headers = response.headers.to_a.to_h
    assert_equal("text/plain; charset=utf-8", headers.fetch("content-type"))
    assert_equal(
      Mayu::Server::App::ROBOTS_TXT_CACHE_CONTROL,
      headers.fetch("cache-control")
    )
    assert_equal("User-agent: *\n", response.body.join)
  end

  def test_robots_txt_is_a_404_when_the_app_has_none
    response = robots_txt_response(RobotsProvider.new(nil))

    assert_equal(404, response.status)
    assert_equal("file not found", response.body.join)
  end

  class FaviconProvider
    def initialize(favicon) = @favicon = favicon

    def entry(name) = name

    def exports(entry)
      raise KeyError unless entry == Mayu::Server::App::FAVICON_ENTRY

      exports = Module.new
      exports.const_set(:Default, @favicon)
      exports
    end
  end

  FAVICON = {body: "\x00\x00\x01\x00".b, etag: "abc123"}.freeze

  def test_serves_the_favicon_from_the_module_provider
    response = favicon_response(FaviconProvider.new(FAVICON))

    assert_equal(200, response.status)
    headers = response.headers.to_a.to_h
    assert_equal("image/x-icon", headers.fetch("content-type"))
    assert_equal(
      Mayu::Server::App::FAVICON_CACHE_CONTROL,
      headers.fetch("cache-control")
    )
    assert_equal(%("abc123"), headers.fetch("etag"))
    assert_equal(FAVICON.fetch(:body), response.body.join)
  end

  def test_favicon_is_a_304_when_the_etag_matches
    response =
      favicon_response(
        FaviconProvider.new(FAVICON),
        headers: Protocol::HTTP::Headers[[["if-none-match", %(W/"abc123")]]]
      )

    assert_equal(304, response.status)
    assert_equal(%("abc123"), response.headers.to_a.to_h.fetch("etag"))
    assert_empty(response.body)
  end

  def test_favicon_is_sent_again_when_the_etag_is_stale
    response =
      favicon_response(
        FaviconProvider.new(FAVICON),
        headers: Protocol::HTTP::Headers[[["if-none-match", %("old")]]]
      )

    assert_equal(200, response.status)
  end

  def test_favicon_is_a_404_when_the_app_has_none
    response = favicon_response(FaviconProvider.new(nil))

    assert_equal(404, response.status)
  end

  RuntimeEnvironment = Data.define(:runtime_init_js_path)

  def test_a_page_that_loads_the_runtime_preloads_its_chunks
    _stored, response = start_page("/page", "text/html")

    assert_equal(
      [
        "</.mayu/runtime/main-testhash.js>; rel=modulepreload",
        "</.mayu/runtime/registry-testhash.js>; rel=modulepreload"
      ],
      Array(response.headers["link"])
    )
  end

  def test_a_page_without_the_runtime_has_no_link_header
    _stored, response = start_page("/page", "text/html", version: "HTTP/1.1")

    assert_nil(response.headers["link"])
  end

  def script_response(path, headers: {"accept-encoding" => %w[gzip br]})
    Dir.mktmpdir("mayu-client") do |root|
      File.write(File.join(root, "init-abc123.js"), "export default null\n")
      File.write(File.join(root, "main-def456.js"), "export default null\n")
      app = Mayu::Server::App.allocate
      app.instance_variable_set(:@client_files, Mayu::Server::StaticFiles.new(root))
      app.instance_variable_set(:@environment, RuntimeEnvironment.new(runtime_init_js_path: "/.mayu/runtime/init-abc123.js"))

      app.send(:handle_script, Request.new("GET", path, headers, ""))
    end
  end

  # The initializer reads the session id from its URL's fragment, which a
  # cached module would keep from an earlier page.
  def test_serves_the_client_initializer_uncached
    response = script_response("/.mayu/runtime/init-abc123.js")

    assert_equal(200, response.status)
    headers = response.headers.to_a.to_h
    assert_includes(Array(headers.fetch("content-type")), "text/javascript")
    assert_includes(Array(headers.fetch("cache-control")), "no-store")
    assert_equal("export default null\n", Brotli.inflate(response.body.join))
  end

  def test_serves_a_script_as_it_is_to_a_client_that_does_not_read_brotli
    response = script_response("/.mayu/runtime/main-def456.js", headers: {})

    headers = response.headers.to_a.to_h
    refute(headers.key?("content-encoding"))
    assert_includes(Array(headers.fetch("vary")), "accept-encoding")
    assert_equal("export default null\n", response.body.join)
  end

  def test_serves_other_runtime_scripts_with_immutable_caching
    response = script_response("/.mayu/runtime/main-def456.js")

    headers = response.headers.to_a.to_h
    assert_includes(Array(headers.fetch("cache-control")), Mayu::Server::App::ASSET_CACHE_CONTROL)
  end

  def test_transfer_admission_is_rechecked_after_reading_the_request_body
    app = Mayu::Server::App.allocate
    request = Object.new
    request.define_singleton_method(:read) do
      app.instance_variable_set(:@stopping, true)
      "not decrypted because shutdown started"
    end
    request.define_singleton_method(:headers) { {} }
    response = app.send(:handle_session_transfer, request, "session")
    assert_equal(503, response.status)
    assert_equal(
      {"code" => "SERVER_STOPPING", "message" => "Server is stopping"},
      JSON.parse(response.read)
    )
  end

  def test_a_transfer_that_can_not_be_restored_asks_the_client_to_start_over
    app = Mayu::Server::App.allocate
    environment = Struct.new(:marshaller).new(nil)
    environment.define_singleton_method(:authorize_session!) { |*, **| nil }
    app.instance_variable_set(:@environment, environment)
    sessions = Object.new
    sessions.define_singleton_method(:check_valid!) { |_session_id| nil }
    app.instance_variable_set(:@sessions, sessions)
    app.define_singleton_method(:check_session_origin!) { |*| nil }
    cookies = Object.new
    cookies.define_singleton_method(:get_token_cookie_value) { |_request| "token" }
    app.instance_variable_set(:@cookies, cookies)
    request = Object.new
    request.define_singleton_method(:read) { "state" }
    request.define_singleton_method(:headers) { {} }
    transfer = Object.new
    transfer.define_singleton_method(:authenticate!) { |**| self }
    transfer.define_singleton_method(:validate_metadata!) { nil }
    transfer.define_singleton_method(:info) { Data.define(:origin).new("https://app.test") }
    transfer.define_singleton_method(:resume) { |_environment| raise ArgumentError, "undefined class" }

    response =
      Mayu::Session::TransferState.stub(:decrypt, transfer) do
        app.send(:handle_session_transfer, request, "session")
      end

    assert_equal(422, response.status)
    assert_equal(
      {"code" => "SESSION_RESTORE_FAILED", "message" => "SESSION_RESTORE_FAILED"},
      JSON.parse(response.read)
    )
  end

  def test_a_transfer_from_a_server_with_a_faster_clock_asks_the_client_to_start_over
    app = Mayu::Server::App.allocate
    app.instance_variable_set(:@environment, Struct.new(:marshaller).new(nil))
    request = Object.new
    request.define_singleton_method(:read) { "state" }
    request.define_singleton_method(:headers) { {} }
    decrypt = ->(*) { raise Mayu::EncryptedMarshal::IssuedInTheFutureError }

    response =
      Mayu::Session::TransferState.stub(:decrypt, decrypt) do
        app.send(:handle_session_transfer, request, "session")
      end

    assert_equal(403, response.status)
    assert_equal("SESSION_EXPIRED", JSON.parse(response.read).fetch("code"))
  end

  def session_request(method, headers = {})
    Request.new(method:, path: "/.mayu/session/abc123", headers:, body: nil)
  end

  def test_a_session_request_in_another_version_of_the_protocol_is_refused
    app = Mayu::Server::App.allocate
    environment = Object.new
    environment.define_singleton_method(:wrap_request) { |request, &block| block.call(request) }
    app.instance_variable_set(:@environment, environment)
    app.define_singleton_method(:request_origin_allowed?) { |_request| true }

    [{"mayu-protocol" => ["2"]}, {}].each do |headers|
      %w[GET POST PATCH].each do |method|
        response = app.call(session_request(method, headers))

        assert_equal(400, response.status)
        assert_equal("PROTOCOL_MISMATCH", JSON.parse(response.read).fetch("code"))
      end
    end
  end

  def test_session_events_are_acknowledged_with_an_empty_204
    Async do
      app = Mayu::Server::App.allocate
      session = Object.new
      session.define_singleton_method(:wait) {}
      session.define_singleton_method(:check_valid!) {}
      session.define_singleton_method(:info) { nil }
      session.define_singleton_method(:origin) { "https://app.example" }
      environment = Mayu::Environment.allocate
      environment.instance_variable_set(:@config, Struct.new(:server).new(Mayu::Configuration::ServerConfig.parse({})))
      app.instance_variable_set(:@environment, environment)
      sessions = Object.new
      sessions.define_singleton_method(:authenticate!) { |_id, _token| session }
      app.instance_variable_set(:@sessions, sessions)
      cookies = Object.new
      cookies.define_singleton_method(:get_token_cookie_value) { |_request| "token" }
      cookies.define_singleton_method(:set_token_cookie_header) { |_session| {} }
      app.instance_variable_set(:@cookies, cookies)
      body = Object.new
      body.define_singleton_method(:close) {}
      request = Struct.new(:headers, :body, :scheme, :authority).new({}, body, "https", "app.example")

      response =
        Mayu::Server::EventStream.stub(:each_incoming_message, ->(_request) {}) do
          app.send(:handle_session_event, request, "session")
        end

      assert_equal(204, response.status)
      assert_nil(response.body)
    end.wait
  end

  def test_stopping_a_session_closes_its_patch_stream
    assert_session_stream_closes("deflate-raw")
  end

  def test_stopping_a_session_closes_an_uncompressed_patch_stream
    assert_session_stream_closes(nil)
  end

  private

  def assert_session_stream_closes(encoding)
    Async do |task|
      app = Mayu::Server::App.allocate
      options = encoding ? {} : {"command_stream_compression" => false}
      server = Mayu::Configuration::ServerConfig.parse(options)
      config = Struct.new(:server).new(server)
      app.instance_variable_set(:@environment, Struct.new(:config, :metrics).new(config, nil))
      app.instance_variable_set(:@body_barrier, Async::Barrier.new(parent: task))
      app.instance_variable_set(:@streams, {})
      cookies = Object.new
      cookies.define_singleton_method(:set_token_cookie_header) { |_session| {} }
      app.instance_variable_set(:@cookies, cookies)

      session = StreamSession.new
      request = Struct.new(:headers).new({})
      response = app.send(:run_session_stream, request, session)
      assert_equal(200, response.status)
      headers = response.headers.to_a.to_h
      if encoding
        assert_equal(encoding, headers.fetch(:"content-encoding"))
      else
        refute(headers.key?(:"content-encoding"))
      end

      session.wait_until_started
      session.stop

      chunks = []
      task.with_timeout(0.5) do
        while (chunk = response.body.read)
          chunks << chunk
        end
      end
      refute_empty(chunks)

      payload = chunks.join
      if encoding
        inflater = Zlib::Inflate.new(-Zlib::MAX_WBITS)
        payload = inflater.inflate(payload)
      end
      frames = Mayu::Server::EventStream.command_frames(payload)
      assert_equal(1, frames.size)
      seq, bootstrap = MessagePack.unpack(frames.first)
      assert_equal(1, seq)
      assert_equal(%w[Initialize SetListener], bootstrap.map(&:first))
      refute_includes(bootstrap.map(&:first), "Batch")
    ensure
      inflater&.close
      response&.body&.close
      app&.instance_variable_get(:@body_barrier)&.stop
    end.wait
  end

  def dispatch(method, path, headers)
    app = Mayu::Server::App.allocate
    app.instance_variable_set(
      :@environment,
      Environment.new(provider)
    )
    app.send(:handle_provider_route, Request.new(method, path, headers, ""))
  end

  def start_page(path, accept, route_status: 200, match: Match.new(Page, nil, {}), version: "HTTP/2")
    router = Module.new
    router.define_singleton_method(:match) do |match_path|
      match if match_path == "/page"
    end
    exports = Module.new
    exports.const_set(:Default, router)

    counter = Object.new
    counter.define_singleton_method(:increment) {}
    metrics = Struct.new(:session_starts_total).new(counter)

    stored = []
    sessions = Object.new
    sessions.define_singleton_method(:store) { |session| stored << session }

    cookies = Object.new
    cookies.define_singleton_method(:set_token_cookie_header) { |_session| {} }

    app = Mayu::Server::App.allocate
    app.instance_variable_set(
      :@environment,
      PageEnvironment.new(Provider.new(exports), metrics)
    )
    app.instance_variable_set(:@sessions, sessions)
    app.instance_variable_set(:@cookies, cookies)

    session = PageSession.new("page-session", route_status)
    request = PageRequest.new("GET", path, {"accept" => accept}, "", version)
    response = Mayu::Session.stub(:new, ->(**) { session }) { app.dispatch(request) }

    [stored, response]
  end

  def dispatch_to(match, method, path)
    app = Mayu::Server::App.allocate
    app.instance_variable_set(:@environment, Environment.new(provider_for(match)))
    app.dispatch(Request.new(method, path, {"accept" => "*/*"}, ""))
  end

  def robots_txt_response(provider)
    app = Mayu::Server::App.allocate
    app.instance_variable_set(:@environment, Environment.new(provider))
    app.dispatch(Request.new("GET", "/robots.txt", {}, ""))
  end

  def favicon_response(provider, headers: Protocol::HTTP::Headers.new)
    app = Mayu::Server::App.allocate
    app.instance_variable_set(:@environment, Environment.new(provider))
    app.dispatch(Request.new("GET", "/favicon.ico", headers, ""))
  end

  def provider = provider_for(Match.new(Page, Handler, {"id" => "42"}))

  def provider_for(match)
    router = Module.new
    router.define_singleton_method(:match) { |_path| match }
    exports = Module.new
    exports.const_set(:Default, router)
    Provider.new(exports)
  end
end
