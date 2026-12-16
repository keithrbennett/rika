# frozen_string_literal: true

require_relative '../spec_helper'
require_relative '../../scripts/release/release_metadata'

RSpec.describe Rika::Release::ReleaseMetadata do
  it 'can read the real version and release notes' do
    root = described_class::ROOT
    version = described_class.version_from(root.join(described_class::VERSION_FILE).read)
    notes = root.join(described_class::NOTES_FILE).read(encoding: 'UTF-8')

    expect(version).to eq(Rika::VERSION)
    expect(described_class.latest_released_version(notes)).to be >= Gem::Version.new('2.2.0')
    expect(described_class.unreleased_headings(notes).size).to be <= 1
  end

  describe '.release_gem_path' do
    it 'uses the java platform suffix' do
      expect(described_class.release_gem_path('2.3.0').to_s).to eq('pkg/release/rika-2.3.0-java.gem')
    end
  end

  describe '.valid_version?' do
    %w[2.3.0 10.20.30 2.3.0.pre.1 2.3.0.rc.1].each do |version|
      it("accepts #{version}") { expect(described_class.valid_version?(version)).to be(true) }
    end

    ['02.3.0', '2.3.0.pre.01', '2.3.0+build.1', '2.3.0-rc.1', '2.3', '2.3.0.', 'v2.3.0', ''].each do |version|
      it("rejects #{version.inspect}") { expect(described_class.valid_version?(version)).to be(false) }
    end
  end

  describe '.version_from' do
    it 'returns nil unless there is exactly one VERSION assignment' do
      one = "  VERSION = '2.3.0'\n"
      expect(['', one, one * 2].map { |source| described_class.version_from(source) })
        .to eq([nil, '2.3.0', nil])
    end
  end

  describe '.release_heading?' do
    {
      "### v2.3.0\n"                                 => false,
      "### v2.3.0 (2026-12-16)\r\n"                  => true,
      "### v2.3.0 (2026-99-99)\n"                    => false,
      "### v2.3.0 (2026-02-30)\n"                    => false,
      "### v2.3.0 (Unreleased)\n"                    => false,
      "### Unreleased\n"                             => false,
      "### v2.3.0.pre.1 (2026-12-16)\n"              => false,
      "## v2.3.0 (2026-12-16)\n"                     => false,
      "<!--\n### v2.3.0 (2026-12-16)\n-->\n"         => false,
      "```\n### v2.3.0 (2026-12-16)\n```\n"          => false,
      "```\nx\n`````\n\n### v2.3.0 (2026-12-16)\n"   => true,
      "- Handle `<!--`\n\n### v2.3.0 (2026-12-16)\n" => true,
    }.each do |notes, expected|
      it "returns #{expected} for #{notes.inspect}" do
        expect(described_class.release_heading?(notes, '2.3.0')).to be(expected)
      end
    end
  end

  describe '.release_heading_index' do
    it 'returns the character offset of the finalized heading, skipping invalid dates and comments' do
      prefix = "# Release Notes — Café\n\n<!--\n### v2.3.0 (2026-12-16)\n-->\n\n### v2.3.0 (2026-99-99)\n\n"
      notes = "#{prefix}### v2.3.0 (2026-12-16)\n\n* Change\n"
      expect(described_class.release_heading_index(notes, '2.3.0')).to eq(prefix.length)
    end

    it 'returns nil when no valid finalized heading exists' do
      expect(described_class.release_heading_index("### v2.3.0 (2026-02-30)\n", '2.3.0')).to be_nil
      expect(described_class.release_heading_index("### v2.3.0 (Unreleased)\n", '2.3.0')).to be_nil
    end
  end

  describe '.release_section_content?' do
    {
      ''                              => false,
      "#### Breaking\n"               => false,
      "<!--\n* TODO\n-->\n"           => false,
      "*\n- [ ]\n1.\n"                => false,
      "---\n"                         => false,
      "```\n\n```\n"                  => false,
      "* A change\n"                  => true,
      "#### Breaking\n\n* A change\n" => true,
      "```\n### not a heading\n```\n" => true,
    }.each do |body, expected|
      it "returns #{expected} for a section with #{body.inspect}" do
        notes = "### v2.3.0 (2026-12-16)\n\n#{body}\n### v2.2.0\n\n* Old\n"
        expect(described_class.release_section_content?(notes, '2.3.0')).to be(expected)
      end
    end

    it 'returns false when the release heading has an impossible date' do
      notes = "### v2.3.0 (2026-02-30)\n\n* A change\n"
      expect(described_class.release_section_content?(notes, '2.3.0')).to be(false)
    end
  end

  describe '.unreleased_headings' do
    it 'recognizes both versioned and unversioned unreleased headings' do
      expect(described_class.unreleased_headings("### v2.3.0 (Unreleased)\n").map(&:first)).to eq(['2.3.0'])
      expect(described_class.unreleased_headings("### Unreleased\n").map(&:first)).to eq([nil])
    end
  end

  describe '.latest_released_version' do
    it 'ignores unreleased headings, invalid-date headings, and ones in comments and code' do
      notes = "### v2.4.0 (Unreleased)\n\n<!--\n### v9.0.0\n-->\n```\n### v8.0.0\n```\n" \
              "### v3.0.0 (2026-99-99)\n### v2.5.0 (2026-02-30)\n" \
              "### v4.0.0 - (2026-02-30)\n### v4.1.0 (2026-02-30)extra\n" \
              "### v2.1.0\n### v2.3.0 (2026-12-16)\n### v2.0.3\n"
      expect(described_class.latest_released_version(notes)).to eq(Gem::Version.new('2.3.0'))
    end

    it 'still counts legacy undated release headings' do
      expect(described_class.latest_released_version("### v2.2.0\n\n* Old\n")).to eq(Gem::Version.new('2.2.0'))
    end

    it 'returns nil when there are none' do
      expect(described_class.latest_released_version("### v2.3.0 (Unreleased)\n")).to be_nil
      expect(described_class.latest_released_version("### Unreleased\n")).to be_nil
    end
  end

  describe '.invalid_release_date?' do
    it 'is true only for a heading with a date-shaped tail that is not a real calendar date' do
      expect(described_class.invalid_release_date?("### v2.3.0 (2026-02-30)\n", '2.3.0')).to be(true)
      expect(described_class.invalid_release_date?("### v2.3.0 (2026-99-99)\n", '2.3.0')).to be(true)
      expect(described_class.invalid_release_date?("### v2.3.0 (2026-12-16)\n", '2.3.0')).to be(false)
      expect(described_class.invalid_release_date?("### v2.3.0\n", '2.3.0')).to be(false)
    end
  end
end
