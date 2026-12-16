# frozen_string_literal: true

require_relative 'tika_zip_extractor'

# Loads Apache Tika from the location specified in the TIKA_FILESPEC environment variable
# (or, for backward compatibility, the legacy TIKA_JAR_FILESPEC environment variable).
#
# TIKA_FILESPEC may point to any of the following:
#
# * Tika 4.x distribution zip file (e.g. tika-app-4.3.0.zip, as downloaded from the Tika site).
#   It is extracted (once) to a cache directory, and the jar files in it are loaded.
# * Directory containing an unzipped Tika 4.x distribution (i.e. containing tika-app-*.jar and lib/).
# * tika-app jar file. For Tika 2.x/3.x this is a self contained "fat" jar.
#   For Tika 4.x it is a thin jar whose manifest Class-Path refers to jars in an adjacent lib/ directory,
#   so the jar must not be separated from that directory.

module Rika
  # This class handles the loading of the Apache Tika Java jar file(s).
  # It is not intended to be instantiated. Instead, call the only public class method, `require_tika`.
  class TikaLoader
    TIKA_APP_JAR_GLOB = 'tika-app-*.jar'

    # Environment variable specifying the Tika location.
    ENV_VAR_NAME = 'TIKA_FILESPEC'

    # Legacy environment variable, used if ENV_VAR_NAME is not set.
    LEGACY_ENV_VAR_NAME = 'TIKA_JAR_FILESPEC'

    # @return [String] absolute filespec of the loaded tika-app jar file
    # @raise [TikaLoadError] if the Tika jar file(s) cannot be loaded
    def self.require_tika
      tika_filespec = specified_tika_filespec
      abs_tika_filespec = File.absolute_path(tika_filespec)

      begin
        app_jar = tika_app_jar_for(abs_tika_filespec)
        jar_files_to_load(app_jar).each { |jar| require jar }
        app_jar
      rescue LoadError, TikaLoadError, SystemCallError, IOError => e
        message = "Unable to load Tika jar file from '#{tika_filespec}'."
        message += "\nAbsolute filespec is '#{abs_tika_filespec}'." if tika_filespec != abs_tika_filespec
        message += "\n#{e.message}"
        raise TikaLoadError, message
      end
    end

    # Gets the Tika filespec from the TIKA_FILESPEC environment variable, or if that is not set,
    # from the legacy TIKA_JAR_FILESPEC environment variable. Warns if both are set to different values.
    #
    # @return [String] Tika filespec from the environment
    # @raise [TikaLoadError] if the Tika filespec was not specified
    private_class_method def self.specified_tika_filespec
      filespec = env_value(ENV_VAR_NAME)
      legacy_filespec = env_value(LEGACY_ENV_VAR_NAME)

      if filespec && legacy_filespec && filespec != legacy_filespec
        warn "Rika: both #{ENV_VAR_NAME} ('#{filespec}') and #{LEGACY_ENV_VAR_NAME} ('#{legacy_filespec}') " \
             "are set; using #{ENV_VAR_NAME}."
      end

      filespec ||= legacy_filespec
      unless filespec
        raise TikaLoadError, "Environment variable #{ENV_VAR_NAME} (or the legacy #{LEGACY_ENV_VAR_NAME}) is not set."
      end

      filespec
    end

    # @param [String] name environment variable name
    # @return [String, nil] the variable's value, or nil if it is unset or blank
    private_class_method def self.env_value(name)
      value = ENV[name]&.strip
      value.nil? || value.empty? ? nil : value
    end

    # @param [String] filespec absolute filespec of a tika-app jar, a Tika distribution zip, or a directory
    # @return [String] absolute filespec of the tika-app jar file
    # @raise [TikaLoadError] if no tika-app jar file can be found
    private_class_method def self.tika_app_jar_for(filespec)
      raise TikaLoadError, 'File or directory not found.' unless File.exist?(filespec)

      if File.directory?(filespec)
        find_tika_app_jar_in_dir(filespec)
      elsif filespec.downcase.end_with?('.zip')
        extracted_dir = TikaZipExtractor.extract(filespec) { |dir| validate_extracted_dir(dir) }
        find_tika_app_jar_in_dir(extracted_dir)
      else
        filespec
      end
    end

    # Validates that an extracted Tika directory has a readable tika-app jar and readable Class-Path jar manifests.
    private_class_method def self.validate_extracted_dir(dir)
      jar_files_to_load(find_tika_app_jar_in_dir(dir))
    end

    # @param [String] dir directory expected to contain a tika-app jar file
    # @return [String] absolute filespec of the tika-app jar file
    # @raise [TikaLoadError] if there is not exactly one tika-app jar in the directory
    private_class_method def self.find_tika_app_jar_in_dir(dir)
      jars = Dir.glob(TIKA_APP_JAR_GLOB, base: dir).map { |f| File.join(dir, f) }
      if jars.empty?
        # zip with a top level directory
        jars = Dir.glob(File.join('*', TIKA_APP_JAR_GLOB), base: dir).map { |f| File.join(dir, f) }
      end
      case jars.size
      when 1 then jars.first
      when 0 then raise TikaLoadError, "No #{TIKA_APP_JAR_GLOB} file found in '#{dir}'."
      else raise TikaLoadError, "Multiple #{TIKA_APP_JAR_GLOB} files found in '#{dir}': #{jars.join(', ')}."
      end
    end

    # Returns the tika-app jar plus any jars listed in its manifest's Class-Path (Tika 4.x+).
    # JRuby's `require` of a jar does not follow the manifest Class-Path, so those jars must be loaded explicitly.
    #
    # @param [String] app_jar absolute filespec of the tika-app jar file
    # @return [Array<String>] absolute filespecs of the jars to load
    # @raise [TikaLoadError] if any jar referenced by the manifest Class-Path is missing or unreadable as a jar
    private_class_method def self.jar_files_to_load(app_jar)
      jar_dir = File.dirname(app_jar)
      class_path_jars = manifest_class_path(app_jar).map { |entry| File.expand_path(entry, jar_dir) }
      missing = class_path_jars.reject { |jar| File.file?(jar) }
      unless missing.empty?
        detail = if missing.size == class_path_jars.size
          'Tika 4.x+ tika-app jars are not self-contained and require the companion jars ' \
            "referenced by the manifest (e.g. '#{missing.first}' is missing)."
        else
          "Missing required jar file(s) referenced by the manifest (e.g. '#{missing.first}')."
        end
        raise TikaLoadError, <<~MESSAGE.chomp
          #{detail}
          Set #{ENV_VAR_NAME} to the Tika distribution zip file or its unzipped directory.
        MESSAGE
      end

      class_path_jars.each { |jar| manifest_class_path(jar) }
      [app_jar] + class_path_jars
    end

    # @param [String] jar_filespec jar file to inspect
    # @return [Array<String>] Class-Path entries from the jar's manifest, or empty array if none
    private_class_method def self.manifest_class_path(jar_filespec)
      jar_file = java.util.jar.JarFile.new(jar_filespec)
      begin
        class_path = jar_file.manifest&.main_attributes&.get_value('Class-Path')
        class_path.to_s.split
      ensure
        jar_file.close
      end
    rescue java.io.IOException => e
      raise TikaLoadError, "Unable to read '#{jar_filespec}' as a jar file: #{e.message}"
    end

    # Formats an error message for printing to stderr.
    #
    # @param [String] message the error message
    # @return [String] the formatted error message
    private_class_method def self.formatted_error_message(message)
      banner = '!' * 79 # message.length
      <<~MESSAGE

        #{banner}
        #{message}
        #{banner}

      MESSAGE
    end

    # Prints an error message to stderr and exits with a non-zero exit code.
    private_class_method def self.print_message_and_exit(message)
      warn formatted_error_message(message)
      exit 1
    end
  end
end
