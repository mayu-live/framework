# frozen_string_literal: true

#
# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require_relative "request_refinements"
require_relative "cookies"
require_relative "event_stream"
require_relative "static_files"

require_relative "../environment"
require_relative "../request_origin"
require_relative "../runtime/engine"
require_relative "../session"
require_relative "../session/store"
require_relative "../klenod"

module Mayu
  class Server
    class App
      using RequestRefinements

      REQUEST_ORIGIN_REJECTED = "REQUEST_ORIGIN_REJECTED"
      APPLICATION_SESSION_REJECTED = "APPLICATION_SESSION_REJECTED"

      ASSET_CACHE_CONTROL = [
        "public",
        "max-age=#{7 * 24 * 60 * 60}",
        "immutable"
      ].join(", ").freeze

      ROBOTS_TXT_ENTRY = "robots.txt"
      ROBOTS_TXT_CACHE_CONTROL = "public, max-age=#{60 * 60}"

      FAVICON_ENTRY = "virtual:mayu/favicon"
      FAVICON_CACHE_CONTROL = "public, max-age=#{60 * 60}"

      def initialize(environment)
        @environment = environment
        @stopping = false
        @sessions = Session::Store.new(metrics: @environment.metrics)
        @body_barrier = Async::Barrier.new(parent: Async::Task.current)
        @streams = {}
        @cookies = Cookies.new
        @client_files = StaticFiles.new(@environment.client_path)
        @sessions.start_cleanup_task(
          environment.config.server.session_timeout_seconds
        )
      end

      LAST_BATCH_HEADER = "mayu-last-batch"
      # The version of the wire protocol, which the runtime names in every
      # session request. client/protocol.json has the number.
      PROTOCOL_HEADER = "mayu-protocol"
      PROTOCOL_VERSION = "3"
      MAX_TAKEOVER_ATTEMPTS = 20

      # An open command stream and the task that feeds it.
      Stream = Struct.new(:body, :batch_task, :session)

      SESSION_PATH_RE = %r{\A/.mayu/session/(?<session_id>[[:alnum:]]+)\z}

      def call(request)
        @environment.wrap_request(request) { dispatch(it) }
      end

      def dispatch(request)
        return stopping_response(request) if @stopping

        if protected_request?(request) && !request_origin_allowed?(request)
          return error_response(403, REQUEST_ORIGIN_REJECTED, **{"cache-control" => "no-store"})
        end

        case request
        in {path: "/favicon.ico", method: "GET" | "HEAD"}
          handle_favicon(request)
        in {path: "/robots.txt", method: "GET" | "HEAD"}
          handle_robots_txt(request)
        in {path: "/.mayu", method: "OPTIONS"}
          handle_options(request)
        in path: %r{\A/.mayu/runtime/.+\.js(\.map)?}
          handle_script(request)
        in {path: %r{\A/\.mayu/assets/(.+)\z}, method: "GET"}
          handle_asset(request)
        in {path: SESSION_PATH_RE} unless speaks_protocol?(request)
          protocol_mismatch_response(request)
        in {method: "GET", path: SESSION_PATH_RE}
          handle_session_resume(request, $~[:session_id])
        in {method: "POST", path: SESSION_PATH_RE}
          handle_session_transfer(request, $~[:session_id])
        in {method: "PATCH", path: SESSION_PATH_RE}
          handle_session_event(request, $~[:session_id])
        in _ if response = handle_provider_route(request)
          response
        in method: "GET" | "HEAD" if response = trailing_slash_redirect(request)
          response
        in method: "GET" | "HEAD" | "POST" if page_request?(request)
          handle_session_start(request)
        else
          handle_404(request)
        end
      rescue RequestOrigin::Rejected
        error_response(403, REQUEST_ORIGIN_REJECTED, **{"cache-control" => "no-store"})
      rescue Session::Rejected => rejection
        json_response(403, {code: APPLICATION_SESSION_REJECTED, location: rejection.location})
      rescue Session::Errors::SessionNotFoundError
        error_response(403, "SESSION_NOT_FOUND")
      rescue Session::Errors::SessionIdMismatchError
        error_response(403, "SESSION_ID_MISMATCH")
      rescue Session::Errors::InvalidTokenError
        error_response(403, "INVALID_TOKEN")
      rescue Cookies::TokenCookieNotSetError
        error_response(403, "TOKEN_COOKIE_NOT_SET")
      rescue EventStream::MessageTooLargeError
        error_response(413, "EVENT_MESSAGE_TOO_LARGE")
      rescue EventStream::InvalidMessageError, Session::Events::InvalidEventError => e
        Console.logger.warn(self, e)
        error_response(400, "INVALID_EVENT_MESSAGE")
      rescue Session::Events::EventRejectedError => e
        Console.logger.debug(self, e)
        error_response(
          409,
          "SESSION_NOT_ACCEPTING_EVENTS"
        )
      rescue Klenod::Router::MalformedPathError
        # Routing runs before a session starts, so a malformed path never
        # reaches the session or the app's error and not-found pages, which
        # would have to route the same path.
        text_response(400, "Bad Request")
      rescue Errno::ENOENT
        text_response(
          404,
          "Resource not found: #{request.path}"
        )
      rescue Runtime::VNodes::VComponent::UnhandledRenderError => failure
        # The session reported it, and its error page failed as well.
        render_error_response(failure, request)
      rescue => e
        provider = @environment.module_provider
        provider.rewrite_exception(e) if provider.respond_to?(:rewrite_exception)
        # A build error already says where it happened, so the development
        # provider formats it without the backtrace through the build graph.
        report = provider.build_error_report(e) if provider.respond_to?(:build_error_report)
        Console.logger.error(self, report || e)

        if browser_navigation?(request) && @environment.config.server.render_exceptions?
          text_response(500, report || exception_text(e))
        else
          error_response(500, "INTERNAL_SERVER_ERROR")
        end
      end

      def render_error_response(failure, request)
        error = failure.error
        body =
          if @environment.config.server.render_exceptions?
            exception_text(error)
          else
            "Internal Server Error"
          end

        text_response(500, body)
      end

      def exception_text(error)
        message = Runtime::Commands.utf8(error.message)
        ["#{error.class}: #{message}", "", *error.backtrace].join("\n")
      end

      # Called by the development build after it applied a source change.
      def notify_hmr_update(update)
        @sessions.each { |session| session.notify_hmr_update(update) }
      end

      def begin_shutdown
        @stopping = true
        @sessions.stop
      end

      def stop
        begin_shutdown
        @sessions.transfer_all
        @body_barrier.wait
      end

      def invalidate_session(id, location: nil)
        @sessions.invalidate(id, location:)
      end

      def stream_count
        @streams.size
      end

      def abort
        begin_shutdown
        @streams.values.each { it.body.close }
        @body_barrier.stop
      ensure
        @sessions.abort
      end

      private

      def protected_request?(request)
        return true if SESSION_PATH_RE.match?(request.path.split("?", 2).first)
        return false if %w[GET HEAD OPTIONS].include?(request.method)
        return true if request.path.start_with?("/.mayu")

        provider = @environment.module_provider
        match = provider && Klenod::Router.new(provider).match(request.path)
        handler = match&.handler
        !(handler && !html_page_request?(request, match) && handler.csrf_exempt?(request.method))
      end

      def request_origin_allowed?(request)
        RequestOrigin.allowed?(request, expected_origin: request_origin(request))
      end

      def request_origin(request)
        config = @environment.config.server
        RequestOrigin.resolve(request, public_origin: config.public_origin, trusted_proxies: config.trusted_proxies)
      rescue ArgumentError
        raise RequestOrigin::Rejected
      end

      def check_session_origin!(request, origin)
        raise RequestOrigin::Rejected unless request_origin(request) == origin
      end

      # Pages are served to any client. Paths without a page only render the
      # app's not-found page for browser navigations, so stray asset requests
      # get a plain 404 instead.
      def page_request?(request)
        return false if request.path.start_with?("/.mayu")

        provider = @environment.module_provider
        return true unless provider
        return true if page_route?(Klenod::Router.new(provider).match(request.path))

        browser_navigation?(request)
      end

      # The router ignores a trailing slash, so a page would otherwise be
      # served from two URLs. Extra leading slashes are dropped as well,
      # because a browser reads a location like //example.com as another site.
      def trailing_slash_redirect(request)
        path, separator, query = request.path.partition("?")
        return if path == "/" || !path.end_with?("/")

        provider = @environment.module_provider
        return unless provider && page_route?(Klenod::Router.new(provider).match(path))

        response(308, location: "/#{path.gsub(%r{\A/+|/+\z}, "")}#{separator}#{query}")
      end

      # Whether the route has a page, without loading it. Loading can fail,
      # as when a model reads its table's schema while the database is down,
      # and the session shows the app's error page for that.
      def page_route?(match)
        !match&.route&.page_module_id.nil?
      end

      # Only browser navigations keep a live session, so scripted clients like
      # curl get the HTML without filling the session store.
      def browser_navigation?(request)
        request.headers["accept"].to_s.include?("text/html")
      end

      def handle_provider_route(request)
        provider = @environment.module_provider
        return unless provider

        match = Klenod::Router.new(provider).match(request.path)
        handler = match&.handler
        return unless handler
        return if html_page_request?(request, match)

        method = request.method.to_s.upcase
        unless handler.public_method_defined?(method)
          return (
            response(
              405,
              "Method Not Allowed",
              **{
                "allow" => handler_methods(handler).join(", "),
                "vary" => "Accept"
              }
            )
          )
        end

        status, headers, body =
          handler.new.public_send(
            method,
            Route::Request.from_async(
              request,
              params: match.params,
              origin_resolver: -> { request_origin(request) },
              page_paths_resolver: -> { Klenod::Router.new(provider).page_paths }
            )
          )
        # Rack-style header arrays (especially Set-Cookie) represent separate
        # fields. Protocol headers require each field's value to be a string.
        fields = headers.merge("vary" => "Accept").flat_map do |name, value|
          Array(value).map { |field| [name.to_s, field] }
        end
        Protocol::HTTP::Response[status, fields, body]
      end

      def html_page_request?(request, match)
        return false unless page_route?(match)
        unless %w[GET HEAD POST].include?(request.method.to_s.upcase)
          return false
        end

        browser_navigation?(request)
      end

      def handler_methods(handler)
        handler
          .public_instance_methods(false)
          .map { it.to_s.upcase }
          .select do |name|
            %w[GET HEAD POST PUT PATCH DELETE OPTIONS].include?(name)
          end
          .sort
      end

      # Mayu

      def handle_options(request)
        response(204)
      end

      def handle_script(request)
        path =
          Pathname
            .new(request.path)
            .relative_path_from("/.mayu/runtime")
            .then { File.absolute_path(it, "/") }

        file = @client_files.get(path)

        unless file
          return (
            response(
              404,
              "Resource not found: #{request.path}",
              "content-type": "text/plain; charset=utf-8"
            )
          )
        end

        representation =
          file.representation(request.headers["accept-encoding"])

        response(
          200,
          representation.content,
          "cache-control": script_cache_control(request.path),
          **file.headers(representation)
        )
      end

      # The initializer reads its session id from the fragment of its URL. A
      # browser reuses a cached module together with the URL it first loaded
      # it from, so after a reload the page would resume the previous session.
      # The initializer is tiny, so it is never cached.
      def script_cache_control(path)
        if path == @environment.runtime_init_js_path
          "no-store"
        else
          ASSET_CACHE_CONTROL
        end
      end

      def handle_asset(request)
        provider = @environment.module_provider
        return text_response(404, "file not found") unless provider

        klenod_asset_app(provider).response_for(request) || text_response(404, "file not found")
      end

      def klenod_asset_app(provider)
        return @klenod_asset_app if @klenod_asset_provider.equal?(provider)

        @klenod_asset_provider = provider
        @klenod_asset_app = Klenod::AssetApp.new(provider)
      end

      def handle_favicon(request)
        provider = @environment.module_provider
        return handle_404(request) unless provider

        # Read the export on every request so dev serves hot-reloaded edits.
        favicon = provider.exports(provider.entry(FAVICON_ENTRY))::Default
        return handle_404(request) unless favicon

        etag = %("#{favicon.fetch(:etag)}")
        headers = {
          "cache-control": FAVICON_CACHE_CONTROL,
          etag:
        }

        if request.headers["if-none-match"]&.weak_match?(etag)
          return response(304, **headers)
        end

        send_file(favicon.fetch(:body), "image/x-icon", headers)
      rescue *missing_entry_errors
        handle_404(request)
      end

      def handle_robots_txt(request)
        provider = @environment.module_provider
        return handle_404(request) unless provider

        # Read the export on every request so dev serves hot-reloaded edits.
        robots_txt = provider.exports(provider.entry(ROBOTS_TXT_ENTRY))::Default
        send_file(
          robots_txt,
          "text/plain; charset=utf-8",
          {"cache-control": ROBOTS_TXT_CACHE_CONTROL}
        )
      rescue *missing_entry_errors
        handle_404(request)
      end

      # A runtime bundle raises KeyError for an entry it doesn't contain. The
      # development provider raises Klenod::Build::ResolveError, which is only
      # defined when mayu-build is loaded.
      def missing_entry_errors
        [
          KeyError,
          (::Klenod::Build::ResolveError if defined?(::Klenod::Build::ResolveError))
        ].compact
      end

      def handle_404(request)
        text_response(404, "file not found")
      end

      # Session

      def handle_session_start(request)
        origin = request_origin(request)
        preparation = @environment.prepare_session_for(request)
        return preparation if preparation.is_a?(Protocol::HTTP::Response)
        unless preparation.is_a?(Session::Preparation)
          raise TypeError, "prepare_session must return a context hash, Session::Preparation, or a response"
        end
        session =
          begin
            Session.new(
              request_info: Session::RequestInfo.from_request(request, origin:),
              environment: @environment,
              context: preparation.context
            ) { |info| @environment.authorize_session!(info, request:, phase: :start) }
          rescue Session::Rejected => rejection
            return rejected_session_start_response(request, preparation, rejection)
          end

        if @stopping
          session.stop
          return text_response(503, "Server is stopping")
        end

        if request.version == "HTTP/2" && browser_navigation?(request)
          @sessions.store(session)
          @environment.metrics.session_starts_total.increment
        end

        body = session.render

        result = response(
          session.route_status || 200,
          body,
          "content-type": "text/html; charset=utf-8",
          vary: "Accept",
          "x-mayu-session-id": session.id,
          **@cookies.set_token_cookie_header(session),
          **page_link_header(request)
        )
        preparation.headers.each { |name, value| result.headers.add(name.to_s, value) }
        result
      end

      def rejected_session_start_response(request, preparation, rejection)
        headers = {"cache-control" => "no-store", "vary" => "Accept"}
        # Recovery fetches still request HTML for route selection, but need a
        # structured rejection instead of a document redirect or plain 403.
        recovery = request.headers["x-mayu-session-recovery"].to_s == "1"
        result = if browser_navigation?(request) && !recovery
          if rejection.location
            response(303, **headers, location: rejection.location)
          else
            text_response(403, "Forbidden", **headers)
          end
        else
          json_response(403, {code: APPLICATION_SESSION_REJECTED, location: rejection.location}, **headers)
        end
        preparation.headers.each { |name, value| result.headers.add(name.to_s, value) }
        result
      end

      # Names the modules the runtime loads after its initializer. The
      # browser would otherwise learn of each only once the one before it has
      # run. They are all named here because Chrome ignores a modulepreload in
      # the response for a script. What the HTML names itself, such as the
      # page's stylesheets, gains nothing from it. Only a page served over
      # HTTP/2 loads the runtime.
      def page_link_header(request)
        return {} unless request.version == "HTTP/2"

        {link: @environment.runtime_preload_paths.map { "<#{it}>; rel=modulepreload" }.join(", ")}
      end

      def handle_session_transfer(request, session_id)
        state = request.read.to_s
        return session_stopping_response(request) if @stopping

        begin
          transfer =
            Session::TransferState
              .decrypt(@environment.marshaller, state)
              .authenticate!(
                session_id:,
                session_token: @cookies.get_token_cookie_value(request)
              )
        rescue TypeError, ArgumentError, NoMatchingPatternError
          return error_response(422, "SESSION_RESTORE_FAILED")
        end

        # Components that can not be restored start over on their own, so
        # this only fails when the session as a whole can not be loaded, such
        # as after a change to the transfer format. The client then starts a
        # new session right away instead of retrying the same state.
        begin
          transfer.validate_metadata!
        rescue => error
          Console.logger.error(self, error)
          return error_response(422, "SESSION_RESTORE_FAILED")
        end
        @sessions.check_valid!(session_id)
        check_session_origin!(request, transfer.info.origin)
        @environment.authorize_session!(transfer.info, request:, phase: :transfer)
        @sessions.check_valid!(session_id)
        begin
          session = transfer.resume(@environment)
        rescue => error
          Console.logger.error(self, "Could not restore transferred session #{session_id}", error)
          return error_response(
            422,
            "SESSION_RESTORE_FAILED"
          )
        end

        if @stopping
          session.stop
          return session_stopping_response(request)
        end

        @sessions.check_valid!(session_id)
        @sessions.store(session)

        Console.logger.info(
          self,
          event: Mayu::Session::Event.new(:resuming_transferred, session_id: session.id)
        )

        run_session_stream(request, session)
      rescue Mayu::EncryptedMarshal::ExpiredError,
        Mayu::EncryptedMarshal::IssuedInTheFutureError
        # A state from the future means the two servers' clocks disagree.
        # Either way this state can not be resumed, so the client starts over.
        error_response(403, "SESSION_EXPIRED")
      rescue Mayu::EncryptedMarshal::DecryptError => e
        Console.logger.error(self, e)
        error_response(403, "SESSION_CIPHER_ERROR")
      end

      def speaks_protocol?(request)
        request.headers[PROTOCOL_HEADER] in [PROTOCOL_VERSION]
      end

      # The page was loaded from a server that spoke another version, and
      # stayed open across a deploy. Its runtime reloads the page on this
      # answer, and gets the runtime this server serves.
      def protocol_mismatch_response(request)
        error_response(400, "PROTOCOL_MISMATCH")
      end

      def handle_session_resume(request, session_id)
        session =
          @sessions.authenticate!(
            session_id,
            @cookies.get_token_cookie_value(request)
          )

        authorize_transport!(session, request, :resume)

        Console.logger.info(
          self,
          event: Mayu::Session::Event.new(:resuming, session_id: session.id)
        )

        run_session_stream(request, session, after: last_batch(request))
      end

      def authorize_transport!(session, request, phase)
        check_session_origin!(request, session.origin)
        session.check_valid!
        @environment.authorize_session!(session.info, request:, phase:)
        session.check_valid!
      rescue Session::Rejected => rejection
        session.invalidate!(location: rejection.location)
        raise
      end

      # The sequence number of the last batch a reconnecting browser applied.
      # A browser that has none to name, on its first connection, sends no
      # header.
      def last_batch(request)
        case request.headers[LAST_BATCH_HEADER]
        in [/\A\d{1,15}\z/ => value]
          value.to_i
        in nil | []
          nil
        else
          # Not a number this server gave out, so nothing can be replayed.
          # A browser that lost track of where it is sends -1.
          -1
        end
      end

      # Opens the command stream of a session. `after` is the last batch the
      # browser says it applied, or nil when it has applied none.
      def run_session_stream(request, session, after: nil)
        compress = @environment.config.server.command_stream_compression?
        headers = {
          "content-type": EventStream::CONTENT_TYPE,
          **@cookies.set_token_cookie_header(session)
        }
        headers[PROTOCOL_HEADER] = PROTOCOL_VERSION
        headers[:"content-encoding"] = EventStream::CONTENT_ENCODING if compress

        # A browser only opens a second stream when it has given up on the
        # first, which this server may not have noticed yet. The new one
        # takes over. Waiting for the old one lets other requests in, and
        # one of them may be a third stream doing the same, so look again
        # until there is nothing left to wait for.
        attempts = 0
        while (current = @streams[session.id]) || session.running?
          # Nothing above should need more than a few rounds. Failing this
          # request beats spinning: the browser tries again.
          if (attempts += 1) > MAX_TAKEOVER_ATTEMPTS
            raise "Could not take over the stream of session #{session.id}"
          end

          if current
            current.body.close
            # Its loop may be holding a batch it just took. Let it put that
            # away before deciding what this stream has to send.
            current.batch_task&.stop
            current.batch_task&.wait
            @streams.delete(session.id) if @streams[session.id].equal?(current)

            # A transfer that was posted twice restores the session twice.
            # The first copy is no longer in the store, so nothing else
            # would stop it.
            replaced = current.session
            if !replaced.equal?(session) && replaced.running?
              replaced.stop
              replaced.wait
            end
          end
          if session.running?
            session.stop
            session.wait
          end
        end

        body = EventStream::Writer.new(compress:, metrics: @environment.metrics)
        stream = Stream.new(body, nil, session)
        @streams[session.id] = stream

        # Three ways to start. The browser missed batches that are still
        # here: send those. Its DOM is as the server left it: tell it the ids.
        # Otherwise the two can't be reconciled batch by batch, and the
        # browser gets the whole page. That includes a browser that names no
        # batch although some were sent: they changed the page on this side
        # and never reached it.
        begin
          if after && (missed = session.batches_after(after))
            missed.each { body.write_packed(it.packed, commands: it.commands) }
          else
            untouched = after.nil? && session.batch_seq.zero?
            opening = untouched ? session.initialize_batch : session.resync_batch
            sent = session.stamp_batch(opening)
            body.write_packed(sent.packed, commands: sent.commands)
            opening.complete
          end
        rescue EventStream::ClosedStreamError
          # Another stream took over while this one was being written to.
          # The browser finds this one ended and has already moved on.
        end

        @body_barrier.async do |task|
          # Taken over before it got to run.
          next unless @streams[session.id].equal?(stream)

          session.start

          batch_task = stream.batch_task = task.async do
            loop do
              batch = session.dequeue_batch

              if batch.nil? || batch.empty?
                break if body.closed?
                batch&.complete
                next
              end

              # Numbered and kept before anything can go wrong with the
              # stream, so the next stream can still deliver it.
              sent = session.stamp_batch(batch)
              break if body.closed?

              body.write_packed(sent.packed, commands: sent.commands)
              batch.complete

              break if batch.terminal?
            end
          end

          close_task = task.async do
            body.wait
            batch_task.stop
          end
          session_task = task.async do
            session.wait
            batch_task.stop unless session.transferring?
          end

          begin
            batch_task.wait
          ensure
            close_task.stop
            session_task.stop
            # A stream that took over runs the session now.
            session.stop if @streams[session.id].equal?(stream)
            body.close_write
          end

          flushed = body.wait_finished
          Console.logger.info(
            self,
            event: Mayu::Session::Event.new(:stream_finished, session_id: session.id, flushed:)
          )
        rescue => e
          Console.logger.error(self, e)
          body.close(e)
        ensure
          # A stream that took over has its own entry, and its own session
          # run to stop.
          if @streams[session.id].equal?(stream)
            session.stop
            @streams.delete(session.id)
          end
        end

        Protocol::HTTP::Response[200, headers, body]
      end

      def handle_session_event(request, session_id)
        session =
          @sessions.authenticate!(
            session_id,
            @cookies.get_token_cookie_value(request)
          )

        authorize_transport!(session, request, :events)

        Async do
          session.wait
        ensure
          request.body.close
        end

        EventStream.each_incoming_message(request) do |message|
          break if @stopping
          session.receive_message(message)
        end

        return session_stopping_response(request) if @stopping

        # A 204 has no body. A body would make the server send content-length,
        # which HTTP/2 clients reject on a 204.
        Protocol::HTTP::Response[
          204,
          {
            **@cookies.set_token_cookie_header(session)
          },
          nil
        ]
      end

      # Helpers

      def text_response(status, *bodies, **headers)
        response(
          status,
          *bodies,
          "content-type": "text/plain; charset=utf-8",
          **headers
        )
      end

      # The runtime acts on `code`; client/protocol.json lists the codes.
      def error_response(status, code, message: code, **headers)
        json_response(status, {code:, message:}, **headers)
      end

      # Session requests come from the runtime, which reads the code. Any
      # other request may be a person's, who gets a sentence.
      def stopping_response(request)
        if request.path.match?(SESSION_PATH_RE)
          session_stopping_response(request)
        else
          text_response(503, "Server is stopping")
        end
      end

      def session_stopping_response(request)
        error_response(
          503,
          "SERVER_STOPPING",
          message: "Server is stopping"
        )
      end

      def json_response(status, json, **headers)
        response(
          status,
          JSON.generate(json),
          "content-type": "application/json",
          **headers
        )
      end

      def response(status, *bodies, **headers)
        Protocol::HTTP::Response[status, headers.transform_keys(&:to_s), bodies]
      end

      def send_file(content, content_type, headers = {})
        Protocol::HTTP::Response[
          200,
          {"content-type" => content_type, **headers.transform_keys(&:to_s)},
          [content]
        ]
      end
    end
  end
end
