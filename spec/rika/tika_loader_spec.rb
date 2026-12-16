# frozen_string_literal: true

require 'spec_helper'
require 'rika/tika_loader'
require 'tmpdir'

describe Rika::TikaLoader do
  # Creates a jar file, optionally with a manifest Class-Path attribute.
  def create_jar(filespec, class_path: nil)
    FileUtils.mkdir_p(File.dirname(filespec))
    manifest = java.util.jar.Manifest.new
    attributes = manifest.main_attributes
    attributes.put(java.util.jar.Attributes::Name::MANIFEST_VERSION, '1.0')
    attributes.put(java.util.jar.Attributes::Name::CLASS_PATH, class_path) if class_path
    java.util.jar.JarOutputStream.new(java.io.FileOutputStream.new(filespec), manifest).close
    filespec
  end

  # Creates a zip file containing the files in source_dir.
  def create_zip(zip_filespec, source_dir)
    zip = java.util.zip.ZipOutputStream.new(java.io.FileOutputStream.new(zip_filespec))
    Dir.glob('**/*', base: source_dir).sort.each do |relative|
      full = File.join(source_dir, relative)
      if File.directory?(full)
        zip.put_next_entry(java.util.zip.ZipEntry.new("#{relative}/"))
      else
        zip.put_next_entry(java.util.zip.ZipEntry.new(relative))
        zip.write(File.binread(full).to_java_bytes)
      end
      zip.close_entry
    end
    zip.close
    zip_filespec
  end

  # Creates a fake Tika 4.x style distribution: thin tika-app jar plus lib/ jars.
  def create_distribution(dir)
    create_jar(File.join(dir, 'lib', 'a.jar'))
    create_jar(File.join(dir, 'lib', 'b.jar'))
    create_jar(File.join(dir, 'tika-app-9.9.9.jar'), class_path: 'lib/a.jar lib/b.jar')
  end

  let(:tmp_dir) { @tmp_dir }

  around do |example|
    Dir.mktmpdir('rika-tika-loader-spec') do |dir|
      @tmp_dir = dir
      example.run
    end
  end

  describe 'resolution of the jar files to load' do
    def jars_for(filespec)
      app_jar = described_class.send(:tika_app_jar_for, filespec)
      described_class.send(:jar_files_to_load, app_jar).map { |f| File.basename(f) }
    end

    it 'loads only the jar itself when it has no manifest Class-Path (Tika 2.x/3.x fat jar)' do
      jar = create_jar(File.join(tmp_dir, 'tika-app-3.0.0.jar'))
      expect(jars_for(jar)).to eq(['tika-app-3.0.0.jar'])
    end

    it 'loads the jar and its manifest Class-Path jars (Tika 4.x thin jar)' do
      app_jar = create_distribution(tmp_dir)
      expect(jars_for(app_jar)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
    end

    it 'finds the tika-app jar when a directory is specified' do
      create_distribution(tmp_dir)
      expect(jars_for(tmp_dir)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
    end

    it 'finds the tika-app jar inside a single wrapper subdirectory' do
      wrapper_dir = File.join(tmp_dir, 'tika-app-9.9.9')
      create_distribution(wrapper_dir)
      expect(jars_for(tmp_dir)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
    end

    it 'raises a helpful TikaLoadError when all manifest Class-Path jars are missing' do
      app_jar = create_jar(File.join(tmp_dir, 'tika-app-9.9.9.jar'), class_path: 'lib/a.jar lib/b.jar')
      expect { jars_for(app_jar) }.to raise_error(
        Rika::TikaLoadError,
        %r{not self-contained.*a\.jar' is missing\)\.\nSet TIKA_FILESPEC to the Tika distribution zip file}m
      )
    end

    it 'raises a helpful TikaLoadError when some manifest Class-Path jars are missing' do
      create_jar(File.join(tmp_dir, 'lib', 'a.jar'))
      app_jar = create_jar(File.join(tmp_dir, 'tika-app-9.9.9.jar'), class_path: 'lib/a.jar lib/b.jar')
      expect { jars_for(app_jar) }.to raise_error(
        Rika::TikaLoadError,
        %r{Missing required jar file\(s\) referenced by the manifest.*b\.jar'\)\.\nSet TIKA_FILESPEC}m
      )
    end

    it 'raises a TikaLoadError when a directory contains no tika-app jar' do
      expect { jars_for(tmp_dir) }.to raise_error(Rika::TikaLoadError, /No tika-app-\*\.jar file found/)
    end

    it 'raises a TikaLoadError when a directory contains multiple tika-app jars' do
      create_jar(File.join(tmp_dir, 'tika-app-3.0.0.jar'))
      create_jar(File.join(tmp_dir, 'tika-app-4.0.0.jar'))
      expect { jars_for(tmp_dir) }.to raise_error(Rika::TikaLoadError, /Multiple tika-app-\*\.jar files found/)
    end

    it 'raises a TikaLoadError when a lib jar is corrupted for a directory filespec' do
      create_distribution(tmp_dir)
      File.write(File.join(tmp_dir, 'lib', 'b.jar'), 'not a valid jar')
      expect { jars_for(tmp_dir) }.to raise_error(Rika::TikaLoadError, /Unable to read.*b\.jar.*as a jar file/)
    end

    it 'raises a TikaLoadError when a lib jar is corrupted for a direct thin-jar filespec' do
      app_jar = create_distribution(tmp_dir)
      File.write(File.join(tmp_dir, 'lib', 'b.jar'), 'not a valid jar')
      expect { jars_for(app_jar) }.to raise_error(Rika::TikaLoadError, /Unable to read.*b\.jar.*as a jar file/)
    end

    def extracted_dirs(cache_dir)
      Dir.children(cache_dir).select { |entry| File.directory?(File.join(cache_dir, entry)) }
    end

    it 'extracts a zip file to the cache directory, once, and loads its jars' do
      dist_dir = File.join(tmp_dir, 'dist')
      create_distribution(dist_dir)
      zip = create_zip(File.join(tmp_dir, 'tika-app-9.9.9.zip'), dist_dir)
      cache_dir = File.join(tmp_dir, 'cache')
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)

      expect(jars_for(zip)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
      extracted = extracted_dirs(cache_dir)
      expect(extracted.size).to eq(1)
      expect(extracted.first).to start_with('tika-app-9.9.9-')

      allow(Rika::TikaZipExtractor).to receive(:unzip).and_call_original
      expect(jars_for(zip)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
      expect(Rika::TikaZipExtractor).not_to have_received(:unzip)
    end

    it 're-extracts when a cached directory is incomplete (missing completion marker)' do
      dist_dir = File.join(tmp_dir, 'dist')
      create_distribution(dist_dir)
      zip = create_zip(File.join(tmp_dir, 'tika-app-9.9.9.zip'), dist_dir)
      cache_dir = File.join(tmp_dir, 'cache')
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)

      expect(jars_for(zip)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
      extracted_dir = File.join(cache_dir, extracted_dirs(cache_dir).first)
      FileUtils.rm_rf(extracted_dir)
      FileUtils.mkdir_p(extracted_dir)

      expect(jars_for(zip)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
    end

    it 're-extracts when a cached directory loses a lib jar even though the marker is intact' do
      dist_dir = File.join(tmp_dir, 'dist')
      create_distribution(dist_dir)
      zip = create_zip(File.join(tmp_dir, 'tika-app-9.9.9.zip'), dist_dir)
      cache_dir = File.join(tmp_dir, 'cache')
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)

      expect(jars_for(zip)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
      extracted_dir = File.join(cache_dir, extracted_dirs(cache_dir).first)
      File.delete(File.join(extracted_dir, 'lib', 'b.jar'))

      expect(jars_for(zip)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
      expect(File.file?(File.join(extracted_dir, 'lib', 'b.jar'))).to be(true)
    end

    it 're-extracts when a cached lib jar is corrupted even though the marker is intact' do
      dist_dir = File.join(tmp_dir, 'dist')
      create_distribution(dist_dir)
      zip = create_zip(File.join(tmp_dir, 'tika-app-9.9.9.zip'), dist_dir)
      cache_dir = File.join(tmp_dir, 'cache')
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)

      expect(jars_for(zip)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
      extracted_dir = File.join(cache_dir, extracted_dirs(cache_dir).first)
      lib_jar = File.join(extracted_dir, 'lib', 'b.jar')
      File.write(lib_jar, 'not a valid jar')

      expect(jars_for(zip)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
      expect { java.util.jar.JarFile.new(lib_jar).close }.not_to raise_error
    end

    it 'replaces a stray regular file occupying the cache destination' do
      dist_dir = File.join(tmp_dir, 'dist')
      create_distribution(dist_dir)
      zip = create_zip(File.join(tmp_dir, 'tika-app-9.9.9.zip'), dist_dir)
      cache_dir = File.join(tmp_dir, 'cache')
      FileUtils.mkdir_p(cache_dir)
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)

      digest = Digest::SHA256.file(zip).hexdigest[0, 16]
      File.write(File.join(cache_dir, "tika-app-9.9.9-#{digest}"), 'stray file')

      expect(jars_for(zip)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
    end

    it 'serializes cross-process extraction with flock and reuses a cache completed by another process' do
      dist_dir = File.join(tmp_dir, 'dist')
      create_distribution(dist_dir)
      zip = create_zip(File.join(tmp_dir, 'tika-app-9.9.9.zip'), dist_dir)
      cache_dir = File.join(tmp_dir, 'cache')
      FileUtils.mkdir_p(cache_dir)
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)

      digest = Digest::SHA256.file(zip).hexdigest[0, 16]
      base_name = "tika-app-9.9.9-#{digest}"
      dest_dir = File.join(cache_dir, base_name)
      lock_path = File.join(cache_dir, "#{base_name}.lock")

      allow(Rika::TikaZipExtractor).to receive(:unzip).and_call_original

      # Simulate another process holding the lock while completing extraction into dest_dir.
      worker = nil
      File.open(lock_path, File::RDWR | File::CREAT, 0o644) do |lock_file|
        lock_file.flock(File::LOCK_EX)
        worker = Thread.new { jars_for(zip) }
        sleep 0.05
        expect(worker).to be_alive

        FileUtils.cp_r(dist_dir, dest_dir)
        File.write(File.join(dest_dir, Rika::TikaZipExtractor::COMPLETE_MARKER), '')
      end

      expect(worker.value).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
      expect(Rika::TikaZipExtractor).not_to have_received(:unzip)
    end

    it 're-extracts when zip content changes even if size and mtime match' do
      dist_dir = File.join(tmp_dir, 'dist')
      create_distribution(dist_dir)
      zip = create_zip(File.join(tmp_dir, 'tika-app-9.9.9.zip'), dist_dir)
      cache_dir = File.join(tmp_dir, 'cache')
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)

      expect(jars_for(zip)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
      orig_stat = File.stat(zip)

      # Replace b.jar with c.jar (same filename length -> same zip byte size) and restore mtime.
      File.delete(File.join(dist_dir, 'lib', 'b.jar'))
      create_jar(File.join(dist_dir, 'lib', 'c.jar'))
      create_jar(File.join(dist_dir, 'tika-app-9.9.9.jar'), class_path: 'lib/a.jar lib/c.jar')
      create_zip(zip, dist_dir)
      File.utime(orig_stat.atime, orig_stat.mtime, zip)

      expect(File.size(zip)).to eq(orig_stat.size)
      expect(File.mtime(zip).to_i).to eq(orig_stat.mtime.to_i)
      expect(jars_for(zip)).to eq(%w[tika-app-9.9.9.jar a.jar c.jar])
      expect(extracted_dirs(cache_dir).size).to eq(2)
    end

    it 'handles concurrent multi-thread extraction without corrupting the cache' do
      dist_dir = File.join(tmp_dir, 'dist')
      create_distribution(dist_dir)
      zip = create_zip(File.join(tmp_dir, 'tika-app-9.9.9.zip'), dist_dir)
      cache_dir = File.join(tmp_dir, 'cache')
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)

      results = Array.new(4) { Thread.new { jars_for(zip) } }.map(&:value)
      expect(results).to all(eq(%w[tika-app-9.9.9.jar a.jar b.jar]))
      expect(extracted_dirs(cache_dir).size).to eq(1)
    end

    it 'handles glob metacharacters in directory paths' do
      sibling_dir = File.join(tmp_dir, 't1')
      create_jar(File.join(sibling_dir, 'tika-app-1.0.0.jar'))
      glob_dir = File.join(tmp_dir, 't[1]')
      create_distribution(glob_dir)

      expect(jars_for(glob_dir)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
    end

    it 'raises TikaLoadError for an empty zip file and leaves the cache clean' do
      zip_path = File.join(tmp_dir, 'empty.zip')
      java.util.zip.ZipOutputStream.new(java.io.FileOutputStream.new(zip_path)).close
      cache_dir = File.join(tmp_dir, 'cache')
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)

      expect { jars_for(zip_path) }.to raise_error(Rika::TikaLoadError, /No tika-app-\*\.jar file found/)
      expect(extracted_dirs(cache_dir)).to be_empty
    end

    it 'raises TikaLoadError for a non-zip file with a .zip extension and leaves the cache clean' do
      zip_path = File.join(tmp_dir, 'not-a-zip.zip')
      File.write(zip_path, 'not actually a zip archive')
      cache_dir = File.join(tmp_dir, 'cache')
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)

      expect { jars_for(zip_path) }.to raise_error(Rika::TikaLoadError, /Unable to extract zip file/)
      expect(extracted_dirs(cache_dir)).to be_empty
    end

    it 'allows a root ./ directory entry in a zip file' do
      dist_dir = File.join(tmp_dir, 'dist')
      create_distribution(dist_dir)
      zip_path = File.join(tmp_dir, 'with-dot.zip')
      zip = java.util.zip.ZipOutputStream.new(java.io.FileOutputStream.new(zip_path))
      zip.put_next_entry(java.util.zip.ZipEntry.new('./'))
      zip.close_entry
      Dir.glob('**/*', base: dist_dir).sort.each do |relative|
        full = File.join(dist_dir, relative)
        if File.directory?(full)
          zip.put_next_entry(java.util.zip.ZipEntry.new("#{relative}/"))
        else
          zip.put_next_entry(java.util.zip.ZipEntry.new(relative))
          zip.write(File.binread(full).to_java_bytes)
        end
        zip.close_entry
      end
      zip.close

      cache_dir = File.join(tmp_dir, 'cache')
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)
      expect(jars_for(zip_path)).to eq(%w[tika-app-9.9.9.jar a.jar b.jar])
    end

    it 'rejects zip entries with path traversal (zip-slip)' do
      zip_path = File.join(tmp_dir, 'evil.zip')
      zip = java.util.zip.ZipOutputStream.new(java.io.FileOutputStream.new(zip_path))
      zip.put_next_entry(java.util.zip.ZipEntry.new('../escape.txt'))
      zip.write('bad'.to_java_bytes)
      zip.close_entry
      zip.close

      cache_dir = File.join(tmp_dir, 'cache')
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(cache_dir)
      expect { jars_for(zip_path) }.to raise_error(Rika::TikaLoadError, /Unsafe path in zip file/)
    end
  end

  describe 'TikaZipExtractor.cache_dir' do
    it 'uses RIKA_CACHE_DIR if set' do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('RIKA_CACHE_DIR').and_return('/x/y')
      expect(Rika::TikaZipExtractor.cache_dir).to eq('/x/y')
    end

    it 'expands a relative RIKA_CACHE_DIR to an absolute path' do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('RIKA_CACHE_DIR').and_return('relative/cache')
      expect(Rika::TikaZipExtractor.cache_dir).to eq(File.expand_path('relative/cache'))
    end

    it 'defaults to XDG_CACHE_HOME/rika' do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('RIKA_CACHE_DIR').and_return(nil)
      allow(ENV).to receive(:[]).with('XDG_CACHE_HOME').and_return('/xdg')
      expect(Rika::TikaZipExtractor.cache_dir).to eq('/xdg/rika')
    end

    it 'ignores a relative XDG_CACHE_HOME and falls back to ~/.cache/rika' do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('RIKA_CACHE_DIR').and_return(nil)
      allow(ENV).to receive(:[]).with('XDG_CACHE_HOME').and_return('relative/xdg')
      expect(Rika::TikaZipExtractor.cache_dir).to eq(File.expand_path(File.join(Dir.home, '.cache', 'rika')))
    end
  end

  # Stubs the Tika location environment variables, leaving all others unchanged.
  def stub_tika_env(new_value, legacy_value)
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('TIKA_FILESPEC').and_return(new_value)
    allow(ENV).to receive(:[]).with('TIKA_JAR_FILESPEC').and_return(legacy_value)
  end

  describe '.require_tika' do
    it 'returns the correct Tika jar file path' do
      expect(described_class.require_tika).to match(/tika-app-.*\.jar/)
    end

    it 'raises a TikaLoadError if the Tika jar file cannot be loaded' do
      stub_tika_env('nonexistent_file', nil)
      expect { described_class.require_tika }.to raise_error(Rika::TikaLoadError)
        .with_message(/Unable to load Tika jar file from 'nonexistent_file'./)
    end

    it 'wraps filesystem errors from cache creation in TikaLoadError' do
      dist_dir = File.join(tmp_dir, 'dist')
      create_distribution(dist_dir)
      zip = create_zip(File.join(tmp_dir, 'tika-app-9.9.9.zip'), dist_dir)
      blocking_file = File.join(tmp_dir, 'not-a-dir')
      File.write(blocking_file, 'x')

      stub_tika_env(zip, nil)
      allow(Rika::TikaZipExtractor).to receive(:cache_dir).and_return(blocking_file)
      expect { described_class.require_tika }.to raise_error(Rika::TikaLoadError)
    end
  end

  describe '.specified_tika_filespec' do
    def specified
      described_class.send(:specified_tika_filespec)
    end

    it 'uses TIKA_FILESPEC when only it is set' do
      stub_tika_env('/new', nil)
      expect(specified).to eq('/new')
    end

    it 'uses the legacy TIKA_JAR_FILESPEC when only it is set, without warning' do
      stub_tika_env(nil, '/legacy')
      expect { expect(specified).to eq('/legacy') }.not_to output.to_stderr
    end

    it 'treats a blank TIKA_FILESPEC as unset' do
      stub_tika_env('  ', '/legacy')
      expect(specified).to eq('/legacy')
    end

    it 'uses TIKA_FILESPEC without warning when both are set to the same value' do
      stub_tika_env('/same', ' /same ')
      expect { expect(specified).to eq('/same') }.not_to output.to_stderr
    end

    it 'uses TIKA_FILESPEC and warns when both are set to different values' do
      stub_tika_env('/new', '/legacy')
      expect { expect(specified).to eq('/new') }
        .to output(/both TIKA_FILESPEC.*TIKA_JAR_FILESPEC.*using TIKA_FILESPEC/).to_stderr
    end

    it 'raises a TikaLoadError if neither variable is set' do
      stub_tika_env(nil, '')
      expect { specified }.to raise_error(Rika::TikaLoadError)
        .with_message(/Environment variable TIKA_FILESPEC \(or the legacy TIKA_JAR_FILESPEC\) is not set./)
    end
  end

  describe '.print_message_and_exit' do
    it 'prints the correct message and exits with an exit code of 1' do
      stderr_orig = $stderr
      $stderr = StringIO.new

      begin
        expect { described_class.send(:print_message_and_exit, 'message') }.to raise_error(SystemExit) do |error|
          expect(error.status).to eq(1)
        end
        expect($stderr.string).to match(/message/)
      ensure
        $stderr = stderr_orig
      end
    end
  end

  describe '.formatted_error_message' do
    it 'returns the correct message' do
      message = 'This is a test message.'
      expect(described_class.send(:formatted_error_message, message)).to match(/#{message}/)
    end

    it 'returns the correct banner' do
      expect(described_class.send(:formatted_error_message, 'message').lines.grep(/!{79}/).size).to be >= 2
    end
  end
end
