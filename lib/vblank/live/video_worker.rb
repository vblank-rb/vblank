# frozen_string_literal: true

require "json"

module VBlank
  module Live
    # What the process VideoJob starts does: the game read from its input, its video made
    # (RecordingVideo), and how far it has come written to its output a line at a time. Its input
    # closing tells it to stop.
    module VideoWorker
      NICENESS = 10 # How much lower than usual this process's priority is
      # A kept game is the Ruby of an earlier build run by today's library. Where what it asks of
      # the library has changed, it stops with one of Ruby's own errors.
      KEPT_GAME_FAILED = "The game that made this recording was kept, but this version of VBlank cannot play it. " \
                         "Make the video with the version of VBlank that made the recording."

      def self.main(arguments)
        lower_process_priority
        recording_path, out, ffmpeg, kept = arguments
        report = $stdout.dup
        report.sync = true
        $stdout.reopen($stderr) # a game that prints must not put a line among these
        $stdin.binmode
        source = read_block or return
        data_pack = read_block
        cancelled = false
        game = IR::Backends::Ruby::LiveGame.new(source.force_encoding(Encoding::UTF_8))
        game.hand_file(data_pack) if data_pack
        video = RecordingVideo.new(recording_path, out: out, ffmpeg: ffmpeg)
        video.make(game, cancelled: -> { cancelled ||= input_closed?($stdin) }) { |done, frames| report.puts "progress #{done} #{frames}" }
        report.puts "done"
      rescue RecordingVideo::Cancelled
        report.puts "cancelled"
      rescue RecordingVideo::Failed, InputRecording::Unreadable => e
        report.puts "failed #{JSON.generate(e.message)}"
      rescue Errno::EPIPE
        nil # whoever asked has gone, and the video's part was removed on the way here
      rescue StandardError, ScriptError => e
        warn "#{e.class}: #{e.message}" if kept
        words = kept ? KEPT_GAME_FAILED : "The video was not made. #{e.class}: #{e.message}"
        report.puts "failed #{JSON.generate(words)}"
      end

      # Whether +input+ has been closed by whoever holds its other end, which is how this process is
      # told to stop. Nothing more is written to it, so there is nothing else to read.
      #
      # Must not wait inside a read, on a thread or here: while one is under way on Windows,
      # anything else that asks about that pipe waits for it too, starting ffmpeg included
      # (rg_window_main.rb's stop_with_parent).
      def self.input_closed?(input)
        input.wait_readable(0) ? input.read_nonblock(1, exception: false).nil? : false
      end

      # A lower priority for this process, and the ffmpeg it starts, so the game played beside it
      # gets a processor first. Windows has no setpriority.
      def self.lower_process_priority
        Process.setpriority(Process::PRIO_PROCESS, 0, NICENESS) if defined?(Process::PRIO_PROCESS)
      rescue NotImplementedError, SystemCallError
        nil
      end
      private_class_method :lower_process_priority

      # One block of VideoJob's: nil for none, or for an input closed part way.
      def self.read_block
        line = $stdin.gets or return nil
        length = line.to_i
        return nil if length.negative?

        bytes = $stdin.read(length)
        bytes if bytes && bytes.bytesize == length
      end
      private_class_method :read_block
    end
  end
end
