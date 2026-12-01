# frozen_string_literal: true

require_relative 'lib/mongory/version'

Gem::Specification.new do |spec|
  spec.name = 'mongory'
  spec.version = Mongory::VERSION
  spec.authors = ['koten0224']
  spec.email = ['koten0224@gmail.com']

  spec.summary = 'MongoDB-like in-memory query DSL for Ruby'
  spec.description = 'A Mongo-like in-memory query DSL for Ruby'
  spec.homepage = 'https://mongoryhq.github.io/mongory-rb/'
  spec.license = 'MIT'
  spec.required_ruby_version = '>= 2.6.0'

  spec.metadata['allowed_push_host'] = 'https://rubygems.org'
  spec.metadata['rubygems_mfa_required'] = 'true'
  spec.metadata['homepage_uri'] = spec.homepage
  spec.metadata['source_code_uri'] = 'https://github.com/mongoryhq/mongory-rb'
  spec.metadata['changelog_uri'] = 'https://github.com/mongoryhq/mongory-rb/blob/main/CHANGELOG.md'

  # Specify which files should be added to the gem when it is released.
  # The `git ls-files -z` loads the files in the RubyGem that have been added into git.
  spec.files = Dir.chdir(__dir__) do
    `git ls-files -z`.split("\x0").reject do |f|
      (File.expand_path(f) == __FILE__) ||
        f.start_with?(*%w(bin/ test/ spec/ features/ .git .github appveyor Gemfile))
    end
  end
  spec.bindir = 'exe'
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ['lib']

  # When building a native/platform gem, ship only compiled ABI binaries and bound required_ruby_version
  # so unsupported future Ruby minor versions cleanly fall back to the source gem.
  if ENV['NATIVE_BUILD'] == '1'
    plat = ENV['RCD_PLATFORM'].to_s
    spec.extensions = []
    spec.files.reject! { |f| f.start_with?('ext/') }
    spec.files += Dir['lib/core/*/*.{so,bundle,dll}']
    spec.platform =
      case plat
      when /x86_64-linux-musl/  then Gem::Platform.new('x86_64-linux-musl')
      when /aarch64-linux-musl/ then Gem::Platform.new('aarch64-linux-musl')
      when /x86_64-linux/       then Gem::Platform.new('x86_64-linux')
      when /aarch64-linux/      then Gem::Platform.new('aarch64-linux')
      when /x64-mingw-ucrt/     then Gem::Platform.new('x64-mingw-ucrt')
      when /x64-mingw32/        then Gem::Platform.new('x64-mingw32')
      when /arm64-darwin/       then Gem::Platform.new('arm64-darwin')
      when /x86_64-darwin/      then Gem::Platform.new('x86_64-darwin')
      else                           Gem::Platform::CURRENT
      end
    spec.required_ruby_version =
      case plat
      when /x64-mingw32/    then ['>= 3.0.0', '< 3.1.0']
      when /x64-mingw-ucrt/ then ['>= 3.1.0', '< 4.1.0']
      else                       ['>= 2.6.0', '< 4.1.0']
      end
  else
    spec.extensions = ['ext/mongory_ext/extconf.rb']
    spec.files += Dir['ext/mongory_ext/mongory-core/src/foundations/*.{c,h}']
    spec.files += Dir['ext/mongory_ext/mongory-core/src/matchers/*.{c,h}']
    spec.files += Dir['ext/mongory_ext/mongory-core/include/**/*.h']
  end
end
