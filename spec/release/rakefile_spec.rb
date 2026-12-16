# frozen_string_literal: true

require 'rake'
require_relative '../spec_helper'
require_relative '../../scripts/release/release_metadata'

RSpec.describe 'Rakefile' do
  def with_rakefile
    Rake.with_application do |app|
      load Rika::Release::ReleaseMetadata::ROOT.join('Rakefile').to_s
      yield app if block_given?
    end
  end

  let(:tasks) { with_rakefile.tasks.map(&:name) }

  it 'defines the release tasks' do
    expect(tasks).to include('build', 'install', 'spec', 'rubocop', 'test',
      'release:bump', 'release:check', 'release:smoke_test', 'release:start_next')
  end

  it "does not define Bundler's release task, which publishes without the checks" do
    expect(tasks).not_to include('release')
  end

  it 'wires release:bump to ReleaseBump' do
    with_rakefile do |app|
      runner = instance_double(Rika::Release::ReleaseBump, call: nil)
      allow(Rika::Release::ReleaseBump).to receive(:new).with('2.3.0').and_return(runner)
      app['release:bump'].invoke('2.3.0')
      expect(runner).to have_received(:call)
    end
  end

  it 'wires release:check to PreReleaseCheck' do
    with_rakefile do |app|
      runner = instance_double(Rika::Release::PreReleaseCheck, call: nil)
      allow(Rika::Release::PreReleaseCheck).to receive(:new).with(no_args).and_return(runner)
      app['release:check'].invoke
      expect(runner).to have_received(:call)
    end
  end

  it 'wires release:smoke_test to ReleaseSmokeTest' do
    with_rakefile do |app|
      runner = instance_double(Rika::Release::ReleaseSmokeTest, call: nil)
      allow(Rika::Release::ReleaseSmokeTest).to receive(:new).with('tmp/test.gem').and_return(runner)
      app['release:smoke_test'].invoke('tmp/test.gem')
      expect(runner).to have_received(:call)
    end
  end

  it 'wires release:start_next to ReleaseStartNext' do
    with_rakefile do |app|
      runner = instance_double(Rika::Release::ReleaseStartNext, call: nil)
      allow(Rika::Release::ReleaseStartNext).to receive(:new).with(no_args).and_return(runner)
      app['release:start_next'].invoke
      expect(runner).to have_received(:call)
    end
  end
end
