# Reads the files of this app for the App tree demo. Paths are relative to
# the app's root, such as "app/pages/+page.haml".
module AppFiles
  ROOT = File.expand_path("../..", __dir__)
  TOP = "app"
  IGNORED = %w[.claude .DS_Store].freeze

  extend self

  # The path without any "..", or nil when it points outside of the app
  # directory. Paths from the URL have to go through this.
  def resolve(path)
    path = path.to_s
    return if path.include?("\0")

    resolved = File.expand_path(path, "/").delete_prefix("/")
    resolved if resolved == TOP || resolved.start_with?("#{TOP}/")
  end

  def absolute(path) = File.join(ROOT, path)

  def file?(path) = File.file?(absolute(path))

  def directory?(path) = File.directory?(absolute(path))

  # The paths in a directory, directories first.
  def entries(path)
    Dir
      .children(absolute(path))
      .difference(IGNORED)
      .sort
      .map { File.join(path, it) }
      .partition { directory?(it) }
      .then { |directories, files| {directories:, files:} }
  end

  # The directory itself and every directory below it.
  def directories_below(path)
    [path, *entries(path)[:directories].flat_map { directories_below(it) }]
  end

  # The directories above a path, outermost first.
  def parents(path)
    names = path.split("/")
    (1...names.size).map { names.first(it).join("/") }
  end

  # File names contain characters such as `[` that a URL has to escape.
  def href(path = nil, view: nil)
    names = path.to_s.split("/").map { URI.encode_uri_component(it) }
    url = File.join("/demos/tree", *names)
    view ? "#{url}?view=#{view}" : url
  end

  def icon(path)
    return "folder" if directory?(path)

    case File.extname(path)
    in ".haml" | ".css" | ".rb" | ".ts" | ".tsx" | ".toml"
      "file-code"
    in ".md"
      "file-lines"
    in ".png" | ".jpg" | ".jpeg" | ".svg"
      "file-image"
    else
      "file"
    end
  end
end

Default = AppFiles
