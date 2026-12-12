# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

module Mayu
  # Tells the frames an app developer wrote apart from the ones that run
  # through Mayu, its gems and Ruby itself, so error reports can list the
  # former and only count the latter.
  module Backtrace
    # Klenod generates the virtual: modules, such as the router.
    FRAMEWORK_FRAME = %r{/gems/|/vendor/bundle/|<internal:|\Avirtual:}

    # "file:12", "file:12:34" or "file:12:in 'method'". Module ids contain
    # colons, so the line is the first number after the file.
    FRAME = /\A(?<file>.*?):(?<line>\d+)(?<rest>(?::\d+)?(?::in .*)?)\z/m

    # Klenod evaluates every module inside a constant of its own, which the
    # backtrace rewriter shows as Mod["app:/pages/+page.haml"]. The frame
    # already names the file, so the prefix only makes the line longer.
    MODULE_PREFIX = /(?:\w+::)*Mod(?:\["[^"]*"\]|_\h{24})::Exports::/

    def self.framework_frame?(frame)
      FRAMEWORK_FRAME.match?(frame.to_s)
    end

    # Returns the app frames and how many framework frames were left out.
    def self.split(frames)
      frames = Array(frames).map(&:to_s)
      app_frames = frames.reject { framework_frame?(it) }

      [app_frames, frames.length - app_frames.length]
    end

    # Frames name app files by module id and gem files relative to their
    # gem, so the two can be told apart and neither shows where the app is
    # checked out. Methods are named without their module's constant.
    def self.short_frame(frame, provider)
      match = FRAME.match(frame.to_s)
      return frame.to_s unless match

      file = match[:file]
      rest = match[:rest].gsub(MODULE_PREFIX, "")
      id = module_id_for(file, provider) unless framework_frame?(file)
      return "#{id}:#{match[:line]}#{rest}" if id

      _, separator, gem_path = file.rpartition("/gems/")
      file = gem_path unless separator.empty?

      "#{file}:#{match[:line]}#{rest}"
    end

    # The provider raises its own error for a file that is not a module.
    def self.module_id_for(file, provider)
      return nil unless provider.respond_to?(:module_id_for)

      provider.module_id_for(file).to_s
    rescue
      nil
    end
    private_class_method :module_id_for
  end
end
