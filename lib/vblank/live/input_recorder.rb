# frozen_string_literal: true

module VBlank
  module Live
    # What a window and its session use to record a play (InputRecording): the window starts and
    # stops it (#toggle) and asks whether to show that it records (#recording?), and the game
    # calls it at each frame boundary (#boundary, then #read once the buttons are read). Writing
    # to disk, joining equal readings, the file's name and a disk with no room are all in here.
    #
    # Nothing is made or written while it is not recording.
    class InputRecorder
      # The folder of recordings inside a game's own folder.
      FOLDER = "recordings"
      EXTENSION = ".recording"
      # Readings written together: about a second of a console's frames, so a program that is killed
      # loses no more than that.
      FLUSH_AFTER_READINGS = 60

      # The file being written, or the last one written; nil before any.
      attr_reader :path

      # Where recordings go.
      attr_reader :folder

      # +folder+ is where recordings go, made when the first one starts; +title+ is the game's.
      # +on_notice+ is told, in words for the player, why a recording could not be made or stopped.
      # +keeper+ keeps the game each recording is made on (KeptGames::Keeper), nil to keep none.
      def initialize(folder:, title:, on_notice: ->(_words) {}, keeper: nil)
        @folder = folder
        @title = title
        @on_notice = on_notice
        @keeper = keeper
        @game = nil
        @frame_rate = nil # nil while no play is on, when there is nothing to record
        @starting = false
        @file = nil
      end

      # A play of +game+ (a LiveGame) whose console shows a frame every +frame_seconds+ has begun,
      # and can be recorded. A recording names the game's Ruby and the data it was handed
      # (LiveGame#source_digest, #handed_digest).
      def begin_play(frame_seconds, game = nil)
        @frame_rate = 1 / frame_seconds.to_r
        @game = game
      end

      # The play is over: a recording going on is finished, and nothing starts until the next play.
      def end_play
        stop
        @keeper&.wait
        @frame_rate = nil
      end

      # Whether a recording is going on, or about to start at the next frame boundary.
      def recording? = @starting || !@file.nil?

      # Starts recording at the next frame boundary, or stops.
      def toggle
        return stop if recording?

        @starting = !@frame_rate.nil?
      end

      # Ends the recording, keeping what it holds.
      def stop
        @starting = false
        return unless @file

        flush_readings
        @writer.finish
        close_file
        end_keeping
      rescue SystemCallError, IOError => e
        give_up(e)
      end

      # The top of a frame boundary, after any save state was written or read there and before its
      # sound is made. +state_loaded+ is whether one was read. The block gives the game's whole
      # state as text, and is called only where one is written: as the recording starts, and where
      # a state was loaded while recording.
      def boundary(state_loaded:)
        if @starting
          start(yield)
        elsif state_loaded && @file
          write_loaded_state(yield)
        end
      end

      # The buttons read at this boundary, a number a player, and the computer's +time+ as the
      # game's clock was told it, nil for a device with no clock.
      def read(masks, time)
        return unless @file

        tell_keeping_problem

        note_clock(time) if time
        return unless @file

        if masks == @run_masks
          @run_length += 1
        else
          flush_readings
          @run_masks = masks
          @run_length = 1
        end
        @unflushed += 1
        flush_readings if @unflushed >= FLUSH_AFTER_READINGS
      rescue SystemCallError, IOError => e
        give_up(e)
      end

      private

      def start(state_text)
        @starting = false
        path_before = @path
        made_file = false
        made = Time.now
        Dir.mkdir(@folder) unless File.directory?(@folder)
        @file = new_file(made)
        made_file = true
        @file.sync = true if @file.respond_to?(:sync=)
        @writer = InputRecording::Writer.new(@file)
        @run_masks = @clock = nil
        @run_length = @unflushed = 0
        @writer.header(title: @title, made: made, frame_rate: @frame_rate, data: @game&.handed_digest,
                       game: @game&.source_digest)
        @writer.state(state_text)
        @keeper&.recording_started(@folder, @game) if @game
      rescue SystemCallError, IOError => e
        give_up(e, starting: true)
        delete_file(@path) if made_file
        @path = path_before
      end

      def end_keeping
        return unless @keeper

        @keeper.recording_ended(@folder)
        tell_keeping_problem
      end

      def tell_keeping_problem
        problem = @keeper&.take_problem
        @on_notice.call(problem) if problem
      end

      # A save state loaded while recording goes into the file, and the recording goes on from it.
      def write_loaded_state(state_text)
        flush_readings
        @writer.state(state_text)
      rescue SystemCallError, IOError => e
        give_up(e)
      end

      def note_clock(time)
        return if @clock && time.sec == @clock.sec && time.min == @clock.min && time.hour == @clock.hour &&
                  time.day == @clock.day && time.month == @clock.month && time.year == @clock.year

        flush_readings
        @clock = InputRecording::ClockReading.new(time.year, time.month, time.day, time.hour, time.min, time.sec)
        @writer.clock(@clock)
      end

      # The run of equal readings so far, written; the next reading starts a new run.
      def flush_readings
        @unflushed = 0
        return if @run_length.zero?

        @writer.readings(@run_length, @run_masks)
        @run_length = 0
        @run_masks = nil
      end

      # A file of its own, named from +made+: one made in the same second gets a number.
      def new_file(made)
        name = made.strftime("%Y-%m-%d %H-%M-%S")
        number = 1
        begin
          @path = File.join(@folder, "#{name}#{" #{number}" if number > 1}#{EXTENSION}")
          create_file(@path)
        rescue Errno::EEXIST
          number += 1
          retry
        end
      end

      def create_file(path) = File.open(path, "wbx")

      # A recording that could not start is no recording, so what was made of it is removed.
      def delete_file(path)
        File.delete(path)
      rescue SystemCallError
        nil # the folder that refused the writing refuses this too
      end

      def close_file
        file = @file
        @file = nil
        file&.close
      end

      # A disk that is full or a folder that cannot be written: said once, and the game plays on.
      def give_up(error, starting: false)
        @run_length = 0
        begin
          close_file
        rescue SystemCallError, IOError
          # The file is given up already.
        end
        what = starting ? "The recording cannot start" : "The recording stopped"
        @on_notice.call("#{what}. #{WriteFailure.sentence(error, @folder)}")
      end
    end
  end
end
