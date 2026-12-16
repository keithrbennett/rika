# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'tmpdir'
require_relative '../spec_helper'
require_relative '../../scripts/release/pre_release_check'

# Runs against a real git repository and its origin, in a temporary directory. Only RuboCop,
# RSpec, and `gem build` are faked.
RSpec.describe Rika::Release::PreReleaseCheck do
  let(:tmp_dir) { Pathname.new(File.realpath(Dir.mktmpdir)) }
  let(:repo) { tmp_dir.join('repo') }
  let(:head_sha) { git('rev-parse', 'HEAD') }
  let(:commands_run) { [] }

  # Git sets variables such as GIT_INDEX_FILE for hooks. When the pre-commit hook runs these
  # specs, they would make the git commands here change this project's repository.
  around do |example|
    saved = ENV.to_h
    ENV.delete_if { |name, _value| name.start_with?('GIT_') }
    example.run
  ensure
    ENV.replace(saved)
  end

  before do
    git('init', '--quiet', '--bare', '--initial-branch=main', tmp_dir.join('origin.git').to_s, dir: tmp_dir)
    git('init', '--quiet', '--initial-branch=main', repo.to_s, dir: tmp_dir)
    git('remote', 'add', 'origin', tmp_dir.join('origin.git').to_s)
    write('.gitignore', "pkg/\n")
    write('lib/rika/version.rb', "VERSION = '2.3.0'\n")
    write('RELEASE_NOTES.md', "### v2.3.0 (2026-12-16)\n\n* A change\n\n### v2.2.0\n\n* Old\n")
    commit_and_push
    fake_external_commands
  end

  after { tmp_dir.rmtree }

  def git(*args, dir: repo)
    out, status = Open3.capture2e('git', '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
      '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null', *args, chdir: dir.to_s)
    raise "git #{args.join(' ')} failed: #{out}" unless status.success?

    out.strip
  end

  def write(path, content)
    repo.join(path).dirname.mkpath
    repo.join(path).write(content)
  end

  def commit
    git('add', '-A')
    git('commit', '--quiet', '-m', 'Commit')
  end

  def commit_and_push
    commit
    git('push', '--quiet', 'origin', 'main')
  end

  def fake_external_commands
    allow(Kernel).to receive(:system).with('bundle', 'exec', 'rubocop') do
      commands_run << %w[bundle exec rubocop]
      true
    end
    allow(Kernel).to receive(:system).with({ 'PACKAGING' => '1' }, 'bundle', 'exec', 'rspec') do
      commands_run << %w[bundle exec rspec]
      true
    end
    allow(Kernel).to receive(:system).with('gem', 'build', any_args) do |*cmd|
      File.write(cmd.last, 'gem bytes')
      true
    end
  end

  def check
    capture_output(swallow_exit: true) { described_class.new(root: repo).call }
  end

  # Returns the error message after checking that the check failed without building the gem.
  def failed_check
    result, _out, err = check
    expect(result).to be_a(SystemExit)
    expect(repo.join('pkg')).not_to exist
    err
  end

  it 'runs checks, builds the gem, and prints the commands that finish the release' do
    _result, out, err = check

    sha256 = Digest::SHA256.hexdigest('gem bytes')
    expect(err).to be_empty
    expect(commands_run).to eq([%w[bundle exec rubocop], %w[bundle exec rspec]])
    expect(out).to include('RuboCop and RSpec passed',
      "Built from commit: #{head_sha}", "SHA256: #{sha256}",
      "git tag -a v2.3.0 -m 'Version 2.3.0' #{head_sha}",
      'gem push pkg/release/rika-2.3.0-java.gem')
  end

  describe 'the local state' do
    it 'must have no uncommitted changes' do
      write('stray.txt', '')
      expect(failed_check).to include('Uncommitted changes')
    end

    it 'must have finalized release notes' do
      write('RELEASE_NOTES.md', "### v2.3.0 (Unreleased)\n\n* A change\n")
      commit_and_push
      expect(failed_check).to include("no finalized '### v2.3.0", 'release:bump[2.3.0]')
    end

    it 'must have a valid date in the release notes heading' do
      write('RELEASE_NOTES.md', "### v2.3.0 (2026-02-30)\n\n* A change\n")
      commit_and_push
      expect(failed_check).to include('heading for v2.3.0 has an invalid date')
    end

    it 'rejects an invalid-date heading even if a valid heading for the same version also exists' do
      write('RELEASE_NOTES.md',
        "### v2.3.0 (2026-12-16)\n\n* Good\n\n### v2.3.0 (2026-02-30)\n\n* Bad\n")
      commit_and_push
      expect(failed_check).to include('heading for v2.3.0 has an invalid date')
    end

    it 'must have a date in the release notes heading' do
      write('RELEASE_NOTES.md', "### v2.3.0\n\n* A change\n")
      commit_and_push
      expect(failed_check).to include("heading for v2.3.0 has no valid '(YYYY-MM-DD)' date")
    end

    it 'must have release notes that are not empty' do
      write('RELEASE_NOTES.md', "### v2.3.0 (2026-12-16)\n\n### v2.2.0\n\n* Old\n")
      commit_and_push
      expect(failed_check).to include('section for v2.3.0 is empty')
    end

    it 'may have unreleased notes, with a warning' do
      write('RELEASE_NOTES.md',
        "### v2.4.0 (Unreleased)\n\n* New\n\n### v2.3.0 (2026-12-16)\n\n* A change\n")
      commit_and_push
      _result, out, err = check
      expect(err).to include('WARNING: RELEASE_NOTES.md has notes under')
      expect(out).to include('Gem built successfully')
    end

    it 'must be on main' do
      git('checkout', '--quiet', '-b', 'feature')
      expect(failed_check).to include('must be cut from the main branch')
    end

    it 'must not be ahead of origin' do
      write('new.txt', '')
      commit
      expect(failed_check).to include('ahead of origin')
    end

    it 'must not be behind origin' do
      write('new.txt', '')
      commit_and_push
      git('reset', '--quiet', '--hard', 'HEAD~1')
      expect(failed_check).to include('behind origin')
    end

    it 'must not have diverged from origin' do
      write('new.txt', '')
      commit_and_push
      git('reset', '--quiet', '--hard', 'HEAD~1')
      write('other.txt', '')
      commit
      expect(failed_check).to include('diverged from origin')
    end

    it 'must not have the release tag, here or on origin' do
      git('tag', 'v2.3.0')
      git('push', '--quiet', 'origin', 'v2.3.0')
      git('tag', '-d', 'v2.3.0')
      expect(failed_check).to include('Tag v2.3.0 already exists')
    end

    it 'reports an existing tag before release notes checks for an unbumped legacy version' do
      write('lib/rika/version.rb', "VERSION = '2.2.0'\n")
      write('RELEASE_NOTES.md', "### Unreleased\n\n* New\n\n### v2.2.0\n\n* Old\n")
      commit_and_push
      git('tag', 'v2.2.0')
      expect(failed_check).to include('Tag v2.2.0 already exists')
    end

    it 'aborts if RuboCop fails' do
      allow(Kernel).to receive(:system).with('bundle', 'exec', 'rubocop').and_return(false)
      expect(failed_check).to include('Command failed: bundle exec rubocop')
    end

    it 'removes a stale release gem from an earlier run if checks fail' do
      stale_gem = repo.join('pkg/release/rika-2.3.0-java.gem')
      stale_gem.dirname.mkpath
      stale_gem.write('stale gem bytes')
      allow(Kernel).to receive(:system).with('bundle', 'exec', 'rubocop').and_return(false)

      result, _out, err = check
      expect(result).to be_a(SystemExit)
      expect(err).to include('Command failed: bundle exec rubocop')
      expect(stale_gem).not_to exist
    end

    it 'aborts if RSpec fails' do
      allow(Kernel).to receive(:system)
        .with({ 'PACKAGING' => '1' }, 'bundle', 'exec', 'rspec').and_return(false)
      expect(failed_check).to include('Command failed: bundle exec rspec')
    end
  end

  describe 'changes while checks run' do
    def while_testing
      allow(Kernel).to receive(:system).with({ 'PACKAGING' => '1' }, 'bundle', 'exec', 'rspec') do
        yield
        true
      end
    end

    it 'fails if the working tree changed' do
      while_testing { write('stray.txt', '') }
      expect(failed_check).to include('Uncommitted changes')
    end

    it 'fails if HEAD moved' do
      while_testing do
        write('new.txt', '')
        commit
      end
      expect(failed_check).to include('HEAD moved from')
    end

    it 'fails if origin/main moved' do
      while_testing do
        write('new.txt', '')
        commit_and_push
        git('reset', '--quiet', '--hard', 'HEAD~1')
      end
      expect(failed_check).to include('origin/main moved from')
    end

    it 'fails if the tag was created' do
      while_testing { git('tag', 'v2.3.0') }
      expect(failed_check).to include('Tag v2.3.0 already exists')
    end
  end

  describe 'changes while building the gem' do
    it 'removes a partial gem if gem build fails' do
      allow(Kernel).to receive(:system).with('gem', 'build', any_args) do |*cmd|
        File.write(cmd.last, 'partial gem bytes')
        false
      end
      result, _out, err = check
      expect(result).to be_a(SystemExit)
      expect(err).to include('Command failed: gem build')
      expect(repo.join('pkg/release/rika-2.3.0-java.gem')).not_to exist
    end

    it 'removes a partial gem if gem build is interrupted' do
      allow(Kernel).to receive(:system).with('gem', 'build', any_args) do |*cmd|
        File.write(cmd.last, 'partial gem bytes')
        raise Interrupt
      end
      expect { check }.to raise_error(Interrupt)
      expect(repo.join('pkg/release/rika-2.3.0-java.gem')).not_to exist
    end

    it 'fails and removes the built gem if the working tree changed during gem build' do
      allow(Kernel).to receive(:system).with('gem', 'build', any_args) do |*cmd|
        File.write(cmd.last, 'gem bytes')
        write('stray.txt', '')
        true
      end
      result, _out, err = check
      expect(result).to be_a(SystemExit)
      expect(err).to include('Uncommitted changes')
      expect(repo.join('pkg/release/rika-2.3.0-java.gem')).not_to exist
    end
  end

  it 'rejects unknown options on the command line' do
    executable = Rika::Release::ReleaseMetadata::ROOT.join('bin/pre-release-check').to_s
    _out, err, status = Open3.capture3(RbConfig.ruby, executable, '--bogus')
    expect(status.exitstatus).to eq(1)
    expect(err).to include('invalid option: --bogus', 'Usage: bin/pre-release-check')
  end

  it 'is executable and uses the same jruby shebang as exe/rika' do
    root = Rika::Release::ReleaseMetadata::ROOT
    executable = root.join('bin/pre-release-check')
    expect(executable).to be_executable
    expect(executable.read.lines.first).to eq(root.join('exe/rika').read.lines.first)
  end
end
