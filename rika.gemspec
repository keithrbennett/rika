# frozen_string_literal: true

require 'English'

lib = File.expand_path('lib', __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
require 'rika/version'

Gem::Specification.new do |gem|
  gem.name          = 'rika'
  gem.version       = Rika::VERSION
  gem.authors       = ['Richard Nyström', 'Keith Bennett']
  gem.email         = ['ricny046@gmail.com', 'keithrbennett@gmail.com']
  gem.description   = 'A JRuby wrapper for Apache Tika to extract text and metadata from files of various formats.'
  gem.summary       = 'A JRuby wrapper for Apache Tika to extract text and metadata from files of various formats.'
  gem.homepage      = 'https://github.com/keithrbennett/rika'
  # Only git-tracked files are packaged, so untracked local files cannot leak into the gem.
  gem.files = Dir.chdir(__dir__) do
    tracked = `git ls-files -z`
    # Otherwise, outside a git checkout, this would build a gem with no files. Bundler evaluates
    # this gemspec too (the Gemfile's `gemspec`), so `bundle install` and `bundle exec` also need
    # a git checkout.
    raise '`git ls-files` failed; build the gem from a git checkout' unless $CHILD_STATUS.success?

    files = tracked.split("\x0").select do |f|
      f.match?(%r{\A(lib|exe)/}) ||
        %w[EXAMPLES.md LICENSE.txt README.md RELEASE_NOTES.md rika_helper.rb].include?(f)
    end
    raise 'git tracks none of the files to package; commit or add them before building' if files.empty?

    missing_required = %w[lib/rika.rb exe/rika] - files
    unless missing_required.empty?
      raise "git does not track required gem files (#{missing_required.join(', ')}); commit or add them before building"
    end

    files
  end
  gem.bindir        = 'exe'
  gem.executables   = gem.files.grep(%r{^#{gem.bindir}/}).map { |f| File.basename(f) }
  gem.require_paths = ['lib']
  gem.add_dependency 'awesome_print', '~> 1.9', '>= 1.9.2'
  gem.platform = 'java'
  gem.license = 'MIT'
  gem.metadata['rubygems_mfa_required'] = 'true'

  # NOTE: I am excluding the Ruby version constraint because this gem runs only in JRuby, and I don't know the
  # minimum version requirement, and don't want to exclude use of any versions that might work.

  gem.post_install_message = <<~MESSAGE

    Using the rika gem requires that you:
      1) download Apache Tika from https://tika.apache.org/download.html
         (for Tika 4.x, the tika-app zip file; for Tika 2.x/3.x, the tika-app jar file)
      2) place it somewhere accessible to the running application
      3) specify its location in the TIKA_FILESPEC environment variable
         (the legacy TIKA_JAR_FILESPEC variable is also supported)

  MESSAGE
end
