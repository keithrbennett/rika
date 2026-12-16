# frozen_string_literal: true

# Only build and install: bundler/gem_tasks would also define `release`, which tags, pushes, and
# publishes without the checks in RELEASING.md.
require 'bundler/gem_helper'
require 'rspec/core/rake_task'
require_relative 'scripts/release/pre_release_check'
require_relative 'scripts/release/release_bump'
require_relative 'scripts/release/release_smoke_test'
require_relative 'scripts/release/release_start_next'

gem_helper = Bundler::GemHelper.new(__dir__)

desc 'Build the gem into pkg/ (for a release, use bin/pre-release-check instead)'
task :build do
  gem_helper.build_gem
end

desc 'Build and install the gem locally'
task :install do
  gem_helper.install_gem
end

RSpec::Core::RakeTask.new(:spec)

begin
  require 'rubocop/rake_task'
  RuboCop::RakeTask.new
rescue LoadError
  task :rubocop do
    abort 'RuboCop is not installed. Add it to your bundle and run `bundle install`.'
  end
end

desc 'Run RuboCop and the specs (PACKAGING=1 includes those that build and install the gem)'
task test: %i[rubocop spec]

task default: :spec

namespace :release do
  desc 'Set the version and finalize the unreleased heading in RELEASE_NOTES.md'
  task :bump, [:version] do |_task, args|
    Rika::Release::ReleaseBump.new(args[:version]).call
  end

  desc 'Check that main is ready to release and build the gem (same as bin/pre-release-check)'
  task :check do
    Rika::Release::PreReleaseCheck.new.call
  end

  desc 'Install the built release gem into a temporary gem directory and run its executable and API'
  task :smoke_test, [:gem_file] do |_task, args|
    Rika::Release::ReleaseSmokeTest.new(args[:gem_file]).call
  end

  desc 'Bump VERSION to the next patch .pre and add an (Unreleased) heading to RELEASE_NOTES.md'
  task :start_next do
    Rika::Release::ReleaseStartNext.new.call
  end
end
