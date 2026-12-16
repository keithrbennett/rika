# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'open3'
require 'pathname'
require 'rbconfig'
require 'rubygems/package'
require 'tmpdir'
require 'zlib'
require_relative 'command_execution'
require_relative 'release_metadata'

module Rika
  module Release
    # Installs a built gem into a temporary gem directory and runs its executable and library API,
    # to catch packaging mistakes (such as a file or dependency missing from the gemspec) before
    # `gem push`. The directory holds only the gem and copies of the installed gems its declared
    # runtime dependencies resolve to, and GEM_PATH is limited to it. So an undeclared dependency
    # is not found, unless a declared one also depends on it or it is a default gem, which JRuby
    # always provides. Nothing outside the directory is changed.
    class ReleaseSmokeTest
      include CommandExecution

      PACKAGED_DOCS = %w[EXAMPLES.md LICENSE.txt README.md RELEASE_NOTES.md].freeze
      SAMPLE_TEXT = 'Hello from Rika smoke test'

      # gem_file defaults to the one that bin/pre-release-check builds.
      def initialize(gem_file = nil)
        @gem_file = gem_file
      end

      def call
        $stdout.sync = true
        gem_file = resolve_gem_file
        spec = gem_spec(gem_file)
        puts "Testing #{gem_file} (SHA256: #{Digest::SHA256.file(gem_file).hexdigest})"

        Dir.mktmpdir('rika-smoke') do |dir|
          @gem_home = File.realpath(dir)
          @installed_gem = File.join(@gem_home, 'gems', spec.full_name)
          @sample_file = File.join(@gem_home, 'sample.txt')
          File.write(@sample_file, "#{SAMPLE_TEXT}\n")

          stage_dependencies(spec)
          install(gem_file)
          failures = checks(spec.version).filter_map { |name, check| report(name, check.call) }
          abort_with("#{failures.size} smoke test check(s) failed for #{gem_file.basename}") if failures.any?
        end
        puts "Smoke test passed for #{gem_file.basename}."
      end

      private def resolve_gem_file
        root = ReleaseMetadata::ROOT
        if @gem_file
          path = Pathname.new(@gem_file).expand_path
          abort_with("#{path} is not a file") unless path.file?
          return path
        end

        version = ReleaseMetadata.version_from(root.join(ReleaseMetadata::VERSION_FILE).read)
        unless version && ReleaseMetadata.valid_version?(version)
          abort_with("#{ReleaseMetadata::VERSION_FILE} does not have exactly one valid VERSION assignment")
        end

        relative_path = ReleaseMetadata.release_gem_path(version)
        return root.join(relative_path) if root.join(relative_path).file?

        abort_with("#{relative_path} not found; run bin/pre-release-check first, " \
                   'or pass a gem path: rake "release:smoke_test[path.gem]"')
      end

      private def gem_spec(gem_file)
        Gem::Package.new(gem_file.to_s).spec
      rescue Gem::Package::Error, Gem::Security::Exception, ArgumentError, SystemCallError, Zlib::Error => e
        abort_with("#{gem_file} is not a readable, valid gem: #{e.message}")
      end

      # Copies the dependencies' files, compiled extensions, and specifications. Copying avoids
      # reinstalling, which would need the network and recompile native extensions. Default gems
      # are left out; they load from Ruby's own library directory.
      private def stage_dependencies(spec)
        specifications = File.join(@gem_home, 'specifications')
        FileUtils.mkdir_p(specifications)
        dependency_closure(spec).reject(&:default_gem?).each do |dep|
          [dep.full_gem_path, dep.extension_dir].select { |dir| File.directory?(dir) }.each do |dir|
            target = File.join(@gem_home, Pathname.new(dir).relative_path_from(dep.base_dir))
            FileUtils.mkdir_p(File.dirname(target))
            FileUtils.cp_r(dir, target)
          end
          FileUtils.cp(dep.loaded_from, specifications)
        end
      end

      # Includes default gems, since one could depend on a gem that is not a default gem.
      private def dependency_closure(spec, found = {})
        spec.runtime_dependencies.each do |dependency|
          dep = dependency.to_spec
          next if found.key?(dep.full_name)

          found[dep.full_name] = dep
          dependency_closure(dep, found)
        end
        found.values
      rescue Gem::MissingSpecError => e
        abort_with("A runtime dependency is not installed (run bundle install): #{e.message}")
      end

      # --install-dir: a gemrc setting such as --user-install cannot send it elsewhere.
      # --ignore-dependencies: with --install-dir, RubyGems does not resolve them to the staged
      # copies; running the gem activates them, and fails if one is missing.
      private def install(gem_file)
        out, ok = run_isolated(RbConfig.ruby, '-S', 'gem', 'install', '--local', '--no-document',
          '--ignore-dependencies', '--install-dir', @gem_home, gem_file.to_s)
        abort_with("Could not install #{gem_file.basename}:\n#{out}") unless ok
        puts "✓ Installed #{gem_file.basename} into #{@gem_home}"
      end

      # Each check returns nil on success, or a failure message.
      private def checks(version)
        {
          'the documentation is packaged'    => -> { check_docs },
          'rika --version shows the version' => -> { check_version(version) },
          'rika --help shows the version'    => -> { check_help(version) },
          'rika parses a text file'          => -> { check_parse_cli },
          'Rika.parse works as a library'    => -> { check_parse_library },
        }
      end

      private def check_docs
        missing_files(@installed_gem, PACKAGED_DOCS)
      end

      private def check_version(version)
        check_output("Rika: #{version},", 'rika', '--version')
      end

      private def check_help(version)
        check_output("Rika v#{version} ", 'rika', '--help')
      end

      private def check_parse_cli
        check_output(SAMPLE_TEXT, 'rika', '-f', 'jj', @sample_file)
      end

      private def check_parse_library
        code = 'puts Rika.parse(ARGV[0]).content.strip'
        out, ok = run_isolated(RbConfig.ruby, '-rrika', '-e', code, @sample_file)
        "expected #{SAMPLE_TEXT.inspect} in:\n#{out}" unless ok && out.include?(SAMPLE_TEXT)
      end

      private def check_output(expected, *command)
        out, ok = run_installed(*command)
        "expected #{expected.inspect} in:\n#{out}" unless ok && out.include?(expected)
      end

      private def missing_files(dir, files)
        missing = files.reject { |file| File.size?(File.join(dir, file)) }
        "missing or empty: #{missing.join(', ')}" if missing.any?
      end

      private def report(name, failure)
        puts failure ? "✗ #{name}: #{failure}" : "✓ #{name}"
        failure
      end

      private def run_installed(executable, *)
        run_isolated(RbConfig.ruby, File.join(@gem_home, 'bin', executable), *)
      end

      # Runs a command with only the temporary directory's gems, and in that directory, so that
      # this checkout's files are not picked up. Returns its output and whether it succeeded.
      private def run_isolated(*cmd)
        env = {
          'GEM_HOME'         => @gem_home,
          'GEM_PATH'         => @gem_home,
          'RUBYLIB'          => nil,
          'RUBYOPT'          => nil,
          'JRUBY_OPTS'       => nil,
          'RUBYGEMS_GEMDEPS' => nil,
          'BUNDLE_GEMFILE'   => nil,
          'RIKA_OPTIONS'     => nil,
          'RIKA_CACHE_DIR'   => File.join(@gem_home, 'tika-cache'),
        }
        %w[TIKA_FILESPEC TIKA_JAR_FILESPEC].each do |var|
          value = ENV[var]&.strip
          env[var] = value.nil? || value.empty? ? nil : File.expand_path(value)
        end
        out, status = without_bundler { Open3.capture2e(env, *cmd, chdir: @gem_home) }
        [out.strip, status.success?]
      end

      private def without_bundler(&)
        defined?(Bundler) ? Bundler.with_unbundled_env(&) : yield
      end
    end
  end
end
