# frozen_string_literal: true

require 'spec_helper'
require 'rika'

describe Rika do
  it 'has a version number' do
    expect(Rika::VERSION).not_to be_nil
  end

  describe '.iso_639_1_code' do
    it 'maps common ISO 639-3 codes to ISO 639-1' do
      expect(described_class.iso_639_1_code('eng')).to eq('en')
      expect(described_class.iso_639_1_code('fra')).to eq('fr')
      expect(described_class.iso_639_1_code('deu')).to eq('de')
    end

    it 'maps Hebrew, Indonesian, and Yiddish to current (non-deprecated) ISO 639-1 codes' do
      expect(described_class.iso_639_1_code('heb')).to eq('he')
      expect(described_class.iso_639_1_code('ind')).to eq('id')
      expect(described_class.iso_639_1_code('yid')).to eq('yi')
    end

    it 'normalizes deprecated 2-letter codes to their current equivalents' do
      expect(described_class.iso_639_1_code('iw')).to eq('he')
      expect(described_class.iso_639_1_code('in')).to eq('id')
      expect(described_class.iso_639_1_code('ji')).to eq('yi')
      expect(described_class.iso_639_1_code('mo')).to eq('ro')
    end

    it 'maps CharSoup individual-language and withdrawn ISO 639-3 codes to current ISO 639-1 codes' do
      expect(described_class.iso_639_1_code('swh')).to eq('sw')
      expect(described_class.iso_639_1_code('ydd')).to eq('yi')
      expect(described_class.iso_639_1_code('kpv')).to eq('kv')
      expect(described_class.iso_639_1_code('mol')).to eq('ro')
    end

    it 'strips subtags from CharSoup labels before normalizing' do
      expect(described_class.iso_639_1_code('be-x-old')).to eq('be')
      expect(described_class.iso_639_1_code('cdo-x-rom')).to eq('cdo')
      expect(described_class.iso_639_1_code('hak-x-rom')).to eq('hak')
    end

    it 'returns unmapped 3-letter codes unchanged' do
      expect(described_class.iso_639_1_code('ast')).to eq('ast')
      expect(described_class.iso_639_1_code('zzz')).to eq('zzz')
    end

    it 'returns 2-letter and empty codes unchanged' do
      expect(described_class.iso_639_1_code('en')).to eq('en')
      expect(described_class.iso_639_1_code('')).to eq('')
      expect(described_class.iso_639_1_code(nil)).to eq('')
    end
  end

  describe '.language_detector_class' do
    let(:charsoup_name) { 'org.apache.tika.langdetect.charsoup.CharSoupLanguageDetector' }
    let(:optimaize_name) { 'org.apache.tika.langdetect.optimaize.OptimaizeLangDetector' }

    it 'returns CharSoup when available' do
      fake_class = Class.new
      allow(JavaUtilities).to receive(:get_proxy_class).with(charsoup_name).and_return(fake_class)

      expect(described_class.language_detector_class).to eq(fake_class)
    end

    it 'falls back to Optimaize when CharSoup is unavailable' do
      fake_class = Class.new
      allow(JavaUtilities).to receive(:get_proxy_class).with(charsoup_name).and_raise(NameError)
      allow(JavaUtilities).to receive(:get_proxy_class).with(optimaize_name).and_return(fake_class)

      expect(described_class.language_detector_class).to eq(fake_class)
    end

    it 'raises NameError when no language detector class is available' do
      allow(JavaUtilities).to receive(:get_proxy_class).and_raise(NameError)

      expect { described_class.language_detector_class }
        .to raise_error(NameError, /No Tika language detector found/)
    end
  end
end
