# frozen_string_literal: true

require 'digest'
require 'fileutils'
require_relative 'command_execution'
require_relative 'release_metadata'

module Rika
  module Release
    # Checks that main is ready to release, runs RuboCop and the test suite, builds the gem once,
    # and prints the commands that finish the release. It never tags, pushes, or publishes.
    # See RELEASING.md.
    class PreReleaseCheck
      include CommandExecution

      def initialize(root: ReleaseMetadata::ROOT)
        @root = root
      end

      def call
        $stdout.sync = true
        Dir.chdir(@root) do
          verify_git_clean!
          puts '✓ Git working tree is clean'

          @version = fetch_version
          @tag = "v#{@version}"
          @gem_path = ReleaseMetadata.release_gem_path(@version).to_s
          puts "✓ Preparing release for version #{@version}"

          verify_branch!
          puts '✓ On main branch'

          verify_sync!
          puts '✓ Local branch is in sync with origin/main'

          verify_tag_new!
          puts "✓ Tag #{@tag} does not yet exist"

          verify_release_notes!
          puts "✓ Release notes found for #{@tag}"

          FileUtils.rm_f(@gem_path)
          run_checks!
          puts '✓ RuboCop and RSpec passed'

          verify_unchanged!
          build_gem!
          verify_unchanged!(remove_gem_on_failure: true)
          puts '✓ Gem built successfully'
          print_next_steps
        end
      end

      private def verify_git_clean!
        return if run_command(%w[git status --porcelain]).empty?

        abort_with('Uncommitted changes present. Commit or stash them, then run this again.')
      end

      private def fetch_version
        version = ReleaseMetadata.version_from(read(ReleaseMetadata::VERSION_FILE))
        return version if version && ReleaseMetadata.valid_version?(version)

        abort_with("#{ReleaseMetadata::VERSION_FILE} does not have exactly one valid VERSION assignment")
      end

      private def verify_release_notes!
        notes = read(ReleaseMetadata::NOTES_FILE)
        if ReleaseMetadata.invalid_release_date?(notes, @version)
          abort_with("The RELEASE_NOTES.md heading for #{@tag} has an invalid date. Fix it to a " \
                     "valid '### #{@tag} (YYYY-MM-DD)' date, then commit and push.")
        end
        unless ReleaseMetadata.release_heading?(notes, @version)
          # release:bump would reject an undated heading's version as already released.
          if ReleaseMetadata.latest_released_version(notes) == Gem::Version.new(@version)
            abort_with("The RELEASE_NOTES.md heading for #{@tag} has no valid '(YYYY-MM-DD)' date. " \
                       "Change it to '### #{@tag} (YYYY-MM-DD)', then commit and push.")
          end
          abort_with("RELEASE_NOTES.md has no finalized '### #{@tag} (YYYY-MM-DD)' heading. Run " \
                     "`bundle exec rake \"release:bump[#{@version}]\"` (or the version you want to " \
                     'release), then commit and push.')
        end
        unless ReleaseMetadata.release_section_content?(notes, @version)
          abort_with("The RELEASE_NOTES.md section for #{@tag} is empty (subheadings, comments, and " \
                     'empty list items do not count). Add notes, or combine those of its prereleases.')
        end
        return unless ReleaseMetadata.unreleased_content?(notes)

        warn "WARNING: RELEASE_NOTES.md has notes under an '(Unreleased)' heading; " \
             "check whether they belong in #{@tag}."
      end

      private def verify_branch!
        return if run_command(%w[git rev-parse --abbrev-ref HEAD]) == 'main'

        abort_with('Releases must be cut from the main branch.')
      end

      private def verify_sync!
        run_command(%w[git fetch origin --tags])
        @head_sha = run_command(%w[git rev-parse HEAD])
        remote = run_command(%w[git rev-parse origin/main])
        return if @head_sha == remote

        case run_command(%w[git merge-base HEAD origin/main])
        when @head_sha then abort_with('Local main is behind origin. Pull before releasing.')
        when remote then abort_with('Local main is ahead of origin. Push before releasing.')
        else abort_with('Local main has diverged from origin. Reconcile before releasing.')
        end
      end

      private def verify_tag_new!
        return if run_command(['git', 'tag', '-l', @tag]).empty?

        abort_with("Tag #{@tag} already exists. Bump the version before releasing.")
      end

      private def run_checks!
        run_interactive(%w[bundle exec rubocop])
        run_interactive(%w[bundle exec rspec], { 'PACKAGING' => '1' })
      end

      # Running the checks or building the gem can take time, during which git state could have changed.
      private def verify_unchanged!(remove_gem_on_failure: false)
        succeeded = false
        verify_git_clean!
        run_command(%w[git fetch origin --tags])
        %w[HEAD origin/main].each do |ref|
          sha = run_command(['git', 'rev-parse', ref])
          next if sha == @head_sha

          abort_with("#{ref} moved from #{@head_sha} to #{sha} during the checks or build. Run this again.")
        end
        verify_tag_new!
        succeeded = true
      ensure
        FileUtils.rm_f(@gem_path) if remove_gem_on_failure && @gem_path && !succeeded
      end

      private def build_gem!
        succeeded = false
        FileUtils.mkdir_p(File.dirname(@gem_path))
        FileUtils.rm_f(@gem_path)
        run_interactive(['gem', 'build', 'rika.gemspec', '--output', @gem_path])
        abort_with("#{@gem_path} was not built.") unless File.file?(@gem_path)
        succeeded = true
      ensure
        FileUtils.rm_f(@gem_path) if @gem_path && !succeeded
      end

      private def print_next_steps
        puts <<~TEXT

          #{@gem_path} is the release artifact; do not rebuild it.

            Built from commit: #{@head_sha}
            SHA256: #{Digest::SHA256.file(@gem_path).hexdigest}

          To finish the release, run (see RELEASING.md):

            bundle exec rake release:smoke_test
            git tag -a #{@tag} -m 'Version #{@version}' #{@head_sha}
            git push origin #{@tag}
            shasum -a 256 #{@gem_path}
            gem push #{@gem_path}
        TEXT
      end

      private def read(path) = File.read(path, encoding: 'UTF-8')
    end
  end
end
