# frozen_string_literal: true

require_relative '../spec_helper'
require 'rbconfig'
require_relative '../../scripts/release/command_execution'

RSpec.describe Rika::Release::CommandExecution do
  let(:runner) { Class.new { include Rika::Release::CommandExecution }.new }

  describe '#run_command' do
    it 'returns the stripped stdout' do
      expect(runner.run_command([RbConfig.ruby, '-e', 'puts " hello "'])).to eq('hello')
    end

    it 'exits with status 1, showing stderr, when the command fails' do
      result, _out, err = capture_output(swallow_exit: true) do
        runner.run_command([RbConfig.ruby, '-e', 'warn "boom"; exit 2'])
      end
      expect(result).to be_a(SystemExit)
      expect(result.status).to eq(1)
      expect(err).to match(/ERROR: Command failed:.*boom/m)
    end

    it 'exits with status 1 when the command is not found' do
      result, _out, err = capture_output(swallow_exit: true) do
        runner.run_command(['nonexistent-release-cmd-xyz'])
      end
      expect(result).to be_a(SystemExit)
      expect(err).to include('ERROR: Command not found: nonexistent-release-cmd-xyz')
    end
  end

  describe '#run_interactive' do
    it 'shows and runs the command' do
      allow(Kernel).to receive(:system).and_return(true)
      _result, out, _err = capture_output { runner.run_interactive(%w[bundle exec rubocop]) }
      expect(out).to eq("→ bundle exec rubocop\n")
      expect(Kernel).to have_received(:system).with('bundle', 'exec', 'rubocop')
    end

    it 'passes environment variables when provided' do
      allow(Kernel).to receive(:system).and_return(true)
      _result, out, _err = capture_output do
        runner.run_interactive(%w[bundle exec rspec], { 'PACKAGING' => '1' })
      end
      expect(out).to eq("→ bundle exec rspec\n")
      expect(Kernel).to have_received(:system).with({ 'PACKAGING' => '1' }, 'bundle', 'exec', 'rspec')
    end

    it 'exits with status 1 when the command fails' do
      result, _out, err = capture_output(swallow_exit: true) do
        runner.run_interactive([RbConfig.ruby, '-e', 'exit 1'])
      end
      expect(result).to be_a(SystemExit)
      expect(err).to include('ERROR: Command failed:')
    end

    it 'exits with status 1 when the command is not found' do
      result, _out, err = capture_output(swallow_exit: true) do
        runner.run_interactive(['nonexistent-release-cmd-xyz'])
      end
      expect(result).to be_a(SystemExit)
      expect(err).to include('ERROR: Command not found: nonexistent-release-cmd-xyz')
    end
  end
end
