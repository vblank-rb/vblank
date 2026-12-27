# frozen_string_literal: true

require "zlib"

module VBlank
  module IR
    module Backends
      # What tells a lowered game from the same game on the interpreter, the one comparison every
      # checked run makes: the game as C (Native::CheckedRun), as JavaScript (JS::CheckedRun) and as
      # a Game Boy Color cartridge (GBC::CheckedRun) each play their game, play the same buttons on
      # the interpreter, and hand the two runs' Moments to #first_difference. The rest compare the
      # sound log, the mixed sound, the sounds lost and the save memory, at the end of a run.
      #
      # Each says what it found in words a person can act on, with the side being checked named
      # by #lowered_side, which a checked run gives its own name.
      module RunComparison
        # Where a game had got to at one frame boundary, or (+frame+ :end) when the run stopped:
        # every variable, the picture as a check number (see .picture_check), how long the sound
        # log was, the sprites it last drew, its lists and pools as Reference#game_state reads
        # them, and the recordings the mixer is sounding, a voice each in the order of the voices —
        # which shows whose voice a new note took; and whether the cartridge's motor runs on the frame
        # the picture is (Reference#motor_on?), off on a console without one.
        Moment = Data.define(:frame, :variables, :picture, :sounds, :sprites, :collections, :sounding, :motor) do
          def initialize(frame:, variables:, picture:, sounds:, sprites:, collections: { lists: {}, pools: {} },
                         sounding: [], motor: false)
            super
          end

          # This moment read as the game +program+ declared it, by its names (RecordedFrame).
          def read_with(program) = RecordedFrame.new(variables: variables, program: program)
        end

        # A recorded frame, read by the game's names, as every reader of a running game answers
        # them (IR::ReadingByName): a variable in the game's units, a sprite, a background, the
        # music's loudness. What a checked run records of a frame (a Moment, or the native run's
        # Differences::Snapshot) keeps only its +variables+, the stored numbers by name, so it is
        # read through the program that made them.
        RecordedFrame = Data.define(:variables, :program) do
          include IR::ReadingByName

          # A variable's stored number on this frame, 0 for one the game had not written yet.
          def raw_var(name) = variables.fetch(name, 0)

          private

          def read_program = program
        end

        # Raised for something a test asks of the interpreter that a lowered run cannot answer yet:
        # the lowering has a gap to fill, or that one test wants its lowering's skip.
        class CannotAnswer < StandardError; end

        # The cartridge stopped itself where the interpreter goes on, such as at a processor fault
        # or past a limit of its console that only the running game can find. A run of the suite
        # takes it as a question the cartridge cannot answer, and a check of a game's own test as a
        # fault of the game on that console (Testing::CartridgeRun).
        class CartridgeStopped < CannotAnswer; end

        # Raised when a cartridge does not end a pass in the frames any pass may take: the console
        # is stuck in it, where the interpreter ends every pass. That is a fault of the lowering,
        # never a part it does not make yet, so a test fails on it rather than skipping.
        class StuckPass < StandardError; end

        # Raised for a question only the interpreter has an answer to, now and later: its step
        # budget, its count of steps, a pass told to take several frames. No lowered run keeps
        # them. So a test that asks one is a test of the interpreter, and on a checked run it
        # fails saying so, rather than skipping as if the lowering had a gap to fill.
        class AsksTheInterpreter < StandardError
          def initialize(question)
            super("this test asks #{question}, and only the interpreter has that. To fix this, give the " \
                  "run `frames:` where that is what the test means. Or put the test inside " \
                  "`interpreter_tests do ... end`, which only the interpreter's run plays.")
          end
        end

        # Raised by a checked run whose lowered side and the interpreter disagreed. The message says
        # the frame or the pass, and everything that differs there.
        class Disagreement < StandardError; end

        # A picture as one number: the CRC-32 of its pixels, two bytes each with the low byte first.
        #
        # The pixels are packed into one String each Ractor keeps, not a new one of the picture's size
        # (over 100 KB) for every pass of every checked run.
        def self.picture_check(shown)
          packed = Ractor.current[:picture_check_pixels] ||= String.new(encoding: Encoding::BINARY)
          packed.clear
          shown.pack("v*", buffer: packed)
          Zlib.crc32(packed)
        end

        # The interpreter's +screen+ as a colour for each of +width+ × +height+ pixels, the size of
        # the cartridge's picture. A screen that size hands the whole picture over; walking it a
        # pixel at a time in Ruby is most of what a short checked run would otherwise spend.
        def self.pixels_over(screen, width, height)
          if screen.width == width && screen.height == height
            shown = screen.shown
            return pixels_without_gaps(shown)
          end

          (0...height).flat_map { |y| (0...width).map { |x| screen.pixel(x, y) || 0 } }
        end

        # +shown+ as it is, or with colour 0 for each pixel nobody painted (a nil). Whether a nil is there
        # is found by adding the numbers up, which raises a TypeError at the first nil: #include? calls ==
        # on every pixel, and #compact makes a second list the size of the picture on every pass, whether
        # or not there is a nil to take out. #sum over numbers does neither.
        def self.pixels_without_gaps(shown)
          shown.sum
          shown
        rescue TypeError
          shown.map { |color| color || 0 }
        end
        private_class_method :pixels_without_gaps

        # The variables of +program+ no checked run compares: each pool walk's own (IR::WalkShape#own_variables)
        # and the count of its turns, the index of the repeat the walk is. The builder makes them for the
        # walk, no game can name them, and every walk writes each before it reads it, so what one holds
        # between walks is nothing the game can see. A lowering that steps a walk its own way
        # (SNES::Lowering#emit_stepped_walk) keeps those numbers in registers and memory of its own, and
        # writes back only what the walk reads.
        def self.uncompared_variables(program)
          program.walk.each_with_object(Set.new) do |node, names|
            next unless node.kind == :repeat && node.pool_walk

            names.merge(node.pool_walk.own_variables)
            names << node.index if node.index
          end
        end

        # The variables of +program+ this console's run does not compare (.uncompared_variables, and
        # any more that a console's run adds).
        def uncompared_variables(program) = RunComparison.uncompared_variables(program)

        # The first moment +got+ (the lowered side) disagrees with +want+ (the interpreter) on, said
        # as the frame and everything that differs there; nil when they agree throughout. The
        # variables named in +uncompared+ (.uncompared_variables) are left out.
        def first_difference(want, got, uncompared: Set.new)
          if want.map(&:frame) != got.map(&:frame)
            return "how far the run went: the interpreter stopped after frame #{last_frame(want)}, " \
                   "the #{lowered_side} after frame #{last_frame(got)}"
          end

          want.zip(got).each do |reference, lowered|
            differences = variable_differences(variables_compared(reference.variables, uncompared), variables_compared(lowered.variables, uncompared))
            differences << "the picture differs" if reference.picture != lowered.picture
            if reference.sounds != lowered.sounds
              differences << "the sound log holds #{lowered.sounds} entries in the #{lowered_side} and " \
                             "#{reference.sounds} in Reference"
            end
            differences.concat([sprites_difference(reference.sprites, lowered.sprites)].compact)
            differences.concat(collections_differences(reference.collections, lowered.collections))
            if reference.sounding != lowered.sounding
              differences << "the mixer sounds #{lowered.sounding.inspect} in the #{lowered_side} and " \
                             "#{reference.sounding.inspect} in Reference"
            end
            if reference.motor != lowered.motor
              on = ->(motor) { motor ? "on" : "off" }
              differences << "the motor is #{on.call(lowered.motor)} in the #{lowered_side} and " \
                             "#{on.call(reference.motor)} in Reference"
            end
            return "#{heading(reference.frame)}: #{differences.join('; ')}" if differences.any?
          end
          nil
        end

        # How the whole game of +got+ (ReadingBack#game_state) differs from that of +want+ in words,
        # or nil. The variables named in +uncompared+ are left out.
        def game_state_difference(want, got, uncompared: Set.new)
          differences = variable_differences(want[:vars].except(*uncompared), got[:vars].except(*uncompared))
          differences += collections_differences(want, got)
          differences.join("; ") unless differences.empty?
        end

        # Each list and each pool field +got+ holds differently from +want+, said with both.
        def collections_differences(want, got)
          lists = (want[:lists].keys | got[:lists].keys).filter_map do |name|
            mine, theirs = got[:lists][name], want[:lists][name]
            "list :#{name}: #{lowered_side} has #{mine.inspect}, Reference #{theirs.inspect}" if mine != theirs
          end
          fields = (want[:pools].keys | got[:pools].keys).flat_map do |pool|
            mine, theirs = got[:pools].fetch(pool, {}), want[:pools].fetch(pool, {})
            (theirs.keys | mine.keys).filter_map do |field|
              next if mine[field] == theirs[field]

              "pool :#{pool} field :#{field}: #{lowered_side} has #{mine[field].inspect}, Reference #{theirs[field].inspect}"
            end
          end
          lists + fields
        end

        # The first entry of the sound log the two disagree on, or nil when every entry is the same.
        def sounds_difference(want, got)
          at = (0...[want.size, got.size].max).find { |index| want[index] != got[index] }
          at && "entry #{at} of the sound log: #{lowered_side} has #{got[at].inspect}, Reference #{want[at].inspect}"
        end

        # The first entry of the sound log, in moment order, that the two made at different moments
        # or by different wakes (Reference#timed_audio), or nil when every entry is at the same
        # moment.
        def timed_sounds_difference(want, got)
          timing = ->(timed) { timed && [timed.moment, timed.wake, timed.entry] }
          at = (0...[want.size, got.size].max).find { |index| timing.(want[index]) != timing.(got[index]) }
          at && "entry #{at} of the sound log in moment order: #{lowered_side} has #{timing.(got[at]).inspect}, " \
                "Reference #{timing.(want[at]).inspect}"
        end

        # One entry of a cartridge's sound log with the moment the cartridge made it at, on the
        # interpreter's axis (IR::SoundTimeline: the console's clock from the start of pass 0).
        MadeEntry = Data.define(:entry, :moment)

        # The first wake of the interpreter (Reference#timed_audio, an entry whose wake is not nil)
        # whose entries the cartridge made too early, too late or not at all, in words, or nil.
        # +made+ is every MadeEntry of the cartridge. No entry of a wake may come before the wake's
        # moment, and the first entry of a wake may come no more than +latest+ after it, which is
        # the console's own latency (what it takes to reach the wake's routine, a number each
        # console's checked run gives with the measurement it comes from). The rest of a wake's
        # entries follow the first as that wake's work goes on, which a wake with a good deal to do
        # spends longer on, so each of those is held only to come after the wake. A wake that was
        # held back and played with the pass's wait, as a lowering that batches its wakes does,
        # makes its first entry up to a frame late and fails here, however the pass's log ends up.
        #
        # The game's own sound (a wake of nil) is stamped at its pass's end on the interpreter and
        # made where the game asks for it on the cartridge, so it is not compared here: the log's
        # order and the end-of-pass counts hold it. A wake whose moment is after +ran_to+ is not
        # asked of the cartridge, which may not have run that far.
        #
        # The game's own entries are taken off what the cartridge made first, each the first entry
        # made that is the same, so a wake's entry the game also makes (a recording played, and the
        # same recording coming round) is matched to the cartridge's entry of the wake and not the
        # game's.
        #
        # An entry is taken to be the first one the cartridge made that is not yet taken for an
        # earlier wake, so a game that makes the same entry at every wake is told the way the
        # interpreter tells it.
        #
        # +latest+ is a number, or a callable given a wake's moment and answering that wake's
        # bound, for a console whose wake does work in proportion to what it was asked for.
        #
        # +calls+ is, for a sound started where the game asked, by the call's moment, how long
        # after it the cartridge's call began and returned: every entry of it is made in that.
        def wake_moments_difference(want, made, latest:, ran_to:, calls: {})
          free = made.sort_by(&:moment)
          want.reject(&:wake).each { |own| (at = free.index { |held| held.entry == own.entry }) && free.delete_at(at) }
          wakes = want.select(&:wake).take_while { |timed| timed.moment <= ran_to }
                      .group_by { |timed| [timed.wake, (timed.moment if calls.key?(timed.moment.to_r))] }
          wakes.each do |(wake, at_call), entries|
            made_within = at_call && calls.fetch(at_call.to_r)
            bound = made_within ? made_within.end : (latest.respond_to?(:call) ? latest.call(entries.first.moment) : latest)
            where = "wake #{wake.number} (#{wake.clock}) at #{entries.first.moment.to_f.round} of the console's clock"
            lates = entries.map do |timed|
              at = free.index { |held| held.entry == timed.entry }
              return "#{where}: #{timed.entry.inspect} was never made by the cartridge, though the interpreter's wake made it" unless at

              free.delete_at(at).moment - timed.moment
            end
            return "#{where}: the cartridge made #{entries[lates.index(&:negative?)].entry.inspect} #{-lates.min.to_f.round} before it" if lates.min.negative?
            # Every entry of a call is made between its own call's start and return.
            next if made_within ? lates.all? { |late| made_within.cover?(late) } : lates.min <= bound

            if made_within
              return "#{where}: the cartridge made an entry of the call outside it, #{lates.map { |late| late.to_f.round }} " \
                     "after its moment where the call ran from #{made_within.begin} to #{made_within.end}"
            end

            return "#{where}: the cartridge made its first entry #{lates.min.to_f.round} after it, where only up to #{bound} " \
                   "after is the console's own latency"
          end
          nil
        end

        # The first frame's slice of mixed sound the two disagree on — the frame and the first
        # sample in it — or nil when they made the same bytes throughout.
        def mix_difference(want, got)
          return "how many frames were mixed: the #{lowered_side} mixed #{got.size}, Reference #{want.size}" if want.size != got.size

          frame = want.each_index.find { |index| want[index] != got[index] } or return nil
          sample = (0...[want[frame].size, got[frame].size].max).find { |index| want[frame][index] != got[frame][index] }
          "frame #{frame + 1} of the mix, sample #{sample}: #{lowered_side} has #{got[frame][sample].inspect}, " \
            "Reference #{want[frame][sample].inspect}"
        end

        # How many sounds each lost to a full mixer, and the most voices the music held at one of
        # those moments, when the two disagree.
        def drops_difference(want, got)
          return nil if [want.dropped, want.music_held] == [got.dropped, got.music_held]

          "the sounds lost to a full mixer: the #{lowered_side} lost #{got.dropped} with the music holding at most " \
            "#{got.music_held}, Reference #{want.dropped} with #{want.music_held}"
        end

        # The first byte of save memory the two ended a run disagreeing on, or nil when the two
        # chips hold the same bytes throughout.
        def save_difference(want, got)
          wanted = want.to_sav
          held = got.to_sav
          return nil if wanted == held

          at = (0...[wanted.bytesize, held.bytesize].max).find { |index| wanted.getbyte(index) != held.getbyte(index) }
          format("save memory at 0x%<at>X: #{lowered_side} has 0x%<got>02X, Reference 0x%<want>02X", at: at,
                                                                                        got: held.getbyte(at) || 0,
                                                                                        want: wanted.getbyte(at) || 0)
        end

        # The first of the sprites drawn that the two disagree on, counted from the back, or nil
        # when they drew the same ones in the same places showing the same pictures.
        def sprites_difference(want, got)
          at = (0...[want.size, got.size].max).find { |index| want[index] != got[index] }
          at && "sprite #{at} of those drawn: #{lowered_side} has #{sprite_in_words(got[at])}, Reference #{sprite_in_words(want[at])}"
        end

        # What the side being checked against the interpreter is called: the game as C, unless the
        # checked run names it otherwise.
        def lowered_side = "C"

        def heading(frame) = frame == :end ? "the end of the run" : "frame #{frame}"
        def last_frame(moments) = moments.map(&:frame).grep(Integer).max || 0

        private

        def variables_compared(variables, uncompared) = uncompared.empty? ? variables : variables.except(*uncompared)

        def sprite_in_words(row) = row ? "#{row.name.inspect} at (#{row.x}, #{row.y}) showing #{row.picture.inspect}" : "none"

        # Every variable the two disagree on, said as "name: C has 2, Reference 1". Both ways: a
        # variable the interpreter wrote and the lowered side never kept is a variable the lowering
        # lost track of, which comparing only what the lowered side kept would never notice.
        def variable_differences(want, got)
          unkept = (want.keys - got.keys).map { |name| "#{name}: the #{lowered_side} does not keep it" }
          wrong = got.filter_map do |name, value|
            expected = want.fetch(name, 0)
            "#{name}: #{lowered_side} has #{value}, Reference #{expected}" if expected != value
          end
          # The framework's own names start with two underscores. The game's come first.
          (unkept + wrong).partition { |words| !words.start_with?("__") }.flatten(1)
        end
      end
    end
  end
end
