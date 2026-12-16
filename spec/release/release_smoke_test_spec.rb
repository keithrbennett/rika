# frozen_string_literal: true

require 'tmpdir'
require_relative '../spec_helper'
require_relative '../../scripts/release/release_smoke_test'

RSpec.describe Rika::Release::ReleaseSmokeTest do
  let(:tmp_dir) { Dir.mktmpdir }
  let(:gem_file) { File.join(tmp_dir, 'rika-java.gem') }

  after { FileUtils.remove_entry(tmp_dir) }

  # Builds the gem, without the files that match `without`.
  def build_gem(without: nil)
    root = Rika::Release::ReleaseMetadata::ROOT.to_s
    Dir.chdir(root) do
      spec = Gem::Specification.load('rika.gemspec').dup
      spec.files = spec.files.grep_v(without) if without
      Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) do
        Gem::Package.build(spec, true, false, gem_file)
      end
    end
  end

  def smoke_test(file = gem_file)
    capture_output(swallow_exit: true) { described_class.new(file).call }
  end

  # Needs no real gem. The checks pass, except those given a failure message.
  def stubbed_smoke_test(failures = {})
    File.write(gem_file, 'stands in for a gem; only its SHA256 is read')
    described_class.new(gem_file).tap do |script|
      allow(script).to receive_messages(
        gem_spec:            Gem::Specification.new('rika', '2.3.0'),
        stage_dependencies:  nil,
        install:             nil,
        check_docs:          nil,
        check_version:       nil,
        check_help:          nil,
        check_parse_cli:     nil,
        check_parse_library: nil,
        **failures
      )
    end
  end

  it 'passes for the gem built from this checkout', :packaging do
    build_gem
    _result, out, err = smoke_test
    expect(err).to be_empty
    expect(out).to include('Smoke test passed for rika-java.gem.')
    expect(out).not_to include('✗')
  end

  it 'fails if the gem lacks files that it needs', :packaging do
    build_gem(without: /EXAMPLES|formatters\.rb\z/)
    result, out, err = smoke_test
    expect(result).to be_a(SystemExit)
    expect(out).to include('✗ the documentation is packaged: missing or empty: EXAMPLES.md',
      '✗ rika --version shows the version')
    expect(err).to match(/ERROR: \d smoke test check\(s\) failed/)
  end

  it 'stages the dependencies, installs the gem, and passes if every check does' do
    script = stubbed_smoke_test
    expect(script).to receive(:stage_dependencies).ordered
    expect(script).to receive(:install).ordered
    expect(script).to receive(:check_docs).ordered

    result, out, err = capture_output(swallow_exit: true) { script.call }
    expect(result).not_to be_a(SystemExit)
    expect(out).to end_with("Smoke test passed for rika-java.gem.\n")
    expect(out).not_to include('✗')
    expect(err).to be_empty
  end

  it 'runs every check, then aborts if any failed' do
    script = stubbed_smoke_test(check_docs: 'no docs', check_parse_cli: 'parse failed')
    result, out, err = capture_output(swallow_exit: true) { script.call }
    expect(result).to be_a(SystemExit)
    expect(out).to end_with(<<~TEXT)
      ✗ the documentation is packaged: no docs
      ✓ rika --version shows the version
      ✓ rika --help shows the version
      ✗ rika parses a text file: parse failed
      ✓ Rika.parse works as a library
    TEXT
    expect(err).to include('ERROR: 2 smoke test check(s) failed for rika-java.gem')
  end

  it 'rejects missing and invalid gem files' do
    _result, _out, err = smoke_test
    expect(err).to include('is not a file')

    File.write(gem_file, 'not a gem')
    _result, _out, err = smoke_test
    expect(err).to include('is not a readable, valid gem')
  end

  it 'reports errors reading the gem file' do
    File.write(gem_file, '')
    [Errno::EACCES, Zlib::DataError].each do |error|
      allow(Gem::Package).to receive(:new).and_raise(error)
      _result, _out, err = smoke_test
      expect(err).to include('is not a readable, valid gem')
    end
  end

  it 'tests the gem in pkg/release by default, not the one that rake build writes' do
    root = Pathname.new(tmp_dir)
    stub_const('Rika::Release::ReleaseMetadata::ROOT', root)
    root.join('lib/rika').mkpath
    root.join('pkg').mkpath
    root.join('pkg/rika-2.3.0-java.gem').write('')
    version_file = root.join('lib/rika/version.rb')

    version_file.write("VERSION = '2.3.0'\n")
    _result, _out, err = smoke_test(nil)
    expect(err).to include('pkg/release/rika-2.3.0-java.gem not found')

    ['', "VERSION = 'abc'\n"].each do |source|
      version_file.write(source)
      _result, _out, err = smoke_test(nil)
      expect(err).to include('does not have exactly one valid VERSION')
    end
  end

  it 'clears leak-prone Ruby/Bundler vars, isolates RIKA_CACHE_DIR, and expands relative Tika paths' do
    script = described_class.new(gem_file)
    script.instance_variable_set(:@gem_home, tmp_dir)
    captured_env = nil
    success = instance_double(Process::Status, success?: true)
    allow(Open3).to receive(:capture2e) do |env, *_cmd, **_opts|
      captured_env = env
      ['ok', success]
    end
    saved = ENV.to_h
    begin
      ENV['TIKA_FILESPEC'] = '  relative/tika  '
      ENV['TIKA_JAR_FILESPEC'] = '   '
      out, ok = script.send(:run_isolated, 'ruby', '-e', 'puts :ok')
    ensure
      ENV.replace(saved)
    end

    expect([out, ok]).to eq(['ok', true])
    expect(captured_env).to include(
      'GEM_HOME'          => tmp_dir,
      'GEM_PATH'          => tmp_dir,
      'RUBYLIB'           => nil,
      'RUBYOPT'           => nil,
      'JRUBY_OPTS'        => nil,
      'RUBYGEMS_GEMDEPS'  => nil,
      'BUNDLE_GEMFILE'    => nil,
      'RIKA_OPTIONS'      => nil,
      'RIKA_CACHE_DIR'    => File.join(tmp_dir, 'tika-cache'),
      'TIKA_FILESPEC'     => File.expand_path('relative/tika'),
      'TIKA_JAR_FILESPEC' => nil
    )
  end
end
