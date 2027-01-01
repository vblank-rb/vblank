# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # Refuses a game whose sound driver names a timer when the sound program
        # (Lowering::Sound.sound_program?) cannot play its sound.
        #
        # The console's own player keeps the blank's beat and cannot follow a timer. A game on that
        # player would play its sound on other beats than the interpreter does, and nothing would say so.
        # So the build stops, and the message names each check that failed. What a wake costs is not
        # one of them: a game whose wakes can run long builds, and the build warns
        # (SNES#slow_wake_findings). A game that names no timer is not looked at here: it builds on
        # either player as before.
        module SoundProgramRefusal
          # Raises the refusal where +program+ names a timer, plays sound, and the sound program
          # cannot play it, or, on a board with a Super FX (+chip+), sends a request at a screen row
          # with no timer at all.
          def self.refuse!(program, chip:)
            refuse_row_request_on_chip!(program) if chip
            return unless IR::SoundTimeline.of(program, program.described_console).timer?
            return unless program.walk.any? { |node| %i[play_song play_from_list play_sound_effect].include?(node.kind) }
            return if Lowering::Sound.sound_program?(program, chip: chip)

            reasons = reasons_for(program, chip: chip)
            raise LoweringError, message(reasons, driver_removable: own_voice_songs(program).empty?)
          end

          # A request at a screen row is the sound program's to send, and a game with no timer has
          # none of the refusal above to say that for it.
          def self.refuse_row_request_on_chip!(program)
            return if IR::SoundTimeline.of(program, program.described_console).timer?
            return unless program.walk.any? { |node| IR::Tunes::ROW_REQUESTS.include?(node.kind) && node.sent_after_rows }

            raise LoweringError, "The board has a Super FX chip. A request with `sent_after_rows:` needs the sound " \
                                 "program, and it cannot run on that board. To fix this, remove `sent_after_rows:`."
          end

          # The text of each check of Lowering::Sound.sound_program? that +program+ fails, in the order they are asked.
          # Never empty: a failure no check above names is said as one more reason.
          def self.reasons_for(program, chip:)
            found = []
            unless program.walk.any? { |node| %i[play_song play_from_list play_sound_effect].include?(node.kind) }
              found << "The game never asks for a song or a sound effect to play, so the sound program has nothing to play."
            end
            found << "The board has a Super FX chip. The sound program cannot run on that board." if chip
            own = Lowering::Sound.own_sound_count(program)
            if own > Lowering::Sound::MOST_OWN_SOUNDS
              found << "The game has #{own} different beeps, noises and waves of its own. The sound program can name " \
                       "#{Lowering::Sound::MOST_OWN_SOUNDS}. Use fewer different ones."
            end
            found.concat(effect_reasons(program))
            found.concat(timer_reasons(program))
            found.concat(note_voice_reasons(program))
            found.concat(recording_reasons(program))
            found << "A recorded part is one the sound program cannot play." unless Lowering::Sound.recorded_parts_played?(program)
            found << "A song that plays once has a length the sound program cannot count." unless Lowering::Sound.ends_counted?(program)
            found << "The game asks for sound in a way the sound program does not play yet." if found.empty?
            found
          end

          # What the sound program does not play yet of the game's own `play` and `stop`, each
          # named with the recording and, where it is in the way, what it is beside.
          def self.recording_reasons(program)
            effects = IR::Tunes.effects(program)
            Lowering::Sound.recording_blocks(program).map do |block|
              named = block.recording ? "the recording :#{block.recording}" : "a recording"
              case block.why
              when :recorded_part
                "The game uses `play` or `stop` on #{named}, and the #{effects.include?(block.beside) ? 'sound effect' : 'song'} " \
                  "#{block.beside.inspect} has a recorded part. The sound program cannot do both yet."
              when :loop
                "A `play` of #{named} has `loop: true`. The sound program does not loop one yet beside a song or a sound effect."
              when :shape
                "The game uses `play` on #{named}, which has an envelope. The sound program does not play that yet " \
                  "beside a song or a sound effect."
              when :recordings
                "The game has #{block.count} recordings. The sound program can name #{Lowering::Sound::MOST_PROGRAM_RECORDINGS}."
              when :plays
                "The game has #{block.count} different plays of recordings, each a recording, a pitch and a volume. " \
                  "The sound program can name #{Lowering::Sound::MOST_PROGRAM_PLAYS}."
              end
            end
          end

          def self.effect_reasons(program)
            lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
            names = lists.flat_map(&:effects)
            unless names.uniq.size == names.size && EffectPlan.new(IR::Tunes.declared_songs(program), lists).fits?
              return ["The sound effects do not fit in the sound program. It has room for a set number of effects, groups and parts."]
            end
            []
          end

          # Each song and sound effect with a note that names its own waveform or rattle, in a game
          # that sets its music volume. The console's own player refuses each
          # (SongTable#refuse_unmade_note_voices!), and the sound program plays a sound effect's.
          def self.own_voice_songs(program)
            return [] unless SNES::Music.follows_level?(program)

            IR::Tunes.declared_songs(program).select do |song|
              song.voices.any? { |part| IR::Tunes.notes_say_metallic?(part) } || IR::Tunes.notes_name_waves?([song])
            end
          end

          # Each song the sound program turns away for its notes' own waveforms and rattles, in the
          # words of the console's own player.
          def self.note_voice_reasons(program)
            effects = IR::Tunes.effects(program)
            own_voice_songs(program).reject { |song| effects.include?(song.name) }.map do |song|
              "The song #{song.name.inspect} has a note with its own `wave:` or `metallic:`, and the game sets its music volume. " \
                "Give `plays:` or `metallic:` to the part and not to its notes, or take `music_volume` out of the game."
            end
          end

          def self.timer_reasons(program)
            return [] if Lowering::Sound.timer_habits_played?(program)

            found = []
            found << fast_tempo_reason(program) if Lowering::Sound.ticks_past_wakes?(program)
            unless Runtime::SoundProgram.timer_clock(program)
              return found.unshift("The timer is not one the sound unit can make. Its rate must divide the 8000 counts a second of the sound unit's timer " \
                                   "into a whole number of counts, and its first wake must fall where the sound unit can place it." \
                                   "#{countable_rate_mend(program)}")
            end
            found << "A song changes its tempo. The sound program counts the timer with one steady tempo for each song." unless Lowering::Sound.songs_in_one_tempo?(program)
            return found unless found.empty?

            ["The sound driver's habits (the effects' count at a song's start, or silent music that stops ticks) are not a set the sound program plays."]
          end

          # The nearest rate that builds, where the game's own is not a whole number of the
          # timer's counts, or nothing where only the first wake is at fault.
          def self.countable_rate_mend(program)
            rate = IR::Tunes.effect_interrupt_rate(program)
            counts = Runtime::SoundProgram::TIMER_COUNTS_A_SECOND / Rational(rate)
            return "" if counts.denominator == 1 && counts.between?(1, Runtime::SoundProgram::MOST_TIMER_TARGET)

            console = program.described_console
            near = Console.for(console.name).sound_rate_near(rate, program, most: IR::Tunes.highest_interrupt_rate(console))
            " Set `interrupts_per_second:` to #{IR::Tunes.rate_literal(near)}."
          end

          # What Lowering::Sound.ticks_past_wakes? found, with what mends it in this game.
          def self.fast_tempo_reason(program)
            ticks = IR::Tunes.fastest_tick_rate(program)
            wakes = IR::Tunes.effect_interrupt_rate(program)
            "A song or sound effect has #{number_in_words(ticks)} ticks a second, and the timer wakes " \
              "#{number_in_words(wakes)} times a second. The sound program plays one tick a wake. #{fast_tempo_mend(program, ticks, wakes)}"
          end

          # The mends that work: a timer whose count divides the sound unit's 8000 counts a second
          # by a number small enough that the wakes keep up, a lower tempo, or both. A `song` block
          # has a tick a frame at any tempo, so no tempo mends one, and past 8000 ticks a second no
          # timer does.
          def self.fast_tempo_mend(program, ticks, wakes)
            counts = (Runtime::SoundProgram::TIMER_COUNTS_A_SECOND / Rational(ticks)).floor
            most = IR::Tunes.highest_interrupt_rate(program.described_console)
            fewest = (Runtime::SoundProgram::TIMER_COUNTS_A_SECOND / Rational(most)).ceil
            return "No timer that a build takes wakes that often. Lower the tempo." if counts < fewest

            second = Runtime::SoundProgram::TIMER_COUNTS_A_SECOND
            timer = IR::Tunes.rate_literal(Rational(second, counts))
            others = " Any #{second} / Nr with N from #{fewest} to #{counts} also works." if counts > fewest
            if block_songs_past?(program, wakes)
              "A `song` block always has #{VBlank::Audio::Score::FRAME_RATE} ticks a second. Set `interrupts_per_second:` to " \
                "#{timer}.#{others}"
            else
              "Lower the tempo, or set `interrupts_per_second:` to #{timer}.#{others}"
            end
          end

          # Whether +program+ has a song that may be a `song` block, and a block's ticks come
          # faster than +wakes+ a second. A block's song says a tick a frame, as a Score at that
          # tempo does.
          def self.block_songs_past?(program, wakes)
            frames = VBlank::Audio::Score::FRAME_RATE
            frames > wakes && IR::Tunes.declared_songs(program).any? do |song|
              !song.timer_rate && (!song.laid_in_ticks || song.tick_rates == [[0, Rational(frames)]])
            end
          end

          def self.number_in_words(number) = number.to_f.round(2).to_s.delete_suffix(".0")

          # +driver_removable+ where the game builds without its sound driver: not where a reason is
          # one the console's own player refuses the game for too (#own_voice_songs).
          def self.message(reasons, driver_removable:)
            mend = driver_removable ? ", or remove the sound driver" : ""
            "This game names a sound driver on a timer, and the Super Nintendo's sound program cannot play its sound. " \
              "The console's other player cannot follow a timer, so the game would sound different from the interpreter. Reasons:\n" \
              "#{reasons.map { |reason| "- #{reason}" }.join("\n")}\n" \
              "To fix this, change the game so the sound program can play it#{mend}."
          end
        end
      end
    end
  end
end
