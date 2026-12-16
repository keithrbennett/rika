# frozen_string_literal: true

require 'tmpdir'
require_relative '../spec_helper'
require_relative '../../scripts/release/release_start_next'

RSpec.describe Rika::Release::ReleaseStartNext do
  let(:root) { Pathname.new(Dir.mktmpdir) }
  let(:version_file) { root.join('lib/rika/version.rb') }
  let(:notes_file) { root.join('RELEASE_NOTES.md') }
  let(:files) { [version_file, notes_file] }

  before do
    version_file.dirname.mkpath
    version_file.write("module Rika\n  VERSION = '0.13.0'\nend\n")
    notes_file.write("# Release Notes\n\n### v0.13.0 (2026-12-16)\n\n* Café\n")
  end

  after { root.rmtree }

  def start_next
    capture_output(swallow_exit: true) { described_class.new(root: root).call }
  end

  def rejected_start_next
    before = files.map(&:binread)
    result, _out, err = start_next
    expect(result).to be_a(SystemExit)
    expect(files.map(&:binread)).to eq(before)
    err
  end

  it 'bumps VERSION to the next patch prerelease and inserts an unreleased heading' do
    _result, out, err = start_next

    expect(version_file.read).to eq("module Rika\n  VERSION = '0.13.1.pre'\nend\n")
    expect(notes_file.read(encoding: 'UTF-8'))
      .to eq("# Release Notes\n\n### v0.13.1 (Unreleased)\n\n### v0.13.0 (2026-12-16)\n\n* Café\n")
    expect(out).to include('0.13.1.pre', "git commit -m 'Start development on 0.13.1.pre'")
    expect(err).to be_empty
  end

  it 'preserves CRLF line endings' do
    files.each { |file| file.binwrite(file.binread.gsub("\n", "\r\n")) }
    start_next
    expect(notes_file.binread).to include("### v0.13.1 (Unreleased)\r\n\r\n### v0.13.0 (2026-12-16)\r\n")
    expect(files.map(&:binread)).to all(satisfy { |text| text.count("\n") == text.scan("\r\n").size })
  end

  it 'ignores a release heading inside a comment' do
    comment = "<!--\n### v0.12.0 (2025-01-01)\n-->\n"
    notes_file.write(comment + notes_file.read)
    start_next
    expect(notes_file.read(encoding: 'UTF-8'))
      .to start_with("#{comment}# Release Notes\n\n### v0.13.1 (Unreleased)\n\n### v0.13.0 (2026-12-16)")
  end

  it 'rejects a prerelease VERSION' do
    version_file.write("VERSION = '0.13.1.pre'\n")
    expect(rejected_start_next).to include('already a prerelease')
  end

  it 'rejects an unreadable VERSION' do
    version_file.write("VERSION = '0.13'\n")
    expect(rejected_start_next).to include('does not have exactly one valid VERSION')
  end

  it 'rejects when the current version has no finalized heading in RELEASE_NOTES.md' do
    notes_file.write("# Release Notes\n\n### v0.13.0 (Unreleased)\n\n* New\n")
    expect(rejected_start_next).to include('has no finalized heading for v0.13.0')
  end

  it 'rejects when RELEASE_NOTES.md already has an unreleased heading' do
    notes_file.write("# Release Notes\n\n### v0.14.0 (Unreleased)\n\n### v0.13.0 (2026-12-16)\n\n* Café\n")
    expect(rejected_start_next).to include("already has an '(Unreleased)' heading")
  end

  it 'rejects when the current version has an invalid-dated heading in RELEASE_NOTES.md' do
    notes_file.write("# Release Notes\n\n### v0.13.0 (2026-99-99)\n\n### v0.13.0 (2026-12-16)\n\n* Café\n")
    expect(rejected_start_next).to include('heading for v0.13.0 with an invalid date')
  end

  it 'rejects when the next patch version already has an invalid-dated heading in RELEASE_NOTES.md' do
    notes_file.write("# Release Notes\n\n### v0.13.1 (2026-99-99)\n\n### v0.13.0 (2026-12-16)\n\n* Café\n")
    expect(rejected_start_next).to include('heading for v0.13.1 with an invalid date')
  end

  it 'rejects when VERSION is not the latest release in RELEASE_NOTES.md' do
    notes_file.write("# Release Notes\n\n### v0.14.0 (2026-12-17)\n\n* Newer\n\n" \
                     "### v0.13.0 (2026-12-16)\n\n* Café\n")
    expect(rejected_start_next).to include('is not the latest release in RELEASE_NOTES.md (v0.14.0)')
  end

  it 'rejects a version without exactly three segments' do
    version_file.write("VERSION = '0.13.0.1'\n")
    notes_file.write("# Release Notes\n\n### v0.13.0.1 (2026-12-16)\n\n* Café\n")
    expect(rejected_start_next).to include('must have exactly three segments')
  end

  it 'inserts above the current version heading even if an older heading appears earlier' do
    notes_file.write("# Release Notes\n\n### v0.12.0\n\n* Older\n\n### v0.13.0 (2026-12-16)\n\n* Café\n")
    start_next
    expect(notes_file.read(encoding: 'UTF-8')).to eq(
      "# Release Notes\n\n### v0.12.0\n\n* Older\n\n" \
      "### v0.13.1 (Unreleased)\n\n### v0.13.0 (2026-12-16)\n\n* Café\n"
    )
  end

  %w[lib/rika/version.rb RELEASE_NOTES.md].each do |path|
    it "restores both files and can be run again after a partial write failure on #{path}" do
      failing = described_class.new(root: root)
      failed_once = false
      allow(failing).to receive(:write).and_call_original
      allow(failing).to receive(:write).with(path, anything) do |target, content|
        unless failed_once
          failed_once = true
          root.join(target).binwrite(content[0, 5])
          raise Errno::ENOSPC
        end
        root.join(target).binwrite(content)
      end
      expect { failing.call }.to raise_error(Errno::ENOSPC)

      result, _out, _err = start_next
      expect(result).not_to be_a(SystemExit)
      expect(version_file.read).to include('0.13.1.pre')
      expect(notes_file.read).to include('### v0.13.1 (Unreleased)')
    end
  end

  it 'does not rewrite RELEASE_NOTES.md if writing VERSION fails' do
    failing = described_class.new(root: root)
    allow(failing).to receive(:write).and_call_original
    allow(failing).to receive(:write).with('lib/rika/version.rb', /0\.13\.1\.pre/).and_raise(Errno::ENOSPC)
    expect(failing).not_to receive(:write).with('RELEASE_NOTES.md', anything)
    expect { failing.call }.to raise_error(Errno::ENOSPC)
  end

  it 'warns and re-raises the original error if rollback also fails' do
    failing = described_class.new(root: root)
    allow(failing).to receive(:write).and_call_original
    allow(failing).to receive(:write).with('RELEASE_NOTES.md', anything).and_raise(Errno::ENOSPC)
    allow(failing).to receive(:write).with('lib/rika/version.rb', /0\.13\.0/).and_raise(Errno::EACCES)
    expect { failing.call }
      .to raise_error(Errno::ENOSPC)
      .and output(%r{WARNING: Failed to restore lib/rika/version\.rb}).to_stderr
  end
end
