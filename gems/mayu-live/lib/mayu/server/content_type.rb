# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

module Mayu
  class Server
    # Content types of the files that are common on the web. The mime-types gem
    # knows thousands more, and keeps several megabytes of them in memory.
    module ContentType
      DEFAULT = "application/octet-stream"

      BY_EXTENSION = {
        # Documents and code
        "html" => "text/html",
        "htm" => "text/html",
        "css" => "text/css",
        "js" => "text/javascript",
        "mjs" => "text/javascript",
        "json" => "application/json",
        "map" => "application/json",
        "webmanifest" => "application/manifest+json",
        "wasm" => "application/wasm",
        "xml" => "application/xml",
        "rss" => "application/rss+xml",
        "atom" => "application/atom+xml",
        "txt" => "text/plain",
        "md" => "text/markdown",
        "csv" => "text/csv",
        "ics" => "text/calendar",
        "vtt" => "text/vtt",
        "pdf" => "application/pdf",

        # Images
        "png" => "image/png",
        "apng" => "image/apng",
        "jpg" => "image/jpeg",
        "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "svg" => "image/svg+xml",
        "webp" => "image/webp",
        "avif" => "image/avif",
        "ico" => "image/vnd.microsoft.icon",
        "bmp" => "image/bmp",

        # Fonts
        "woff" => "font/woff",
        "woff2" => "font/woff2",
        "ttf" => "font/ttf",
        "otf" => "font/otf",

        # Audio and video
        "mp3" => "audio/mpeg",
        "m4a" => "audio/mp4",
        "aac" => "audio/aac",
        "oga" => "audio/ogg",
        "ogg" => "audio/ogg",
        "opus" => "audio/ogg",
        "wav" => "audio/wav",
        "flac" => "audio/flac",
        "weba" => "audio/webm",
        "mp4" => "video/mp4",
        "m4v" => "video/mp4",
        "webm" => "video/webm",
        "ogv" => "video/ogg",
        "mov" => "video/quicktime",

        # Archives
        "zip" => "application/zip",
        "gz" => "application/gzip",
        "tar" => "application/x-tar"
      }.freeze

      def self.for(filename)
        extension = File.extname(filename).delete_prefix(".").downcase
        BY_EXTENSION.fetch(extension, DEFAULT)
      end

      # Text, and JSON, which the source maps are.
      def self.compressible?(content_type) =
        content_type.start_with?("text/") || content_type == "application/json"
    end
  end
end
