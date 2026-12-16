# frozen_string_literal: true

require_relative 'command_execution'
require_relative 'release_metadata'

module Rika
  module Release
    # Starts development on the next version after a release: bumps VERSION to the next patch
    # prerelease (e.g. 0.13.0 -> 0.13.1.pre) so local builds are distinct from the released gem,
    # and adds an '(Unreleased)' heading at the top of RELEASE_NOTES.md.
    class ReleaseStartNext
      include CommandExecution

      def initialize(root: ReleaseMetadata::ROOT)
        @root = root
      end

      def call
        version_source = read(ReleaseMetadata::VERSION_FILE)
        notes = read(ReleaseMetadata::NOTES_FILE)

        current = verify_ready!(version_source, notes)
        next_release = next_patch_version(current)
        next_version = "#{next_release}.pre"

        heading_index = ReleaseMetadata.release_heading_index(notes, current)
        newline = notes.include?("\r\n") ? "\r\n" : "\n"
        updated_notes = notes.dup.insert(heading_index, "### v#{next_release} (Unreleased)#{newline * 2}")

        write_updates(version_source, next_version, notes, updated_notes)

        puts "Updated #{ReleaseMetadata::VERSION_FILE} to #{next_version} and added " \
             "'### v#{next_release} (Unreleased)' to #{ReleaseMetadata::NOTES_FILE}."
        print_next_steps(next_version)
      end

      # Best-effort rollback of written files on failure so a rerun works cleanly; warns if a
      # restore itself fails so the user knows to restore from git.
      private def write_updates(version_source, next_version, original_notes, updated_notes)
        written = [[ReleaseMetadata::VERSION_FILE, version_source]]
        write(ReleaseMetadata::VERSION_FILE, ReleaseMetadata.replace_version(version_source, next_version))
        written << [ReleaseMetadata::NOTES_FILE, original_notes]
        write(ReleaseMetadata::NOTES_FILE, updated_notes)
      rescue
        written.reverse_each { |path, content| restore_quietly(path, content) }
        raise
      end

      private def restore_quietly(path, content)
        write(path, content)
      rescue => e
        warn "WARNING: Failed to restore #{path}: #{e.message}. Restore it from git."
      end

      private def verify_ready!(version_source, notes)
        current = verify_version!(version_source)
        verify_notes!(notes, current)
        current
      end

      private def verify_version!(version_source)
        current = ReleaseMetadata.version_from(version_source)
        unless current && ReleaseMetadata.valid_version?(current)
          abort_with("#{ReleaseMetadata::VERSION_FILE} does not have exactly one valid VERSION assignment")
        end
        parsed = Gem::Version.new(current)
        abort_with("Current VERSION #{current} is already a prerelease.") if parsed.prerelease?
        unless parsed.segments.size == 3
          abort_with("Current VERSION #{current} must have exactly three segments (MAJOR.MINOR.PATCH).")
        end
        current
      end

      private def verify_notes!(notes, current)
        if ReleaseMetadata.invalid_release_date?(notes, current)
          abort_with("#{ReleaseMetadata::NOTES_FILE} has a heading for v#{current} with an invalid date.")
        end
        unless ReleaseMetadata.release_heading?(notes, current)
          abort_with("#{ReleaseMetadata::NOTES_FILE} has no finalized heading for v#{current}. " \
                     'Release it before starting the next version.')
        end
        latest = ReleaseMetadata.latest_released_version(notes)
        unless latest == Gem::Version.new(current)
          abort_with("Current VERSION #{current} is not the latest release in " \
                     "#{ReleaseMetadata::NOTES_FILE} (v#{latest}).")
        end
        if ReleaseMetadata.unreleased_headings(notes).any?
          abort_with("#{ReleaseMetadata::NOTES_FILE} already has an '(Unreleased)' heading.")
        end
        next_release = next_patch_version(current)
        return unless ReleaseMetadata.invalid_release_date?(notes, next_release)

        abort_with("#{ReleaseMetadata::NOTES_FILE} already has a heading for v#{next_release} " \
                   'with an invalid date.')
      end

      private def next_patch_version(version)
        major, minor, patch = Gem::Version.new(version).segments
        "#{major}.#{minor}.#{patch + 1}"
      end

      private def print_next_steps(next_version)
        puts <<~TEXT

          Next steps (see RELEASING.md):
            git --no-pager diff
            git add -u
            git commit -m 'Start development on #{next_version}'
            git push origin main
        TEXT
      end

      # Binary, so that line endings are kept on every platform.
      private def read(path) = @root.join(path).binread.force_encoding(Encoding::UTF_8)
      private def write(path, content) = @root.join(path).binwrite(content)
    end
  end
end
