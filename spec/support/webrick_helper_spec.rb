# frozen_string_literal: true

require 'spec_helper'
require 'net/http'

describe WebrickHelper do
  include described_class

  let(:fixtures_dir) { fixture_path }

  it 'starts the server, returns the block value, and closes listeners cleanly' do
    captured_server = nil

    result = with_webrick_server(port: 0, document_root: fixtures_dir) do |server|
      captured_server = server
      bound_port = server.config[:Port]
      response = Net::HTTP.get_response('127.0.0.1', '/document.txt', bound_port)
      expect(response.code).to eq('200')
      :block_return_value
    end

    expect(result).to eq(:block_return_value)
    expect(captured_server.status).to eq(:Stop)
    expect(captured_server.listeners).to be_empty
  end

  it 'closes listeners and propagates errors raised in before_start' do
    captured_listeners = nil

    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        before_start: ->(server) do
          captured_listeners = server.listeners.dup
          raise 'before_start boom'
        end
      ) { raise 'should not yield' }
    end.to raise_error(RuntimeError, 'before_start boom')

    expect(captured_listeners).not_to be_empty
    expect(captured_listeners).to all(be_closed)
  end

  it 'propagates startup exceptions promptly without report_on_exception noise' do
    captured_listeners = nil

    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        startup_timeout: 1,
        before_start: ->(server) do
          captured_listeners = server.listeners.dup
          allow(server).to receive(:start).and_raise(RuntimeError, 'start boom')
        end
      ) { raise 'should not yield' }
    end.to raise_error(RuntimeError, 'start boom').and output('').to_stderr

    expect(captured_listeners).to all(be_closed)
  end

  it 'raises promptly if the server thread exits without reaching :Running' do
    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        startup_timeout: 1,
        before_start: ->(server) { allow(server).to receive(:start) }
      ) { raise 'should not yield' }
    end.to raise_error(RuntimeError, /WEBrick server thread exited before serving requests/)
  end

  it 'raises on startup timeout and cleans up the thread and listeners' do
    captured_listeners = nil

    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        startup_timeout: 0.05,
        shutdown_timeout: 0.05,
        before_start: ->(server) do
          captured_listeners = server.listeners.dup
          allow(server).to receive(:start) { sleep 5 }
        end
      ) { raise 'should not yield' }
    end.to raise_error(RuntimeError, /Timed out after 0.05s waiting for WEBrick server to start/)
       .and output(/WEBrick server did not shut down within 0.05s/).to_stderr

    expect(captured_listeners).to all(be_closed)
  end

  it 'raises before yielding if StartCallback raises after :Running is set' do
    yielded = false

    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        startup_timeout: 1,
        before_start: ->(server) do
          server.config[:StartCallback] = lambda do
            sleep 0.05
            raise 'callback boom'
          end
        end
      ) do
        yielded = true
      end
    end.to raise_error(RuntimeError, 'callback boom')

    expect(yielded).to be(false)
  end

  it 'raises before yielding if server.start dies immediately after StartCallback' do
    yielded = false

    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        startup_timeout: 1,
        before_start: ->(server) do
          allow(server).to receive(:start) do
            server.config[:StartCallback]&.call
            raise 'post-latch boom'
          end
        end
      ) do
        yielded = true
      end
    end.to raise_error(RuntimeError, 'post-latch boom')

    expect(yielded).to be(false)
  end

  it 'kills a hung server thread on shutdown timeout and raises' do
    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        shutdown_timeout: 0.05,
        before_start: ->(server) do
          allow(server).to receive(:shutdown) # prevent WEBrick from waking up
        end
      ) { |server| expect(server.status).to eq(:Running) }
    end.to raise_error(RuntimeError, /WEBrick server did not shut down within 0.05s/)
  end

  it 'preserves a server.shutdown error instead of masking it with a join timeout' do
    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        shutdown_timeout: 0.05,
        before_start: ->(server) do
          allow(server).to receive(:shutdown).and_raise(IOError, 'shutdown boom')
        end
      ) { |server| expect(server.status).to eq(:Running) }
    end.to raise_error(IOError, 'shutdown boom')
       .and output(/WEBrick server did not shut down within 0.05s/).to_stderr
  end

  it 'does not mask a body exception when listener.close raises and closes remaining listeners' do
    failing_listener = instance_double(TCPServer, closed?: false)
    healthy_listener = instance_double(TCPServer, closed?: false)
    allow(failing_listener).to receive(:close).and_raise(IOError, 'close boom')
    allow(healthy_listener).to receive(:close)

    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        before_start: ->(server) do
          allow(server).to receive(:listeners).and_return([failing_listener, healthy_listener])
        end
      ) { raise 'body boom' }
    end.to raise_error(RuntimeError, 'body boom')
       .and output(/WEBrick listener\.close raised IOError: close boom/).to_stderr

    expect(healthy_listener).to have_received(:close)
  end

  it 'does not mask a body exception when server.listeners raises' do
    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        before_start: ->(server) do
          allow(server).to receive(:listeners).and_raise(IOError, 'listeners boom')
        end
      ) { raise 'body boom' }
    end.to raise_error(RuntimeError, 'body boom')
       .and output(/WEBrick server\.listeners raised IOError: listeners boom/).to_stderr
  end

  it 'still closes listeners when shutdown raises a non-StandardError Exception' do
    captured_listeners = nil

    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        shutdown_timeout: 0.05,
        before_start: ->(server) do
          captured_listeners = server.listeners.dup
          allow(server).to receive(:start) do
            server.config[:StartCallback]&.call
            sleep 5
          end
          allow(server).to receive(:shutdown).and_raise(Interrupt, 'fatal shutdown')
        end
      ) { |server| expect(server).not_to be_nil }
    end.to raise_error(Interrupt, 'fatal shutdown')
       .and output(/WEBrick server did not shut down within 0.05s/).to_stderr

    expect(captured_listeners).to all(be_closed)
  end

  it 'preserves a body exception when shutdown raises a non-StandardError Exception' do
    captured_listeners = nil

    expect do
      with_webrick_server(
        port: 0,
        document_root: fixtures_dir,
        shutdown_timeout: 0.05,
        before_start: ->(server) do
          captured_listeners = server.listeners.dup
          allow(server).to receive(:start) do
            server.config[:StartCallback]&.call
            sleep 5
          end
          allow(server).to receive(:shutdown).and_raise(Interrupt, 'fatal shutdown')
        end
      ) { raise 'body boom' }
    end.to raise_error(RuntimeError, 'body boom')
       .and output(/WEBrick server\.shutdown raised Interrupt: fatal shutdown/).to_stderr

    expect(captured_listeners).to all(be_closed)
  end
end
