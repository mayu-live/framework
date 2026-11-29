# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

module Mayu
  module Component
    # Actions that run in the visitor's browser, available to components as
    # `browser`. Each action reaches the browser after the DOM updates that
    # were queued before it.
    class Browser
      # `action` sends an action to the browser. `request` sends one and
      # waits for the browser's answer.
      def initialize(action, request = nil)
        @action = action
        @request = request
      end

      # Navigates like a link click, so the route is resolved again with the
      # new $query and $params. Relative hrefs such as "?page=2" resolve
      # against the current URL. `replace: true` replaces the current history
      # entry instead of adding one. `document: true` requests a new document,
      # allowing HTTP handlers, redirects and cookies to take effect.
      def navigate(href, replace: false, document: false)
        unless href.is_a?(String)
          raise ArgumentError, "Expected href to be a String, got #{href.class}"
        end

        args = [href, replace ? true : false]
        args << true if document
        @action.call("navigate", args)
      end

      # Shows the message in a dialog over the page, with a button to
      # dismiss it. It does not wait for the user, and the page keeps
      # receiving updates while it is open.
      def alert(message)
        @action.call("alert", [message.to_s])
      end

      # Asks the user a question in a dialog with OK and Cancel, and waits
      # for the answer: true for OK, false for Cancel or Escape.
      #
      #   def handle_delete
      #     return unless browser.confirm("Delete this item?")
      #     ...
      #   end
      #
      # Call it from an event handler or a task, not while rendering. The
      # page keeps updating while the dialog is open, but the component's
      # next handler waits until this one has returned. The wait ends with
      # the session: if the page is closed first, the handler never resumes.
      def confirm(message)
        @request.call("confirm", [message.to_s]) ? true : false
      end

      # Asks the user for a line of text, in a dialog with OK and Cancel,
      # and waits for the answer: what they typed, or nil for Cancel or
      # Escape. `default` is what the field holds to begin with.
      #
      #   def handle_rename
      #     name = browser.prompt("New name?", @name) or return
      #     update!(@name = name)
      #   end
      #
      # It waits like #confirm does, with the same limits.
      def prompt(message, default = "")
        answer = @request.call("prompt", [message.to_s, default.to_s])
        answer.is_a?(String) ? answer : nil
      end
    end
  end
end
