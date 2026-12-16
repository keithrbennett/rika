# frozen_string_literal: true

require 'tmpdir'
require_relative '../spec_helper'
require_relative '../../scripts/release/release_bump'

RSpec.describe Rika::Release::ReleaseBump do
  let(:root) { Pathname.new(Dir.mktmpdir) }
  let(:version_file) { root.join('lib/rika/version.rb') }
  let(:notes_file) { root.join('RELEASE_NOTES.md') }
  let(:files) { [version_file, notes_file] }

  before do
    version_file.dirname.mkpath
    version_file.write("module Rika\n  VERSION = '2.2.0'\nend\n")
    notes_file.write("## Release Notes\n\n### v2.3.0 (Unreleased)\n\n* Café\n\n### v2.2.0\n\n* Old\n")
  end

  after { root.rmtree }

  def bump(version)
    capture_output(swallow_exit: true) do
      described_class.new(version, root: root, date: Date.new(2026, 12, 16)).call
    end
  end

  # Returns the error message after checking that no file changed.
  def rejected_bump(version)
    before = files.map(&:binread)
    result, _out, err = bump(version)
    expect(result).to be_a(SystemExit)
    expect(files.map(&:binread)).to eq(before)
    err
  end

  it 'updates the version and the release notes heading' do
    _result, out, err = bump('2.3.0')

    expect(version_file.read).to eq("module Rika\n  VERSION = '2.3.0'\nend\n")
    expect(notes_file.read(encoding: 'UTF-8'))
      .to eq("## Release Notes\n\n### v2.3.0 (2026-12-16)\n\n* Café\n\n### v2.2.0\n\n* Old\n")
    expect(out).to include("git commit -m 'Release version 2.3.0'", 'bin/pre-release-check')
    expect(err).to be_empty
  end

  it 'supports an unversioned ### Unreleased heading' do
    notes_file.write("## Release Notes\n\n### Unreleased\n\n* New feature\n\n### v2.2.0\n\n* Old\n")
    _result, _out, err = bump('2.3.0')

    expect(version_file.read).to eq("module Rika\n  VERSION = '2.3.0'\nend\n")
    expect(notes_file.read(encoding: 'UTF-8'))
      .to eq("## Release Notes\n\n### v2.3.0 (2026-12-16)\n\n* New feature\n\n### v2.2.0\n\n* Old\n")
    expect(err).to be_empty
  end

  it 'accepts the current VERSION, as when it was already increased' do
    version_file.write("VERSION = '2.3.0'\n")
    bump('2.3.0')
    expect(notes_file.read).to include('### v2.3.0 (2026-12-16)')
  end

  it 'keeps the unreleased heading above a prerelease, then warns that the final release is empty' do
    bump('2.3.0.pre.1')
    expect(notes_file.read(encoding: 'UTF-8'))
      .to include("### v2.3.0 (Unreleased)\n\n### v2.3.0.pre.1 (2026-12-16)\n\n* Café\n")

    _result, _out, err = bump('2.3.0')
    expect(err).to include('WARNING: The RELEASE_NOTES.md section for v2.3.0 is empty')
  end

  it 'preserves CRLF line endings' do
    files.each { |file| file.binwrite(file.binread.gsub("\n", "\r\n")) }
    bump('2.3.0.pre.1')
    expect(notes_file.binread).to include("(Unreleased)\r\n\r\n### v2.3.0.pre.1 (2026-12-16)\r\n\r\n")
    expect(files.map(&:binread)).to all(satisfy { |text| text.count("\n") == text.scan("\r\n").size })
  end

  it 'ignores an unreleased heading in a comment' do
    comment = "<!-- é\n### v2.3.0 (Unreleased)\n-->\n"
    notes_file.write(comment + notes_file.read)
    bump('2.3.0')
    expect(notes_file.read(encoding: 'UTF-8')).to start_with("#{comment}## Release Notes\n\n### v2.3.0 (2026")
  end

  [nil, ''].each do |version|
    it("rejects #{version.inspect}") { expect(rejected_bump(version)).to include('Provide a version') }
  end

  it 'rejects an invalid version' do
    expect(rejected_bump('2.3.0-rc.1')).to include('Invalid release version: 2.3.0-rc.1')
  end

  it 'rejects a version older than the current one' do
    expect(rejected_bump('2.1.9')).to include('older than current VERSION 2.2.0')
  end

  it 'rejects a version that was already released' do
    expect(rejected_bump('2.2.0')).to include('must be newer than the latest release')
  end

  it 'rejects a version that already has an invalid-date heading' do
    notes_file.write(
      "## Release Notes\n\n### v2.3.0 (Unreleased)\n\n* New\n\n### v2.3.0 (2026-02-30)\n\n* Bad\n"
    )
    expect(rejected_bump('2.3.0')).to include('already has a heading for v2.3.0 with an invalid date')
  end

  it 'rejects a version other than the one in the unreleased heading' do
    expect(rejected_bump('2.4.0')).to include('is for v2.3.0, not v2.4.0')
  end

  it 'rejects a prerelease named in the unreleased heading, which names the final version' do
    notes_file.write("### v2.3.0.pre.1 (Unreleased)\n\n* New\n")
    expect(rejected_bump('2.3.0.pre.1')).to include("Change the heading to '### v2.3.0 (Unreleased)'")
  end

  %w[lib/rika/version.rb RELEASE_NOTES.md].each do |path|
    it "can be run again after failing to write #{path}" do
      failing = described_class.new('2.3.0', root: root, date: Date.new(2026, 12, 16))
      allow(failing).to receive(:write).and_call_original
      allow(failing).to receive(:write).with(path, anything).and_raise(Errno::ENOSPC)
      expect { failing.call }.to raise_error(Errno::ENOSPC)

      result, _out, _err = bump('2.3.0')
      expect(result).not_to be_a(SystemExit)
      expect(version_file.read).to include('2.3.0')
      expect(notes_file.read).to include('### v2.3.0 (2026-12-16)')
    end
  end

  it 'rejects missing and duplicate unreleased headings' do
    heading = "### v2.3.0 (Unreleased)\n\n"
    ['', heading * 2].each do |notes|
      notes_file.write(notes)
      expect(rejected_bump('2.3.0')).to match(/Expected one .* found [02]\./)
    end
  end

  it 'rejects an unreadable current VERSION' do
    version_file.write("VERSION = '2.2'\n")
    expect(rejected_bump('2.3.0')).to include('does not have exactly one valid VERSION')
  end
end
