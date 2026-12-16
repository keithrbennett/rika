# frozen_string_literal: true

require 'simplecov'
SimpleCov.start { add_filter '/spec/' }

require 'rika'
require_relative 'support/output_helpers'
require_relative 'support/webrick_helper'

def fixture_path(*paths)
  File.expand_path(File.join(File.dirname(__FILE__), 'fixtures', *paths))
end

# See http://rubydoc.info/gems/rspec-core/RSpec/Core/Configuration
RSpec.configure do |config|
  # Examples tagged :packaging build the gem and install it. They check the packaging rather than
  # the code, so they run only with PACKAGING=1. To rerun failed ones with --only-failures, set it
  # too; otherwise they are left out, and the run passes.
  config.filter_run_excluding :packaging unless ENV['PACKAGING'] == '1'

  # Enable the line below if you want ", focus: true" after a test declaration to
  # denote the only tests that will be run:
  # config.filter_run :focus

  config.order = 'random'
  config.example_status_persistence_file_path = 'spec/rspec-failed-tests-control-file.txt'
  config.include TestOutputHelpers
end

# Sets the Log4j 2 level for a Tika logger. JRuby loads Tika jars into its own
# classloader, so we target Tika's LoggerContext explicitly rather than the
# default caller context.
def set_tika_logger_level(logger_name, level)
  ctx = org.apache.logging.log4j.LogManager.getContext(org.apache.tika.Tika.java_class.class_loader, false)
  cfg = ctx.getConfiguration
  logger_config = org.apache.logging.log4j.core.config.LoggerConfig.new(
    logger_name,
    org.apache.logging.log4j.Level.valueOf(level.to_s),
    true
  )
  cfg.addLogger(logger_name, logger_config)
  ctx.updateLoggers
rescue NameError
  # Tika distribution does not include Log4j 2 core; nothing to configure.
end

Rika.init
set_tika_logger_level('org.apache.tika.parser.ocr.TesseractOCRParser', :WARN)
