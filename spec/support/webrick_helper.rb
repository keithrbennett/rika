# frozen_string_literal: true

require 'English'
require 'webrick'
require 'stringio'

module WebrickHelper
  def with_webrick_server(port:, document_root:, startup_timeout: 5, shutdown_timeout: 5, before_start: nil)
    log_io = StringIO.new
    server = nil
    server_thread = nil

    begin
      server = WEBrick::HTTPServer.new(
        Port: port, DocumentRoot: document_root, AccessLog: [], Logger: WEBrick::Log.new(log_io)
      )
      before_start&.call(server)
      started = install_start_latch(server)
      server_thread = start_server_thread(server)
      wait_until_running(server, server_thread, started, log_io, startup_timeout)
      yield server
    ensure
      cleanup_webrick_server(server, server_thread, log_io, shutdown_timeout, $ERROR_INFO) if server
    end
  end

  private

  def install_start_latch(server)
    started = Queue.new
    user_callback = server.config[:StartCallback]
    server.config[:StartCallback] = lambda do
      user_callback&.call
      started << true
    end
    started
  end

  def start_server_thread(server)
    Thread.new do
      Thread.current.report_on_exception = false
      server.start
    end
  end

  def wait_until_running(server, server_thread, started, log_io, timeout)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    while started.empty?
      ensure_thread_alive!(server_thread, server, log_io)
      if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        raise "Timed out after #{timeout}s waiting for WEBrick server to start " \
              "(status: #{server.status}, log: #{log_io.string.strip})"
      end

      sleep 0.01
    end
    ensure_thread_alive!(server_thread, server, log_io)
  end

  def ensure_thread_alive!(server_thread, server, log_io)
    return if server_thread.alive?

    server_thread.value # Re-raise any exception from server.start
    raise 'WEBrick server thread exited before serving requests ' \
          "(status: #{server.status}, log: #{log_io.string.strip})"
  end

  def cleanup_webrick_server(server, server_thread, log_io, shutdown_timeout, primary_error)
    first_error = primary_error
    first_error = shutdown_server(server, first_error)
    first_error = join_server_thread(server_thread, log_io, shutdown_timeout, first_error) if server_thread
    first_error = close_listeners(server, first_error)
    raise first_error if first_error && primary_error.nil?
  end

  def shutdown_server(server, first_error)
    server.shutdown
    first_error
  rescue Exception => e # rubocop:disable Lint/RescueException
    record_cleanup_error(e, first_error, 'WEBrick server.shutdown raised')
  end

  def join_server_thread(server_thread, log_io, shutdown_timeout, first_error)
    return first_error if server_thread.join(shutdown_timeout)

    server_thread.kill
    still_alive = server_thread.join(1).nil?
    suffix = still_alive ? ' (thread still alive after kill)' : ''
    msg = "WEBrick server did not shut down within #{shutdown_timeout}s#{suffix} (log: #{log_io.string.strip})"
    record_cleanup_error(RuntimeError.new(msg), first_error, nil)
  rescue Exception => e # rubocop:disable Lint/RescueException
    record_cleanup_error(e, first_error, 'WEBrick server thread raised')
  end

  def close_listeners(server, first_error)
    server.listeners.each do |listener|
      listener.close unless listener.closed?
    rescue Exception => e # rubocop:disable Lint/RescueException
      first_error = record_cleanup_error(e, first_error, 'WEBrick listener.close raised')
    end
    first_error
  rescue Exception => e # rubocop:disable Lint/RescueException
    record_cleanup_error(e, first_error, 'WEBrick server.listeners raised')
  end

  def record_cleanup_error(error, first_error, prefix)
    return error unless first_error

    unless error.equal?(first_error)
      detail = prefix ? "#{prefix} #{error.class}: #{error.message}" : error.message
      warn detail
    end
    first_error
  end
end
