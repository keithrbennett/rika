# frozen_string_literal: true

# The gemspec packages only git-tracked files, so it must refuse to build when git cannot list
# them, rather than quietly producing a gem with no files.
require_relative 'spec_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'

RSpec.describe 'rika.gemspec' do
  let(:project_root) { File.expand_path('..', __dir__) }
  let(:tmp_dir) { Dir.mktmpdir('rika-gemspec') }
  let(:gemspec) { File.join(tmp_dir, 'rika.gemspec') }

  around do |example|
    saved_env = ENV.to_h
    # Under a git hook (such as the pre-commit hook running the specs), git exports GIT_DIR,
    # GIT_INDEX_FILE, and others, which would point git in tmp_dir at this checkout; clear every
    # variable git treats as repository-local.
    `git rev-parse --local-env-vars`.split.each { |name| ENV.delete(name) }
    # Keep git from finding a repository above tmp_dir (such as a TMPDIR inside a checkout).
    ENV['GIT_CEILING_DIRECTORIES'] = File.dirname(tmp_dir)
    example.run
  ensure
    ENV.replace(saved_env)
    FileUtils.remove_entry(tmp_dir)
  end

  # A copy of the gemspec and the version file it requires, outside any checkout.
  before do
    FileUtils.cp(File.join(project_root, 'rika.gemspec'), gemspec)
    FileUtils.mkdir_p(File.join(tmp_dir, 'lib', 'rika'))
    FileUtils.cp(File.join(project_root, 'lib', 'rika', 'version.rb'),
      File.join(tmp_dir, 'lib', 'rika'))
  end

  def git(*args)
    _out, err, status = Open3.capture3('git', *args)
    expect(status).to be_success, err
  end

  # Gem::Specification.load reports the gemspec's exception as a warning and returns nil.
  def load_gemspec
    Gem::Specification.load(gemspec)
  end

  it 'fails to load outside a git checkout' do
    expect { expect(load_gemspec).to be_nil }
      .to output(/`git ls-files` failed; build the gem from a git checkout/).to_stderr_from_any_process
  end

  it 'fails to load when git tracks no files' do
    git('init', '-q', tmp_dir)

    expect { expect(load_gemspec).to be_nil }
      .to output(/git tracks none of the files to package; commit or add them before building/)
      .to_stderr_from_any_process
  end

  it 'fails to load when git tracks only files that are not packaged' do
    git('init', '-q', tmp_dir)
    File.write(File.join(tmp_dir, 'notes.txt'), "not packaged\n")
    git('-C', tmp_dir, 'add', 'notes.txt')

    expect { expect(load_gemspec).to be_nil }
      .to output(/git tracks none of the files to package/).to_stderr_from_any_process
  end

  it 'fails to load when required library or executable files are not tracked' do
    git('init', '-q', tmp_dir)
    File.write(File.join(tmp_dir, 'README.md'), "# Rika\n")
    git('-C', tmp_dir, 'add', 'README.md')

    expect { expect(load_gemspec).to be_nil }
      .to output(%r{git does not track required gem files \(lib/rika\.rb, exe/rika\)})
      .to_stderr_from_any_process
  end

  it 'loads in this checkout, with the executable and library but not dev files' do
    spec = Gem::Specification.load(File.join(project_root, 'rika.gemspec'))
    expect(spec.executables).to include('rika')
    expect(spec.files).to include('lib/rika.rb', 'README.md', 'EXAMPLES.md', 'RELEASE_NOTES.md',
      'rika_helper.rb')
    expect(spec.files).not_to include(a_string_starting_with('spec/'))
    expect(spec.files).not_to include(a_string_starting_with('scripts/'))
    expect(spec.files).not_to include(a_string_starting_with('hooks/'))
    expect(spec.files).not_to include('RELEASING.md')
  end
end
