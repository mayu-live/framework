# frozen_string_literal: true

module Mayu
  module Build
    class Configuration
      DEFAULT_ENTRYPOINTS = %w[root.haml virtual:router virtual:mayu/favicon].freeze
      # Bundled when present in the source dir. Apps without them still build.
      OPTIONAL_ENTRYPOINTS = ["robots.txt", Klenod::HOOKS_ENTRY].freeze
      DEFAULT_ASSET_BASE = "/.mayu/assets/"

      attr_reader :root,
        :mode,
        :source_dir,
        :pages_dir,
        :entrypoints,
        :base,
        :assets_dir,
        :output,
        :plugins

      def initialize(
        root:,
        mode: :development,
        source_dir: Klenod::SOURCE_DIR,
        pages_dir: "pages",
        entrypoints: DEFAULT_ENTRYPOINTS,
        base: DEFAULT_ASSET_BASE,
        assets_dir: Klenod::ASSETS_DIR,
        output: Klenod::BUNDLE_FILENAME,
        plugins: nil
      )
        @root = File.expand_path(root)
        @mode = mode.to_sym
        @source_dir = source_dir
        @pages_dir = pages_dir
        @entrypoints = Array(entrypoints).dup.freeze
        @base = base
        @assets_dir = assets_dir
        @output = output
        @plugins = plugins || default_plugins
      end

      def source_path = expand(source_dir)
      def assets_path = expand(assets_dir)
      def output_path = expand(output)

      def bundle_entrypoints
        present = OPTIONAL_ENTRYPOINTS.select do |entry|
          File.file?(File.join(source_path, entry))
        end

        [*entrypoints, *present].uniq
      end

      def context(**overrides)
        ::Klenod::Build::Context.new(
          source_dir: source_path,
          mode:,
          base:,
          plugins:,
          namespace: Mayu::ModuleNamespace,
          **overrides
        )
      end

      def development_provider(**overrides)
        DevelopmentProvider.new(context(**overrides), assets_dir: assets_path)
      end

      # `chunk_css` joins the stylesheets each page loads into chunks, so a
      # page loads fewer files. A chunk may make a page load up to
      # `max_extra_bytes` of CSS it does not use. Only build mode chunks.
      def build(
        output: output_path,
        assets_dir: assets_path,
        chunk_css: true,
        max_extra_bytes: ::Klenod::Build::AssetChunker::DEFAULT_MAX_EXTRA_BYTES,
        **overrides,
        &reporter
      )
        context = context(**overrides)
        entrypoints = bundle_entrypoints
        pages = (chunk_css && mode == :build) ? page_asset_groups : nil
        reporter&.call(:collecting_bundle, entrypoints:)
        bundle = context.graph.bundle(
          entrypoints:,
          asset_groups: pages&.map(&:last),
          max_extra_bytes:
        )
        reporter&.call(:bundle_collected, bundle:, assets: context.assets.values)

        if pages
          reporter&.call(
            :css_chunked,
            pages: pages.map { |label, module_ids| [label, bundle.assets_for_module(module_ids, type: :css)] }
          )
        end

        if assets_dir
          reporter&.call(:materializing_assets, assets_dir:)
          context.write_assets(assets_dir) do |status, asset, path|
            reporter&.call(:asset_materialized, status:, asset:, path:)
          end
        else
          context.wait_for_assets
        end

        reporter&.call(:writing_bundle, output:)
        FileUtils.mkdir_p(File.dirname(output))
        File.binwrite(output, ::Klenod::Runtime::BundleFormat.dump(bundle))
        reporter&.call(:bundle_written, output:)
        bundle
      end

      def runtime_provider(bundle_path: output_path)
        Klenod::RuntimeProvider.load(
          bundle_path,
          source_root: source_path,
          assets_dir: assets_path
        )
      end

      def route_manifest
        router_plugin.discover(source_dir: source_path)
      end

      private

      # For each page and special view, a label and the modules whose assets
      # it loads, in render order: the document shell, its layouts, the view.
      def page_asset_groups
        manifest = route_manifest
        routes = manifest.routes.select(&:page_module_id).map { [it.path, it] }
        special_views = manifest.special_views.map { ["#{it.path} (#{it.kind})", it] }

        [*routes, *special_views].map do |label, route|
          [label, ["root.haml", *route.layout_module_ids, route.module_id]]
        end
      end

      def expand(path)
        File.expand_path(path, root)
      end

      def router_plugin
        plugins.find do |plugin|
          plugin.is_a?(::Klenod::Build::Plugins::RouterPlugin::Plugin)
        end || raise("Klenod configuration does not include RouterPlugin")
      end

      # Builds drop the component path from generated names. The hash comes
      # from the stylesheet source, so names stay unique across files, and
      # [local] goes first because a hash may start with a digit. Tags use a
      # different separator than classes so `button` and `.button` differ.
      def css_name_patterns
        return {} unless mode == :build

        {
          class_pattern: "[local]_[hash]",
          tag_pattern: "[local]-[hash]",
          variable_pattern: "[local]_[hash]"
        }
      end

      def default_plugins
        ::Klenod::Build::Context.default_plugins.map do |plugin|
          case plugin
          when ::Klenod::Build::Plugins::HamlPlugin::Plugin
            ::Klenod::Build::Plugins::HamlPlugin.new(
              component_base_class: "Mayu::Component::Base",
              factory: "Mayu::Runtime::H",
              event_handler: "Mayu::Runtime::H",
              variables: {
                global: "@__props",
                class: "@__context",
                instance: "@__state"
              }
            )
          when ::Klenod::Build::Plugins::MarkdownPlugin::Plugin
            ::Klenod::Build::Plugins::MarkdownPlugin.new(
              component_base_class: "Mayu::Component::Base",
              factory: "Mayu::Runtime::H"
            )
          when ::Klenod::Build::Plugins::ImagePlugin::Plugin
            ::Klenod::Build::Plugins::ImagePlugin.new(
              placeholder: {
                width: 16,
                format: "webp",
                quality: 80
              }
            )
          else
            plugin
          end
        end +
          [
            ::Klenod::Test::Plugin.new,
            ::Klenod::Build::Plugins::RouterPlugin.new(
              pages_dir:,
              route_base_class: "Mayu::Route"
            ),
            FaviconPlugin.new,
            ::Klenod::Build::Plugins::GoogleFontsPlugin.new(
              cache_path: File.join(root, ".mayu", "google_fonts")
            ),
            ::Klenod::Build::Plugins::CSSPlugin.new(**css_name_patterns),
            ::Klenod::Build::Plugins::JavaScriptPlugin.new
          ]
      end
    end
  end
end
