#!/usr/bin/env ruby -rbundler/setup
# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"

require "mayu/build"
require_relative "../component/base"
require_relative "../runtime/descriptors"
require_relative "router"

class Mayu::Klenod::RouterTest < Minitest::Test
  class Root < Mayu::Component::Base
  end

  class Layout < Mayu::Component::Base
  end

  class Page < Mayu::Component::Base
  end

  class Modal < Mayu::Component::Base
  end

  Route = Data.define(:page_module_id, :layout_module_ids)
  SpecialRoute = Data.define(:view_module_id, :layout_module_ids)
  SlotRoute = Data.define(:page_module_id, :layout_module_ids)
  SlotMatch = Data.define(:page, :params, :route, :layout_module_id) do
    def layouts = []
  end
  Match = Data.define(:page, :layouts, :params, :route, :slots)
  SpecialMatch = Data.define(:page, :layouts, :params, :route, :status)
  Asset = Data.define(:url)
  Provider =
    Data.define(:router_exports, :root_exports) do
      def entry(name) = name

      def exports(entry)
        case entry
        when "virtual:router"
          router_exports
        when "root.haml"
          root_exports
        else
          raise KeyError, entry
        end
      end

      def module_id_for(entry)
        entry.start_with?("app:/") ? entry : "app:/#{entry}"
      end

      def assets_for_module(module_ids, type:)
        return [] unless type == :css

        module_ids.map do |module_id|
          Asset.new("/.mayu/assets/#{module_id.split(":/").last}.css")
        end
      end
    end

  def test_builds_a_root_and_layout_wrapped_page_descriptor
    resolved = router.resolve("/posts/42?draft=true")
    descriptor = resolved.descriptor

    assert_equal(200, resolved.status)
    assert_equal(
      %w[app:/root.haml app:/pages/+layout.haml app:/pages/posts/+page.haml],
      resolved.module_ids
    )
    assert_equal(
      %w[
        /.mayu/assets/root.haml.css
        /.mayu/assets/pages/+layout.haml.css
        /.mayu/assets/pages/posts/+page.haml.css
      ],
      resolved.stylesheets
    )
    assert_empty(resolved.scripts)

    assert_equal(Root, descriptor.type)
    assert_equal("/posts/42", descriptor.props[:path])

    layout = descriptor.children.descriptors.fetch(0)
    assert_equal(Layout, layout.type)
    assert_equal("/posts/42", layout.props[:path])
    assert_equal({id: "42"}, layout.props[:params])
    assert_equal({"draft" => "true"}, layout.props[:query])
    assert_equal("true", layout.props[:query][:draft])

    page = layout.children.descriptors.fetch(0)
    assert_equal(Page, page.type)
    assert_equal({id: "42"}, page.props[:params])
    assert_equal({"draft" => "true"}, page.props[:query])
    assert_equal("true", page.props[:query].fetch(:draft))
    assert_equal("/posts/42", page.props[:path])
    refute(page.props.key?(:status))
  end

  def test_returns_nil_when_klenod_has_no_page_route
    assert_nil(router(match: nil).resolve("/missing"))
  end

  def test_renders_parallel_route_matches_in_the_owning_layout_slot
    slot_route = SlotRoute.new("app:/pages/dashboard/@modal/+page.haml", [])
    slot_match =
      SlotMatch.new(
        Modal,
        {mode: "compose"},
        slot_route,
        "app:/pages/dashboard/+layout.haml"
      )
    route =
      Route.new(
        "app:/pages/dashboard/+page.haml",
        ["app:/pages/dashboard/+layout.haml"]
      )
    match = Match.new(Page, [Layout], {}, route, {modal: slot_match})

    resolved = router(match:).resolve("/dashboard?tab=overview")
    layout = resolved.descriptor.children.descriptors.fetch(0)
    modal = layout.children.slots.fetch(:modal).fetch(0)

    assert_equal(Modal, modal.type)
    assert_equal({mode: "compose"}, modal.props[:params])
    assert_equal({"tab" => "overview"}, modal.props[:query])
    assert_equal("/dashboard", modal.props[:path])
    assert_equal(
      %w[
        app:/root.haml
        app:/pages/dashboard/+layout.haml
        app:/pages/dashboard/+page.haml
        app:/pages/dashboard/@modal/+page.haml
      ],
      resolved.module_ids
    )
  end

  def test_wraps_parallel_route_pages_in_the_layouts_inside_the_slot
    Dir.mktmpdir("mayu-klenod-router-slot-layouts") do |root|
      pages = File.join(root, "app", "pages")
      FileUtils.mkdir_p(File.join(pages, "photos", "[id]"))
      FileUtils.mkdir_p(File.join(pages, "photos", "@modal", "[id]"))
      File.write(File.join(root, "app", "root.haml"), "%slot\n")
      File.write(File.join(pages, "+layout.haml"), "%slot\n")
      File.write(File.join(pages, "photos", "+layout.haml"), "%slot\n%slot(name=\"modal\")\n")
      File.write(File.join(pages, "photos", "[id]", "+page.haml"), "%p Photo\n")
      File.write(File.join(pages, "photos", "@modal", "+layout.haml"), "%dialog\n  %slot\n")
      File.write(File.join(pages, "photos", "@modal", "[id]", "+layout.haml"), "%figure\n  %slot\n")
      File.write(File.join(pages, "photos", "@modal", "[id]", "+page.haml"), "%p Modal photo\n")

      provider = Mayu::Build::Configuration.new(root:).development_provider
      component = ->(path) { provider.exports(provider.entry(path))::Default }
      resolved = Mayu::Klenod::Router.new(provider).resolve("/photos/1?zoom=2")

      photos_layout =
        resolved.descriptor.children.descriptors.fetch(0).children.descriptors.fetch(0)
      outer = photos_layout.children.slots.fetch(:modal).fetch(0)
      inner = outer.children.descriptors.fetch(0)
      page = inner.children.descriptors.fetch(0)

      assert_equal(
        [
          component.call("pages/photos/@modal/+layout.haml"),
          component.call("pages/photos/@modal/[id]/+layout.haml"),
          component.call("pages/photos/@modal/[id]/+page.haml")
        ],
        [outer, inner, page].map(&:type)
      )
      [outer, inner, page].each do |descriptor|
        assert_equal({id: "1"}, descriptor.props[:params])
        assert_equal("2", descriptor.props[:query][:zoom])
        assert_equal("/photos/1", descriptor.props[:path])
      end
    end
  end

  def test_resolves_a_not_found_page_with_its_status_and_assets
    not_found =
      SpecialMatch.new(
        Page,
        [Layout],
        {},
        SpecialRoute.new(
          "app:/pages/+not-found.haml",
          ["app:/pages/+layout.haml"]
        ),
        404
      )

    resolved = router(match: nil, not_found:).resolve("/missing?from=nav")
    layout = resolved.descriptor.children.descriptors.fetch(0)
    page = layout.children.descriptors.fetch(0)

    assert_equal(404, resolved.status)
    assert_equal("/missing", layout.props[:path])
    assert_equal("/missing", page.props[:path])
    assert_equal({"from" => "nav"}, page.props[:query])
    assert_equal(404, page.props[:status])
    assert_equal("app:/pages/+not-found.haml", resolved.module_ids.last)
  end

  def test_resolves_an_error_page_with_error_props_and_status
    error_match =
      SpecialMatch.new(
        Page,
        [Layout],
        {},
        SpecialRoute.new("app:/pages/+error.haml", ["app:/pages/+layout.haml"]),
        500
      )
    exception = RuntimeError.new("boom")

    resolved =
      router(error: error_match).error("/posts/42?draft=true", error: exception)
    layout = resolved.descriptor.children.descriptors.fetch(0)
    page = layout.children.descriptors.fetch(0)

    assert_equal(500, resolved.status)
    assert_equal("/posts/42", page.props[:path])
    assert_equal(500, page.props[:status])
    assert_same(exception, page.props[:error])
    assert_equal({"draft" => "true"}, page.props[:query])
    assert_equal("app:/pages/+error.haml", resolved.module_ids.last)
  end

  def test_resolves_a_klenod_page_through_the_development_provider
    Dir.mktmpdir("mayu-klenod-router") do |root|
      FileUtils.mkdir_p(File.join(root, "app", "pages"))
      File.write(File.join(root, "app", "root.haml"), "%slot\n")
      File.write(File.join(root, "app", "pages", "+page.haml"), "%p Hello\n")

      provider = Mayu::Build::Configuration.new(root:).development_provider
      resolved = Mayu::Klenod::Router.new(provider).resolve("/")

      assert_equal(200, resolved.status)
      assert_equal(
        %w[app:/root.haml app:/pages/+page.haml],
        resolved.module_ids
      )
      assert_equal(Mayu::Component::Base, resolved.descriptor.type.superclass)
    end
  end

  def test_resolves_grouped_optional_and_intercepted_routes_through_the_development_provider
    Dir.mktmpdir("mayu-klenod-router-segments") do |root|
      pages = File.join(root, "app", "pages")
      FileUtils.mkdir_p(File.join(pages, "(marketing)", "about"))
      FileUtils.mkdir_p(File.join(pages, "shop", "[[...filters]]"))
      FileUtils.mkdir_p(File.join(pages, "feed", "(.)photo"))
      File.write(File.join(root, "app", "root.haml"), "%slot\n")
      File.write(
        File.join(pages, "(marketing)", "about", "+page.haml"),
        "%p About\n"
      )
      File.write(
        File.join(pages, "shop", "[[...filters]]", "+page.haml"),
        "%p Shop\n"
      )
      File.write(
        File.join(pages, "feed", "(.)photo", "+page.haml"),
        "%p Photo\n"
      )

      provider = Mayu::Build::Configuration.new(root:).development_provider
      router = Mayu::Klenod::Router.new(provider)

      assert_equal(
        "app:/pages/(marketing)/about/+page.haml",
        router.resolve("/about").module_ids.last
      )

      optional = router.resolve("/shop/sale/shoes")
      assert_equal(
        "app:/pages/shop/[[...filters]]/+page.haml",
        optional.module_ids.last
      )
      assert_equal(
        {filters: %w[sale shoes]},
        optional.descriptor.children.descriptors.fetch(0).props[:params]
      )

      assert_equal(
        "app:/pages/feed/(.)photo/+page.haml",
        router.resolve("/feed/photo").module_ids.last
      )
    end
  end

  def test_lists_the_paths_of_pages_without_params
    Dir.mktmpdir("mayu-klenod-router-paths") do |root|
      pages = File.join(root, "app", "pages")
      FileUtils.mkdir_p(pages)
      File.write(File.join(root, "app", "root.haml"), "%slot\n")
      File.write(File.join(pages, "+page.haml"), "%p Start\n")
      File.write(File.join(pages, "+layout.haml"), "%slot\n")
      ["(marketing)/about", "blåbär", "posts", "posts/[id]", "shop/[[...filters]]", "files/[...path]", "@modal/login", "posts/(.)photo"].each do |dir|
        FileUtils.mkdir_p(File.join(pages, dir))
        File.write(File.join(pages, dir, "+page.haml"), "%p Page\n")
      end
      FileUtils.mkdir_p(File.join(pages, "api"))
      File.write(File.join(pages, "api", "+route.rb"), "def GET(_request) = [204, {}, nil]\n")

      provider = Mayu::Build::Configuration.new(root:).development_provider

      assert_equal(%w[/ /about /bl%C3%A5b%C3%A4r /posts], Mayu::Klenod::Router.new(provider).page_paths)
    end
  end

  def test_decodes_dynamic_and_catch_all_params_once
    Dir.mktmpdir("mayu-klenod-router-decode") do |root|
      pages = File.join(root, "app", "pages")
      FileUtils.mkdir_p(File.join(pages, "users", "[name]"))
      FileUtils.mkdir_p(File.join(pages, "files", "[...path]"))
      File.write(File.join(root, "app", "root.haml"), "%slot\n")
      File.write(File.join(pages, "users", "[name]", "+page.haml"), "%p User\n")
      File.write(File.join(pages, "files", "[...path]", "+page.haml"), "%p File\n")

      provider = Mayu::Build::Configuration.new(root:).development_provider
      router = Mayu::Klenod::Router.new(provider)

      assert_equal({name: "Ada Lovelace"}, router.match("/users/Ada%20Lovelace").params)
      assert_equal({name: "feature/x"}, router.match("/users/feature%2Fx").params)
      assert_equal({name: "%2F"}, router.match("/users/%252F").params)
      assert_equal({name: "%"}, router.match("/users/%25").params)
      assert_equal(
        {path: ["a b", "café", "%", "%41"]},
        router.match("/files/a%20b/caf%C3%A9/%25/%2541").params
      )
      assert_equal({name: "%2F"}, router.resolve("/users/%252F").descriptor.children.descriptors.fetch(0).props[:params])
    end
  end

  def test_accepts_characters_browsers_leave_unescaped_in_paths
    Dir.mktmpdir("mayu-klenod-router-unescaped") do |root|
      pages = File.join(root, "app", "pages")
      FileUtils.mkdir_p(File.join(pages, "files", "[...path]"))
      File.write(File.join(root, "app", "root.haml"), "%slot\n")
      File.write(File.join(pages, "files", "[...path]", "+page.haml"), "%p File\n")

      provider = Mayu::Build::Configuration.new(root:).development_provider
      router = Mayu::Klenod::Router.new(provider)

      assert_equal({path: ["[id]", "a|b^c"]}, router.match("/files/[id]/a|b^c").params)
      assert_equal({path: ["[id]"]}, router.match("/files/%5Bid%5D").params)

      page = router.resolve("/files/[id]?filter[a]=1").descriptor.children.descriptors.fetch(0)
      assert_equal("/files/%5Bid%5D", page.props[:path])
      assert_equal({"filter[a]" => "1"}, page.props[:query])
    end
  end

  def test_malformed_paths_raise
    Dir.mktmpdir("mayu-klenod-router-malformed") do |root|
      pages = File.join(root, "app", "pages")
      FileUtils.mkdir_p(File.join(pages, "users", "[name]"))
      File.write(File.join(root, "app", "root.haml"), "%slot\n")
      File.write(File.join(pages, "users", "[name]", "+page.haml"), "%p User\n")
      File.write(File.join(pages, "+not-found.haml"), "%p Not found\n")
      File.write(File.join(pages, "+error.haml"), "%p Error\n")

      provider = Mayu::Build::Configuration.new(root:).development_provider
      router = Mayu::Klenod::Router.new(provider)

      ["/users/%FF", "/users/%zz", "/users/100%"].each do |path|
        assert_raises(Mayu::Klenod::Router::MalformedPathError, path) { router.match(path) }
        assert_raises(Mayu::Klenod::Router::MalformedPathError, path) { router.resolve(path) }
        assert_raises(Mayu::Klenod::Router::MalformedPathError, path) { router.not_found(path) }
        assert_raises(Mayu::Klenod::Router::MalformedPathError, path) { router.error(path) }
      end
    end
  end

  def test_passes_slot_params_through_without_decoding
    slot_match =
      SlotMatch.new(Modal, {mode: "a%20b"}, SlotRoute.new("app:/pages/@modal/+page.haml", []), nil)
    match = Match.new(Page, [], {id: "4%202"}, Route.new("app:/pages/+page.haml", []), {modal: slot_match})

    matched = router(match:).match("/")

    assert_equal({id: "4%202"}, matched.params)
    assert_equal({mode: "a%20b"}, matched.slots.fetch(:modal).params)
  end

  def test_collects_route_css_in_root_layout_and_page_order
    Dir.mktmpdir("mayu-klenod-router-assets") do |root|
      pages = File.join(root, "app", "pages")
      FileUtils.mkdir_p(File.join(pages, "posts"))
      File.write(File.join(root, "app", "root.haml"), "%slot\n")
      File.write(File.join(root, "app", "root.css"), "html { color: black; }\n")
      File.write(File.join(pages, "+layout.haml"), "%main\n  %slot\n")
      File.write(File.join(pages, "+layout.css"), "main { color: blue; }\n")
      File.write(File.join(pages, "posts", "+page.haml"), "%p Posts\n")
      File.write(File.join(pages, "posts", "+page.css"), "p { color: red; }\n")

      provider = Mayu::Build::Configuration.new(root:).development_provider
      stylesheets =
        Mayu::Klenod::Router.new(provider).resolve("/posts").stylesheets
      indexes =
        %w[root_css pages_layout_css pages_posts_page_css].map do |basename|
          stylesheets.index { it.include?(basename) }
        end

      refute_includes(indexes, nil)
      assert_equal(indexes.sort, indexes)
    end
  end

  private

  def router(
    match: Match.new(
      Page,
      [Layout],
      {id: "42"},
      Route.new("app:/pages/posts/+page.haml", ["app:/pages/+layout.haml"]),
      {}
    ),
    not_found: nil,
    error: nil
  )
    router = Module.new
    router.define_singleton_method(:match) { |_path| match }
    router.define_singleton_method(:not_found) { |_path| not_found }
    router.define_singleton_method(:error) { |_path| error }
    exports = Module.new
    exports.const_set(:Default, router)
    root_exports = Module.new
    root_exports.const_set(:Default, Root)

    Mayu::Klenod::Router.new(Provider.new(exports, root_exports))
  end
end
