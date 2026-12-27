# frozen_string_literal: true

module VBlank
  module Live
    # A play kept as what went into the game, not as pictures: the game's whole state at the moment
    # recording began, then every button reading and every change of the clock after it. Playing
    # the file again (InputReplay) loads the state and hands the game the same readings, so the
    # game draws and sounds as it did.
    #
    # The file is text, and lines are only ever added to its end:
    #
    #   vblank-recording 1
    #   title Snake
    #   made 2026-12-27 14:03:05
    #   rate 262144 4389           the console's frames a second, as two whole numbers
    #   data 9f2c...               a shell's game alone: the SHA-256 of the data pack it played with
    #   game 41ab...               the SHA-256 of the game's Ruby it was played on (KeptGames)
    #   state 412                  and the 412 lines of the state (Backends::Ruby's rg_state_write)
    #   clock 2026 12 27 14 3 5    only when it differs from the one before
    #   17 0 8                     17 frame boundaries in a row, each with the buttons 0 and 8
    #                              (a number a connected player, IR::Buttons.masks)
    #   state 412                  again, where a save state was loaded while recording
    #   end                        the recording was stopped; a file without it is one whose
    #                              program was killed, and is whole up to its last full line
    #
    # A line ending of a carriage return and a newline reads as a newline.
    class InputRecording
      VERSION = 1
      FIRST_WORD = "vblank-recording"
      END_LINE = "end"

      # A file that is not a recording this program reads, in words for the player.
      class Unreadable < StandardError; end

      # The date and time a reading of the computer's clock gave, as the game's clock takes it.
      ClockReading = Data.define(:year, :month, :day, :hour, :min, :sec)

      # +count+ frame boundaries in a row that read the buttons +masks+, the clock then reading
      # +clock+ (nil for none). +state+ is the state to load at the first of them, before anything
      # else of that boundary, and is nil for most.
      Run = Data.define(:count, :masks, :clock, :state)

      # Writes a recording to an open file, a line at a time, each in one write.
      class Writer
        def initialize(file) = @file = file

        def header(title:, made:, frame_rate:, data: nil, game: nil)
          @file.write("#{FIRST_WORD} #{VERSION}\ntitle #{title.to_s.tr("\n", " ")}\nmade #{made.strftime("%Y-%m-%d %H:%M:%S")}\n" \
                      "rate #{frame_rate.numerator} #{frame_rate.denominator}\n#{"data #{data}\n" if data}#{"game #{game}\n" if game}")
        end

        def state(text) = @file.write("state #{text.count("\n")}\n#{text}")
        def clock(reading) = @file.write("clock #{reading.to_h.values.join(" ")}\n")
        def readings(count, masks) = @file.write("#{count} #{masks.join(" ")}\n")
        def finish = @file.write("#{END_LINE}\n")
      end

      attr_reader :title, :made, :frame_rate, :runs

      # The SHA-256 of the data pack the game played with, nil where it had none, and of the
      # game's Ruby, nil for a recording made before recordings named it.
      attr_reader :data, :game

      # How many frame boundaries it holds readings for.
      def frames = runs.sum(&:count)

      # The console of the build that made it, as its first state names it; nil where it has none.
      def console = build_words&.first&.to_sym

      # Which build of the game made it: the digest its first state names (Network::Fingerprint).
      def digest = build_words&.last

      private def build_words = runs.first&.state&.match(/\Avblank-state \d+\nbuild (\S+) (\S+)\n/)&.captures

      # Whether it was stopped, rather than cut off where its program was.
      def complete? = @complete

      def self.read(path) = parse(File.binread(path))

      # The recording in +bytes+. A last line with no newline is left out, and so is a state block
      # that is not all there, unless it is the first one, which a recording cannot do without.
      def self.parse(bytes)
        lines = bytes.b.split("\n", -1)
        lines.pop # what follows the last newline: nothing, or a line cut short
        new(lines.each { |line| line.force_encoding(Encoding::UTF_8).delete_suffix!("\r") })
      end

      def initialize(lines)
        refuse_other_file!(lines.first)
        refuse_non_text!(lines)
        @complete = false
        @runs = []
        read_entries(lines, read_header(lines))
      end

      private

      def refuse_other_file!(first)
        word, version = first.to_s.scrub.split(" ", 2)
        raise Unreadable, "This file is not a recording of a game." unless word == FIRST_WORD
        return if version == VERSION.to_s

        raise Unreadable, "This recording is version #{version} of the format, and this program reads version #{VERSION}."
      end

      def refuse_damaged!(what) = raise(Unreadable, "This recording is damaged: #{what}.")

      def refuse_non_text!(lines)
        at = lines.index { |line| !line.valid_encoding? }
        refuse_damaged!("line #{at + 1} holds bytes that are not text") if at
      end

      # The lines between the first and the first state: gives back where that state starts.
      def read_header(lines)
        @title = header_text(lines, 1, "title")
        @made = header_text(lines, 2, "made")
        @frame_rate = rate_from(header_text(lines, 3, "rate"))
        at = 4
        @data = lines[at].delete_prefix("data ").tap { at += 1 } if lines[at]&.start_with?("data ")
        @game = lines[at].delete_prefix("game ").tap { at += 1 } if lines[at]&.start_with?("game ")
        at
      end

      def header_text(lines, at, word)
        line = lines[at].to_s
        refuse_damaged!("there is no line for its #{word}") unless line.start_with?("#{word} ")

        line.delete_prefix("#{word} ")
      end

      def rate_from(text)
        top, bottom = text.split.map { |word| Integer(word, exception: false) }
        refuse_damaged!("its frame rate is not two numbers") unless top&.positive? && bottom&.positive?

        Rational(top, bottom)
      end

      # The state whose "state N" line is at +at+, and where what follows it starts; nil for a block
      # that is not all there, as in a file cut short. Every line of a state after the two that name
      # it is a field, with a tab, and no line of the recording's own after its title has one: so a
      # block holding a line without a tab has a count that takes what is not the state's. A stopped
      # recording is never cut, so a block that runs out at the line that ends one is damage too.
      def take_state(lines, at)
        count = lines[at].to_s[/\Astate (\d+)\z/, 1] or return nil
        count = count.to_i
        block = lines[at + 1, count]
        short = block.length < count
        if block.drop(2).any? { |line| !line.include?("\t") } || (short && lines.last == END_LINE)
          refuse_damaged!("a state in it has the wrong number of lines")
        end
        return nil if short

        [block.map { |line| "#{line}\n" }.join, at + 1 + count]
      end

      def read_entries(lines, at)
        state, at = take_state(lines, at)
        refuse_damaged!("the file ends before its first state is whole") unless state

        clock = nil
        while at < lines.length
          line = lines[at]
          case line
          when /\Astate \d+\z/
            state, at = take_state(lines, at)
            break unless state

            next
          when /\Aclock ((?:-?\d+ ){5}-?\d+)\z/
            clock = ClockReading.new(*Regexp.last_match(1).split.map(&:to_i))
          when /\A\d+(?: \d+)+\z/
            count, *masks = line.split.map(&:to_i)
            refuse_damaged!("line #{at + 1} reads the buttons no times") if count.zero?

            @runs << Run.new(count: count, masks: masks.freeze, clock: clock, state: state)
            state = nil
          when END_LINE
            refuse_damaged!("there is more after its end") unless at == lines.length - 1

            @complete = true
          else
            refuse_damaged!("line #{at + 1} is not a line a recording has")
          end
          at += 1
        end
      end
    end
  end
end
