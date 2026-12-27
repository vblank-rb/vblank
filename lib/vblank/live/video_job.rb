# frozen_string_literal: true

module VBlank
  module Live
    # A recording's video being made in a Ractor (RecordingVideo), so that whoever asked for it
    # can go on playing or drawing. One is made at a time.
    #
    #   job = VideoJob.start(path, game_class: made, out: video, ffmpeg: found)
    #   job.frames_done, job.frames     # how far it has come
    #   job.stop                        # cancel it and wait, => Outcome
    #   job.finished?                   # ask each frame, or
    #   job.wait                        # => Outcome
    #
    # ### The program ending
    #
    # A job that is still running when the program ends is stopped first, so its ffmpeg is stopped
    # and its part of a video removed. SIGTERM and SIGHUP end a Ruby program the same way, so they
    # are covered. SIGKILL is not (VideoWorkFolder removes what it leaves, later).
    class VideoJob
      # How a job ended: +state+ is :done, :cancelled or :failed. +words+ gives why it failed, for a
      # person, and is nil otherwise.
      Outcome = Data.define(:state, :words)

      @running = nil
      @stops_at_exit = false

      # The path of the video, the frames done, and the frames there are (nil before the first).
      attr_reader :out, :frames_done, :frames

      # Starts making the video of the recording at +recording_path+. +game_class+ is the class of
      # the game's Ruby (LiveGame.shareable_class), and +data_pack+ the bytes of the file the game
      # reads as it starts, for a shell's game. Call from the main Ractor.
      def self.start(recording_path, game_class:, out:, ffmpeg:, data_pack: nil)
        if @running && !@running.finished?
          raise RecordingVideo::Failed, "A video is being made already. Wait until it is done, or stop it."
        end

        stop_at_exit
        @running = new(recording_path, game_class: game_class, out: out, ffmpeg: ffmpeg, data_pack: data_pack)
      end

      # Stops the job that is running, if one is, and waits until it has ended.
      def self.stop_running = @running&.stop

      def self.stop_at_exit
        return if @stops_at_exit

        @stops_at_exit = true
        at_exit { VideoJob.stop_running }
      end
      private_class_method :stop_at_exit

      # What the Ractor runs: it sends down +port+ how far it is, and then how it ended.
      def self.work(port, recording_path, game_class, out, ffmpeg, data_pack)
        cancelled = false
        Thread.new do
          Ractor.receive
          cancelled = true
        end
        game = IR::Backends::Ruby::LiveGame.new(nil, game_class: game_class)
        game.hand_file(data_pack) if data_pack
        video = RecordingVideo.new(recording_path, out: out, ffmpeg: ffmpeg)
        video.make(game, cancelled: -> { cancelled }) { |done, frames| port << [:progress, done, frames] }
        port << [:ended, Outcome.new(state: :done, words: nil)]
      rescue RecordingVideo::Cancelled
        port << [:ended, Outcome.new(state: :cancelled, words: nil)]
      rescue RecordingVideo::Failed, InputRecording::Unreadable => e
        port << [:ended, Outcome.new(state: :failed, words: e.message)]
      rescue StandardError => e
        port << [:ended, Outcome.new(state: :failed, words: "The video was not made. #{e.class}: #{e.message}")]
      end

      def initialize(recording_path, game_class:, out:, ffmpeg:, data_pack:)
        @out = out
        @frames_done = 0
        @frames = nil
        @outcome = nil
        @port = Ractor::Port.new
        given = [@port, recording_path.dup.freeze, game_class, out.dup.freeze, ffmpeg.dup.freeze, data_pack&.dup.freeze]
        @ractor = Ractor.new(*given) { |*arguments| VideoJob.work(*arguments) }
        @ractor.monitor(@port)
        @receiver = Thread.new { receive }
      end

      def finished? = !@outcome.nil?

      # Stops the work. The job then ends as :cancelled, unless it had finished already.
      def cancel
        @ractor << :cancel
      rescue Ractor::ClosedError
        nil # it has ended
      end

      # Cancels the job and waits for it to end. Gives back how it ended, which is :done for one
      # that had made its video already.
      def stop
        cancel
        wait
      end

      # Waits until the job has ended, and gives back how it did.
      def wait
        @receiver.join
        @outcome
      end

      private

      def receive
        until @outcome
          case @port.receive
          in [:progress, done, frames]
            @frames = frames
            @frames_done = done
          in [:ended, outcome]
            @outcome = outcome
          in :aborted | :exited
            @outcome = Outcome.new(state: :failed, words: "The video was not made. The work stopped with no reason given.")
          end
        end
      end
    end
  end
end
