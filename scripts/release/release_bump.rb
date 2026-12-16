# frozen_string_literal: true

require 'date'
require_relative 'command_execution'
require_relative 'release_metadata'

module Rika
  module Release
    # Sets the version in the code, and finalizes the release notes' unreleased heading. All
    # checks come before the first file is written.
    class ReleaseBump
      include CommandExecution

      def initialize(version, root: ReleaseMetadata::ROOT, date: Date.today)
        @version = version.to_s
        @root = root
        @date = date
      end

      def call
        abort_with('Provide a version, for example: rake "release:bump[2.3.0]"') if @version.empty?
        abort_with("Invalid release version: #{@version}") unless ReleaseMetadata.valid_version?(@version)

        version_source = read(ReleaseMetadata::VERSION_FILE)
        notes = read(ReleaseMetadata::NOTES_FILE)
        verify_version_progression!(version_source, notes)
        heading_range = verify_unreleased_heading!(notes)

        notes[heading_range] = release_headings(notes[heading_range], notes)
        # The notes are last: until their heading is finalized, this can be run again if a write
        # fails (unless it leaves a file truncated; restore that from git first).
        write(ReleaseMetadata::VERSION_FILE, ReleaseMetadata.replace_version(version_source, @version))
        write(ReleaseMetadata::NOTES_FILE, notes)

        puts "Updated #{ReleaseMetadata::VERSION_FILE} and RELEASE_NOTES.md for v#{@version}."
        warn_if_empty(notes)
        print_next_steps
      end

      private def verify_version_progression!(version_source, notes)
        current = ReleaseMetadata.version_from(version_source)
        unless current && ReleaseMetadata.valid_version?(current)
          abort_with("#{ReleaseMetadata::VERSION_FILE} does not have exactly one valid VERSION assignment")
        end

        target = Gem::Version.new(@version)
        if target < Gem::Version.new(current)
          abort_with("Target version #{@version} is older than current VERSION #{current}.")
        end

        if ReleaseMetadata.invalid_release_date?(notes, @version)
          abort_with("RELEASE_NOTES.md already has a heading for v#{@version} with an invalid date. " \
                     'Fix or remove it before bumping.')
        end

        latest = ReleaseMetadata.latest_released_version(notes)
        return unless latest && target <= latest

        abort_with("Target version #{@version} must be newer than the latest release in " \
                   "RELEASE_NOTES.md, v#{latest}.")
      end

      # Returns the heading's position in the notes.
      private def verify_unreleased_heading!(notes)
        headings = ReleaseMetadata.unreleased_headings(notes)
        unless headings.one?
          abort_with("Expected one '### vX.Y.Z (Unreleased)' or '### Unreleased' heading in " \
                     "RELEASE_NOTES.md, found #{headings.size}.")
        end

        heading_version, range = headings.first
        return range if heading_version.nil?

        base = Gem::Version.new(@version).release.to_s
        return range if heading_version == base

        abort_with("The unreleased heading in RELEASE_NOTES.md is for v#{heading_version}, not v#{base}. " \
                   "Change the heading to '### v#{base} (Unreleased)', or bump to a different version.")
      end

      # A prerelease keeps the unreleased heading, for changes after it, with its own below.
      private def release_headings(unreleased_heading, notes)
        release_heading = "### v#{@version} (#{@date.iso8601})"
        return release_heading unless Gem::Version.new(@version).prerelease?

        newline = notes.include?("\r\n") ? "\r\n" : "\n"
        "#{unreleased_heading}#{newline * 2}#{release_heading}"
      end

      private def warn_if_empty(notes)
        return if ReleaseMetadata.release_section_content?(notes, @version)

        warn "WARNING: The RELEASE_NOTES.md section for v#{@version} is empty. Add notes (or combine " \
             "those of this version's prereleases) before running bin/pre-release-check."
      end

      private def print_next_steps
        puts <<~TEXT

          Next steps (see RELEASING.md):
            git --no-pager diff
            PACKAGING=1 bundle exec rake test
            git add -u
            git commit -m 'Release version #{@version}'
            git push origin main
            bin/pre-release-check
        TEXT
      end

      # Binary, so that line endings are kept on every platform.
      private def read(path) = @root.join(path).binread.force_encoding(Encoding::UTF_8)
      private def write(path, content) = @root.join(path).binwrite(content)
    end
  end
end
