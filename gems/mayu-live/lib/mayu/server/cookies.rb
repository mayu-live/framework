# frozen_string_literal: true

#
# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

module Mayu
  class Server
    class Cookies
      class TokenCookieNotSetError < StandardError
      end

      def get_token_cookie_value(request)
        Array(request.headers["cookie"]).flat_map { it.split(/;\s*/) }.each do |str|
          if (match = str.match(/^mayu-token=(\w+)/))
            return match[1].to_s.tap { Session::Token.validate!(it) }
          end
        end

        raise TokenCookieNotSetError
      end

      def set_token_cookie_header(session)
        {"set-cookie": set_token_cookie_value(session)}
      end

      # A session cookie, with no expiry of its own. The browser must still
      # have it when the page reconnects, however long the page has been
      # open, and it is worth nothing once the server has dropped the
      # session.
      def set_token_cookie_value(session)
        [
          "mayu-token=#{session.token}",
          "path=/.mayu/session/#{session.id}",
          "secure",
          "HttpOnly",
          "SameSite=Strict"
        ].join("; ")
      end
    end
  end
end
