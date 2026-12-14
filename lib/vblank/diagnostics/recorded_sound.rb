# frozen_string_literal: true

# Required here and not where it is used: see the note at the top of verifier.rb.
require "tempfile"

module VBlank
  module Diagnostics
    # The sound a running cartridge made, a frame at a time, for as long as it has run.
    #
    # Why it is not simply a string. The console makes tens of thousands of samples a second
    # on each of two channels, so the sound of a run is megabytes a minute. A test that plays
    # a few seconds never notices. A playthrough of several minutes, or two of them side by
    # side in a comparison, would hold hundreds of megabytes of sound that for the most part
    # nobody asks about.
    #
    # So only so many frames are held in memory. Once more than +frames_in_memory+ of them
    # are, they are all written to the end of one scratch file and memory starts again from
    # nothing. What is read back is the file and then the memory, so a reader gets the whole
    # run whichever of the two a frame is in.
    #
    # How much that holds. No more than +frames_in_memory+ frames once `keep` has returned,
    # and for a moment as many again as it was just handed. What stays in memory for a frame
    # in the file is its length, one number, and a second once somebody has asked how loud
    # the run was (see #energy_by_frame).
    #
    # A run no longer than that writes no file. Making one is not worth it for a run that fits,
    # and nearly every run does.
    #
    # The file is a Tempfile, so it goes when this object is collected and, failing that, when
    # the program ends. It is made in the machine's temporary files unless +folder+ names
    # where — which matters on a machine that keeps its temporary files in memory, where
    # writing the sound there moves it nowhere.
    #
    # One of these is one run's sound: a reader is handed its own (`Verifier.new(rom, sound:)`).
    class RecordedSound
      # A minute of play, at the console's sixty frames a second.
      FRAMES_IN_MEMORY = 3600

      # How many frames of sound are held in memory before they are written to the file.
      attr_reader :frames_in_memory

      def initialize(frames_in_memory: FRAMES_IN_MEMORY, folder: nil)
        refuse_frames_not_count!(frames_in_memory)
        @frames_in_memory = frames_in_memory
        @folder = folder
        @recent = []
        @written_lengths = []
        @file = nil
        @energies = []
        @loudest = []
      end

      # Keep the sound of the frames just played: one String of samples for each, in order.
      def keep(frames)
        @last_frame = frames.last || @last_frame
        @recent.concat(frames)
        write_recent_frames if @recent.size > @frames_in_memory
        self
      end

      # What a run's sound holds now, to cut back to (#cut_back_to) when the frames after it are
      # taken back.
      Mark = Data.define(:frames, :last_frame)

      def mark = Mark.new(frames: @written_lengths.size + @recent.size, last_frame: @last_frame)

      # Drop every frame kept after +mark+, and what was worked out from them, as if they were
      # never played.
      def cut_back_to(mark)
        kept = mark.frames
        if kept < @written_lengths.size
          File.truncate(@file.path, @written_lengths.first(kept).sum)
          @written_lengths = @written_lengths.first(kept)
          @recent = []
        else
          @recent = @recent.first(kept - @written_lengths.size)
        end
        [@energies, @loudest, *@loudest_on_speaker&.values].each { |list| list.slice!(kept..) }
        @last_frame = mark.last_frame
        self
      end

      # The sound of the frame played last, which a window plays as it shows that frame.
      def last_frame = @last_frame || "".b

      # Each frame's sound in turn, oldest first, without holding the frames in the file all
      # at once: the way to ask something of every frame of a long run.
      def each_frame(&)
        return enum_for(:each_frame) unless block_given?

        each_frame_from(0, &)
      end

      # How loud each frame was, oldest first: a frame's samples added up with their signs
      # dropped, so 0 is a frame of silence.
      #
      # Worked out once for each frame, and kept. The only sound gone through on an asking is
      # the frames played since the last one, so a test that asks after every frame of a long
      # run reads one frame's sound each time and never the recording from its start.
      #
      # Nothing is worked out until somebody asks, so a run nobody asks about pays nothing.
      # The first asking of a long run reads what is in the file, once.
      #
      # What is handed back is the caller's own list, to cut up as it likes: a copy, which is
      # one number for each frame of the run and the only part of an asking that grows with it.
      def energy_by_frame
        each_frame_from(@energies.size) { |frame| @energies << frame.unpack("s<*").sum(&:abs) }
        @energies.dup
      end

      # The loudest sample of each frame, oldest first (FrameSound#loudest: the furthest a sample is
      # from nought on either speaker). Worked out once for each frame and kept, as #energy_by_frame
      # is, and what is handed back is the caller's own list.
      def loudest_by_frame
        each_frame_from(@loudest.size) { |frame| @loudest << FrameSound.loudest_of(frame.unpack("s<*")) }
        @loudest.dup
      end

      # The same on one speaker, +speaker+ :left or :right: the furthest that speaker's samples are
      # from nought each frame, so a sound on the wrong speaker shows.
      def loudest_on_speaker_by_frame(speaker)
        kept = (@loudest_on_speaker ||= { left: [], right: [] }).fetch(speaker)
        first = speaker == :left ? 0 : 1
        each_frame_from(kept.size) do |frame|
          kept << frame.unpack("s<*").each_slice(2).map { |pair| pair[first].to_i.abs }.max.to_i
        end
        kept.dup
      end

      # The pitch each frame is heard at, in hertz, oldest first (FramePitch), or nil for a frame with
      # none: one at or under +heard_above+ (its loudest sample), a noise, or two notes at once. The
      # two speakers are heard as one. Each frame's pitch is its own: the frame before is only room
      # to look back into for a note under about 120 Hz, whose two waves do not fit in half a frame
      # (FramePitch). +rate+ is the samples a second on each speaker. Worked out each time it is
      # asked, on the heard frames alone: it is for one voice heard alone, which only a comparison of
      # pitch plays.
      def pitch_by_frame(rate:, heard_above:)
        before = []
        each_frame.map do |frame|
          samples = frame.unpack("s<*")
          heard = FrameSound.loudest_of(samples) > heard_above
          mixed = samples.each_slice(2).map { |left, right| (left + (right || left)) / 2.0 }
          (FramePitch.hertz_of(mixed, rate: rate, before: before) if heard).tap { before = mixed }
        end
      end

      # The sound of the whole run as one String of samples, which for a long run is all of
      # it in memory at once.
      def bytes = (@file ? File.binread(@file.path) : "".b) << @recent.join

      private

      def refuse_frames_not_count!(given)
        return if given.is_a?(Integer) && given.positive?

        raise ArgumentError, "`frames_in_memory:` was #{given.inspect}. It is how many frames of sound are held in " \
                             "memory, so it must be a whole number, 1 or more. " \
                             "`frames_in_memory: #{FRAMES_IN_MEMORY}` is one minute of play."
      end

      # A frame is found in the file by its length, since frames are not all the same size:
      # the console's sound clock and its picture clock do not divide evenly.
      def write_recent_frames
        @file ||= Tempfile.new(["sound", ".raw"], @folder).tap(&:close)
        File.open(@file.path, "ab") { |file| @recent.each { |frame| file.write(frame) } }
        @written_lengths.concat(@recent.map(&:bytesize))
        @recent = []
      end

      # Each frame's sound from frame +from+ on, counted from 0: those of them in the file,
      # then those of them in memory.
      def each_frame_from(from, &)
        each_written_frame_from(from, &)
        @recent.drop([from - @written_lengths.size, 0].max).each(&)
      end

      # The file is opened only when a frame that is wanted is in it, and read from that
      # frame on: where a frame starts is the lengths of the frames before it added up.
      def each_written_frame_from(from)
        return unless @file && from < @written_lengths.size

        File.open(@file.path, "rb") do |file|
          file.seek(@written_lengths.first(from).sum)
          @written_lengths.drop(from).each { |length| yield file.read(length) }
        end
      end
    end
  end
end
