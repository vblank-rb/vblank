# frozen_string_literal: true

require "json"
require "rbconfig"

module VBlank
  module Live
    # A recording's video being made by a process of its own (VideoWorker), so that whoever asked
    # for it can go on playing or drawing. One is made at a time.
    #
    #   job = VideoJob.start(path, source: game_ruby, out: video, ffmpeg: found)
    #   job.frames_done, job.frames     # how far it has come
    #   job.stop                        # cancel it and wait, => Outcome
    #   job.finished?                   # ask each frame, or
    #   job.wait                        # => Outcome
    #
    # ### Why a process
    #
    # A Ractor would share the game's Ruby with the game being played, but in Ruby 4.1 the first
    # calls of a method from a Ractor cost memory that grows with the square of the number of
    # methods, and a large game's video took over a gigabyte more. A process costs one more Ruby,
    # and the game played beside it keeps its speed better.
    #
    # ### Ending
    #
    # The process is told to stop by closing its input, which the system also does when this
    # program ends, however it ends, SIGKILL among the ways. It is in a process group of its own, so
    # Ctrl-C in a terminal reaches only this program. A job still running as the program ends is
    # stopped first and waited for.
    class VideoJob
      # How a job ended: +state+ is :done, :cancelled or :failed. +words+ gives why it failed, for a
      # person, and is nil otherwise.
      Outcome = Data.define(:state, :words)

      # The library this file is in, which the process loads.
      LIBRARY = File.expand_path("../..", __dir__)
      STARTER = "require 'vblank/live'; VBlank::Live::VideoWorker.main(ARGV)"
      NO_REASON = "The video was not made. The program that makes it stopped with no reason given."

      FOLDER_WAIT_SECONDS = 5 # How long a dead process's ffmpeg is waited for before its folder is left
      FOLDER_CHECK_SECONDS = 0.05

      @running = nil
      @stops_at_exit = false

      # The path of the video, the frames done, and the frames there are (nil before the first).
      attr_reader :out, :frames_done, :frames

      # The id of the process making the video, which a test of a killed one asks for.
      attr_reader :pid

      # Starts making the video of the recording at +recording_path+. +source+ is the game's Ruby
      # (LiveGame#source), and +data_pack+ the bytes of the file the game reads as it starts, for a
      # shell's game. +kept+ is whether +source+ is a game kept from an earlier build (KeptGames).
      def self.start(recording_path, source:, out:, ffmpeg:, data_pack: nil, kept: false)
        if @running && !@running.finished?
          raise RecordingVideo::Failed, "A video is being made already. Wait until it is done, or stop it."
        end

        stop_at_exit
        @running = new(recording_path, source: source, out: out, ffmpeg: ffmpeg, data_pack: data_pack, kept: kept)
      end

      # Stops the job that is running, if one is, and waits until it has ended.
      def self.stop_running = @running&.stop

      def self.stop_at_exit
        return if @stops_at_exit

        @stops_at_exit = true
        at_exit { VideoJob.stop_running }
      end
      private_class_method :stop_at_exit

      def initialize(recording_path, source:, out:, ffmpeg:, data_pack:, kept:)
        @recording_path = recording_path
        @out = out
        @frames_done = 0
        @frames = nil
        @outcome = nil
        @cancelled = false
        input, @input = IO.pipe
        output, child_output = IO.pipe
        command = [RbConfig.ruby, *("--yjit" if defined?(RubyVM::YJIT)), "-I", LIBRARY, "-e", STARTER, "--",
                   recording_path, out, ffmpeg, *("kept" if kept)]
        options = Gem.win_platform? ? { new_pgroup: true } : { pgroup: true }
        @pid = Process.spawn(*command, in: input, out: child_output, **options)
        input.close
        child_output.close
        @input.binmode
        # A thread, since a process still loading takes nothing from a pipe that is full.
        @feeder = Thread.new { feed(source, data_pack) }
        @receiver = Thread.new { receive(output) }
      end

      def finished? = !@outcome.nil?

      # Stops the work. The job then ends as :cancelled, unless it had finished already.
      def cancel
        @cancelled = true
        close_input
      end

      private def close_input
        @input.close unless @input.closed?
      rescue IOError, SystemCallError
        nil # it is closed, or the process has gone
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

      # The game's Ruby and its file, each as its length in bytes on a line and then the bytes; -1
      # for no file. The pipe then stays open until the job is cancelled.
      def feed(source, data_pack)
        [source, data_pack].each do |bytes|
          next @input.write("-1\n") unless bytes

          @input.write("#{bytes.bytesize}\n")
          @input.write(bytes)
        end
        @input.flush
      rescue IOError, SystemCallError
        nil # cancelled, or the process has gone, which its output tells
      end

      def receive(output)
        outcome = nil
        output.each_line do |line|
          word, rest = line.chomp.split(" ", 2)
          case word
          when "progress"
            @frames_done, @frames = rest.split.map(&:to_i)
          when "done" then outcome = Outcome.new(state: :done, words: nil)
          when "cancelled" then outcome = Outcome.new(state: :cancelled, words: nil)
          when "failed" then outcome = Outcome.new(state: :failed, words: JSON.parse(rest))
          end
        end
        output.close
        Process.wait(@pid)
        remove_work_folder unless outcome
        cancelled = @cancelled
        close_input
        @outcome = outcome || Outcome.new(state: cancelled ? :cancelled : :failed, words: (NO_REASON unless cancelled))
      end

      # A process that ended with no word removed nothing, so its folder is removed here
      # (VideoWorkFolder). Its ffmpeg holds the folder's lock until it ends too, soon after the
      # process that fed it, so this looks again for a while.
      def remove_work_folder
        folder = File.dirname(@out)
        recording = File.expand_path(@recording_path)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + FOLDER_WAIT_SECONDS
        loop do
          VideoWorkFolder.remove_abandoned(folder, recording)
          break unless VideoWorkFolder.left?(folder, recording) && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline

          sleep FOLDER_CHECK_SECONDS
        end
      rescue SystemCallError
        nil # the folder has gone, and what was in it with it
      end
    end
  end
end
