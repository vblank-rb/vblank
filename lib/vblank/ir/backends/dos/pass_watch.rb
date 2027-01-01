# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # What a DOS program had at two places inside every pass, which a look at a frame's end
        # cannot tell: by then the program can be anywhere in the next pass's work.
        #
        # The emulator records the processor each time it is about to run the instruction at one of
        # these labels (RubyDOSEmulator::Core#watch_arrivals), with words of the data segment as
        # they stand at that moment. The labels take no bytes, so a program that is read this way is
        # the same bytes as the shipped one.
        #
        # - Where a pass ends, before its wait for the retrace: its sounds are all logged and its
        #   song has taken its step (PassEnd). The program is marked as waiting before that work,
        #   not after it (Runtime.emit_frame), so a frame can end part way through it.
        # - Where its picture goes to the card, after the retrace: its palette is on the card by
        #   then, and stays until the next pass's retrace.
        class PassWatch
          # What the program had as a pass ended: how many sounds its log had counted, the number
          # of the song its player was on, and the buttons word of the pass (Frame::HELD), which
          # the retrace that follows writes the next pass's over. +logged+ is nil for a game with
          # no sound, and +playing+ for one with no player.
          PassEnd = Data.define(:logged, :playing, :held)

          PASS_ENDS_AT = "rt_pass_ends"
          SHOWS_AT = "rt_show_picture"
          # The wait a pass's end calls: a game on a sound driver's timer has one of its own.
          TIMER_WAIT_AT = "rt_sleep_and_mark_retrace"
          WAIT_AT = "rt_sleep_until_retrace"

          # +code_at+ is the linear address of the program's code, +labels+ each label of the code
          # by its offset in it (Places#labels), +data_at+ the linear address of the data segment
          # and +places+ each of the runtime's words by its offset in it.
          def initialize(code_at:, labels:, data_at:, places:)
            word = ->(name) { places.key?(name) ? data_at + places.fetch(name) : nil }
            @ends_at = code_at + labels.fetch(PASS_ENDS_AT)
            @wait_at = code_at + labels.fetch(labels.key?(TIMER_WAIT_AT) ? TIMER_WAIT_AT : WAIT_AT)
            @shows_at = code_at + labels.fetch(SHOWS_AT)
            passes = word.call(Runtime::Frame::PASSES)
            @logs = places.key?(Runtime::Sound::LOGGED)
            @plays = places.key?(Runtime::Music::PLAYING)
            # An arrival keeps two words, so the end of a pass takes both places.
            @words = { @ends_at => [passes, word.call(Runtime::Sound::LOGGED)].compact,
                       @wait_at => [word.call(Runtime::Frame::HELD), word.call(Runtime::Music::PLAYING)].compact,
                       @shows_at => [passes] }
            @ends = {}
            @ending = nil
            @sent_pass = 0
          end

          # What the emulator is told to watch: each address, with the linear addresses of the words
          # kept at it.
          def watches = @words

          # The latest pass whose picture the program has gone to send to the card, 0 for none.
          attr_reader :sent_pass

          # What the program had as +pass+ ended, or nil for a pass that has not ended.
          def end_of(pass) = @ends[pass]

          # Takes its own arrivals from what the emulator recorded (Core#take_arrivals), yielding
          # each pass that ended among them with its PassEnd, and returns the rest.
          def read(dropped, records)
            unless dropped.zero?
              raise RunComparison::CannotAnswer, "the emulator dropped #{dropped} records of where the program's " \
                                                 "passes ended, so the run cannot read them"
            end

            records.reject do |address, _clock, first, second|
              case address
              when @ends_at then @ending = [first, second]
              when @wait_at
                # The same wait is also called outside a pass's end (the start, a halt).
                if @ending
                  pass, logged = @ending
                  @ending = nil
                  @ends[pass] = PassEnd.new(logged: (logged if @logs), playing: (second if @plays), held: first)
                  yield pass, @ends[pass]
                end
              when @shows_at then @sent_pass = first
              end
              @words.key?(address)
            end
          end
        end
      end
    end
  end
end
