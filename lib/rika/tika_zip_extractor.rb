# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'pathname'
require 'securerandom'

module Rika
  # This error class reports the inability to load the Tika jar file(s).
  class TikaLoadError < RuntimeError; end

  # Extracts and caches Tika distribution zip files.
  class TikaZipExtractor
    # Serializes in-process zip extraction so concurrent threads do not collide.
    EXTRACT_MUTEX = Mutex.new

    # Marker written inside an extracted cache directory once extraction and validation succeed.
    COMPLETE_MARKER = '.rika_extracted'

    # Extracts a Tika distribution zip file to the cache directory, unless already extracted and valid.
    # If a block is given, it validates both cached directories and newly extracted temp directories;
    # a cache that fails validation is re-extracted under a cross-process lock, and an invalid zip is not cached.
    #
    # @param [String] zip_filespec absolute filespec of the zip file
    # @yield [String] optional validation block receiving an extracted directory (raises TikaLoadError if invalid)
    # @return [String] directory into which the zip file was extracted
    def self.extract(zip_filespec, &validator)
      digest = Digest::SHA256.file(zip_filespec).hexdigest[0, 16]
      base_name = "#{File.basename(zip_filespec, '.*')}-#{digest}"
      dest_dir = File.join(cache_dir, base_name)
      return dest_dir if cache_valid?(dest_dir, &validator)

      with_extraction_lock(base_name) do
        return dest_dir if cache_valid?(dest_dir, &validator)

        extract_into_cache(zip_filespec, dest_dir, &validator)
      end
      dest_dir
    rescue SystemCallError, IOError => e
      raise TikaLoadError, "Unable to cache extracted zip '#{zip_filespec}': #{e.message}"
    end

    # @return [String] absolute path of the directory in which extracted Tika distributions are cached
    def self.cache_dir
      base = env_value('RIKA_CACHE_DIR')
      return File.expand_path(base) if base

      xdg = env_value('XDG_CACHE_HOME')
      xdg = nil unless xdg && Pathname.new(xdg).absolute?
      xdg ||= File.join(Dir.home, '.cache')
      File.expand_path(File.join(xdg, 'rika'))
    end

    private_class_method def self.cache_valid?(dest_dir)
      return false unless File.file?(File.join(dest_dir, COMPLETE_MARKER))
      return true unless block_given?

      yield dest_dir
      true
    rescue TikaLoadError
      false
    end

    private_class_method def self.with_extraction_lock(base_name)
      EXTRACT_MUTEX.synchronize do
        FileUtils.mkdir_p(cache_dir, mode: 0o700)
        lock_path = File.join(cache_dir, "#{base_name}.lock")
        File.open(lock_path, File::RDWR | File::CREAT, 0o644) do |lock_file|
          lock_file.flock(File::LOCK_EX)
          yield
        end
      end
    end

    private_class_method def self.extract_into_cache(zip_filespec, dest_dir)
      suffix = "#{Process.pid}-#{SecureRandom.hex(8)}"
      tmp_dir = "#{dest_dir}.tmp-#{suffix}"
      old_dir = "#{dest_dir}.old-#{suffix}"
      unzip(zip_filespec, tmp_dir)
      yield tmp_dir if block_given?
      File.write(File.join(tmp_dir, COMPLETE_MARKER), '')
      File.rename(dest_dir, old_dir) if File.exist?(dest_dir) || File.symlink?(dest_dir)
      File.rename(tmp_dir, dest_dir)
    ensure
      FileUtils.rm_rf([tmp_dir, old_dir])
    end

    private_class_method def self.unzip(zip_filespec, dest_dir)
      dest_root = File.expand_path(dest_dir)
      FileUtils.mkdir_p(dest_root)
      zip = java.util.zip.ZipFile.new(zip_filespec)
      begin
        zip.entries.each { |entry| extract_entry(zip, entry, dest_root) }
      ensure
        zip.close
      end
    rescue java.io.IOException => e
      raise TikaLoadError, "Unable to extract zip file '#{zip_filespec}': #{e.message}"
    end

    private_class_method def self.extract_entry(zip, entry, dest_root)
      target = File.expand_path(entry.name, dest_root)
      return if entry.directory? && target == dest_root

      unless target.start_with?("#{dest_root}#{File::SEPARATOR}")
        raise TikaLoadError, "Unsafe path in zip file: #{entry.name}"
      end

      if entry.directory?
        FileUtils.mkdir_p(target)
      else
        copy_zip_entry(zip, entry, target)
      end
    end

    private_class_method def self.copy_zip_entry(zip, entry, target)
      FileUtils.mkdir_p(File.dirname(target))
      input = zip.get_input_stream(entry)
      begin
        java.nio.file.Files.copy(
          input,
          java.nio.file.Paths.get(target),
          java.nio.file.StandardCopyOption::REPLACE_EXISTING
        )
      ensure
        input.close
      end
    end

    private_class_method def self.env_value(name)
      value = ENV[name]&.strip
      value.nil? || value.empty? ? nil : value
    end
  end
end
