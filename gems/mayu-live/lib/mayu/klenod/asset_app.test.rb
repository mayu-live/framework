# frozen_string_literal: true

require "minitest/autorun"

require "klenod/build/asset"

require_relative "asset_app"

class Mayu::Klenod::AssetAppTest < Minitest::Test
  Source =
    Data.define(:record) do
      def asset(output_path)
        raise KeyError, output_path unless output_path == record.output_path

        record
      end

      def asset_bytes(output_path, assets_dir: nil)
        raise KeyError, output_path unless output_path == record.output_path

        record.bytes
      end
    end

  Provider = Data.define(:source, :assets_dir, :asset_base)
  Request = Data.define(:path, :headers)

  def test_adapts_a_klenod_asset_response_to_protocol_http
    response = response_for("styles/site.css", "body {}", "text/css")

    assert_equal(200, response.status)
    assert_equal("text/css; charset=utf-8", response.headers["content-type"])
    assert_equal("body {}", response.body.read)
    assert_nil(response.headers["content-length"])
  end

  def test_leaves_other_content_types_alone
    assert_equal("font/woff2", response_for("a.woff2", "x", "font/woff2").headers["content-type"])
    assert_equal(
      "text/css; charset=latin1",
      response_for("a.css", "x", "text/css; charset=latin1").headers["content-type"]
    )
  end

  private

  def response_for(name, body, content_type)
    asset = Klenod::Build::Asset.new(name, "abc123", "/asset.abc123", nil, body, content_type, {})
    provider = Provider.new(Source.new(asset), nil, "/.mayu/assets/")

    Mayu::Klenod::AssetApp.new(provider).response_for(
      Request.new("/.mayu/assets/asset.abc123", {})
    )
  end
end
