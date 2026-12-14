# frozen_string_literal: true

# This file is the top level file for the Rika gem.
# It requires the other files in the gem and provides the top level API.
# It also provides the top level module for the gem.
require 'rika/version'
require_relative 'rika/parser'
require_relative 'rika/tika_loader'

# The top level module for the Rika gem.
module Rika
  PROJECT_URL = 'https://github.com/keithrbennett/rika'

  # Language detector implementations, in order of preference.
  # CharSoup is included with Tika 4.x+, Optimaize with Tika 2.x and 3.x.
  LANGUAGE_DETECTOR_CLASS_NAMES = %w[
    org.apache.tika.langdetect.charsoup.CharSoupLanguageDetector
    org.apache.tika.langdetect.optimaize.OptimaizeLangDetector
  ].freeze

  # Deprecated ISO 639-1 codes that java.util.Locale.getISOLanguages still returns alongside
  # their replacements. Used both to skip them when building the ISO 639-3 reverse map and to
  # normalize them if passed directly.
  DEPRECATED_ISO_639_1_CODES = {
    'iw' => 'he',
    'in' => 'id',
    'ji' => 'yi',
    'mo' => 'ro'
  }.freeze

  # Individual or withdrawn ISO 639-3 language codes where Java's Locale table does not map
  # to the desired current ISO 639-1 code (e.g. macrolanguage codes swa, yid, kom, or withdrawn mol).
  ISO_639_3_MACROLANGUAGE_OVERRIDES = {
    'swh' => 'sw', # Coastal Swahili -> Swahili
    'ydd' => 'yi', # Eastern Yiddish -> Yiddish
    'kpv' => 'kv', # Komi-Zyrian -> Komi
    'mol' => 'ro'  # Moldavian (withdrawn) -> Romanian
  }.freeze

  # Loads the Tika jar file and imports the needed Java classes.
  # @return [Module] the Rika module, for chaining
  def self.init
    return if @initialized

    Rika.raise_unless_jruby

    Rika::TikaLoader.require_tika
    import java.io.FileInputStream
    import java.net.URL
    import org.apache.tika.Tika
    import org.apache.tika.detect.DefaultDetector
    import org.apache.tika.io.TikaInputStream
    import org.apache.tika.language.detect.LanguageDetector
    import org.apache.tika.language.detect.LanguageResult
    import org.apache.tika.metadata.Metadata

    @initialized = true
    self
  end

  # Gets a ParseResult from parsing a document.
  #
  # @param [String] data_source file path or HTTP(s) URL
  # @param [Boolean] key_sort whether to sort the keys in the metadata hash, defaults to true
  # @param [Integer] max_content_length maximum content length to return, defaults to all
  # @param [Detector] detector Tika detector, defaults to DefaultDetector
  # @return [ParseResult]
  def self.parse(data_source, key_sort: true, max_content_length: -1, detector: nil)
    init
    detector ||= DefaultDetector.new
    parser = Parser.new(data_source, key_sort: key_sort, max_content_length: max_content_length, detector: detector)
    parser.parse
  end

  # @return [String] version of loaded Tika jar file
  def self.tika_version
    init
    Tika.java_class.package.implementation_version
  end

  # @param [String] text text to detect language of
  # @return [String] language of passed text, as a 2-character ISO 639-1 code where one exists,
  #   otherwise an ISO 639-3 code (or empty string if undetectable)
  def self.language(text)
    init
    language_code = tika_language_detector.detect(text.to_java_string).get_language
    iso_639_1_code(language_code)
  end

  # Tika 4.x's CharSoup detector returns ISO 639-3 (3-letter) codes, whereas Tika 2.x/3.x's
  # Optimaize returns ISO 639-1 (2-letter) codes. For consistency, returns the 2-letter code
  # where one exists, otherwise the code unchanged.
  #
  # @param [String] language_code ISO 639-1 or ISO 639-3 language code
  # @return [String] ISO 639-1 language code if available, else language_code
  def self.iso_639_1_code(language_code)
    code = language_code.to_s.split('-', 2).first.to_s
    return DEPRECATED_ISO_639_1_CODES.fetch(code, code) unless code.length == 3

    @language_code_map ||= build_iso_639_3_to_1_map
    @language_code_map.fetch(code, code)
  end

  private_class_method def self.build_iso_639_3_to_1_map
    map = java.util.Locale.getISOLanguages.each_with_object({}) do |code2, acc|
      next if DEPRECATED_ISO_639_1_CODES.key?(code2)

      acc[java.util.Locale.new(code2).getISO3Language] = code2
    rescue java.util.MissingResourceException
      next
    end
    map.merge(ISO_639_3_MACROLANGUAGE_OVERRIDES)
  end

  # @param [String] data_source file path or HTTP URL
  # @return [Array<String,Hash>] content and metadata of file at specified location
  #
  # @deprecated Instead, get a ParseResult and access the content and metadata fields.
  def self.parse_content_and_metadata(data_source, max_content_length: -1)
    init
    result = parse(data_source, max_content_length: max_content_length)
    [result.content, result.metadata]
  end

  # @param [String] data_source file path or HTTP URL
  # @return [Hash] content and metadata of file at specified location
  #
  # @deprecated Instead, use a ParseResult or its to_h method.
  def self.parse_content_and_metadata_as_hash(data_source, max_content_length: -1)
    init
    result = parse(data_source, max_content_length: max_content_length)
    { content: result.content, metadata: result.metadata }
  end

  # @param [String] data_source file path or HTTP URL
  # @return [Parser] parser for resource at specified location
  #
  # @deprecated Instead, get a ParseResult and access the content field
  def self.parse_content(data_source, max_content_length: -1)
    init
    parse(data_source, max_content_length: max_content_length).content
  end

  # Regarding max_content_length, the default is set at 0 to save unnecessary processing,
  # since the content is being ignored. However, the PDF metadata "pdf:unmappedUnicodeCharsPerPage"
  # and "pdf:charsPerPage" will be absent if the max_content_length is 0, and otherwise may differ
  # depending on the number of characters read.
  #
  # @deprecated Instead, get a ParseResult and access the metadata field
  def self.parse_metadata(data_source, max_content_length: -1)
    init
    parse(data_source, max_content_length: max_content_length).metadata
  end

  # @return [Detector] Tika detector
  def self.tika_language_detector
    init
    @tika_language_detector ||= language_detector_class.new.loadModels
  end

  # @return [Class] the first available Tika language detector class in LANGUAGE_DETECTOR_CLASS_NAMES
  # @raise [NameError] if none are available
  def self.language_detector_class
    init
    LANGUAGE_DETECTOR_CLASS_NAMES.each do |class_name|
      return JavaUtilities.get_proxy_class(class_name)
    rescue NameError
      next
    end
    raise NameError, "No Tika language detector found; tried: #{LANGUAGE_DETECTOR_CLASS_NAMES.join(', ')}"
  end

  # Raise an error if not running under JRuby.
  def self.raise_unless_jruby
    unless RUBY_PLATFORM.match(/java/)
      raise "\n\n\nRika can only be run with JRuby! It needs access to the Java Virtual Machine.\n\n\n"
    end
  end
end
