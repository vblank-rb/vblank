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
        # So the build stops, and the message names each check that failed, with the figures the check
        # measured. A game that names no timer is not looked at here: it builds on either player as before.
        module SoundProgramRefusal
          # Raises the refusal where +program+ names a timer, plays sound, and the sound program cannot play it.
          # +chip+ is whether the board has a Super FX.
          def self.refuse!(program, chip:)
            return unless IR::SoundTimeline.of(program, program.described_console).timer?
            return unless program.walk.any? { |node| %i[play_song play_from_list play_sound_effect].include?(node.kind) }
            return if Lowering::Sound.sound_program?(program, chip: chip)

            reasons = reasons_for(program, chip: chip)
            raise LoweringError, message(reasons)
          end

          # The text of each check of Lowering::Sound.sound_program? that +program+ fails, in the order they are asked.
          # Never empty: a failure no check above names is said as one more reason.
          def self.reasons_for(program, chip:)
            found = []
            found << "The board has a Super FX chip. The sound program cannot run on that board." if chip
            found.concat(effect_reasons(program))
            found.concat(timer_reasons(program))
            found << "A recorded part is one the sound program cannot play." unless Lowering::Sound.recorded_parts_played?(program)
            found << "A song that plays once has a length the sound program cannot count." unless Lowering::Sound.ends_counted?(program)
            found << "The game asks for sound in a way the sound program does not play yet." if found.empty?
            found
          end

          def self.effect_reasons(program)
            lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
            names = lists.flat_map(&:effects)
            unless names.uniq.size == names.size && EffectPlan.new(IR::Tunes.declared_songs(program), lists).fits?
              return ["The sound effects do not fit in the sound program. It has room for a set number of effects, groups and parts."]
            end
            return [] if EffectWakeCost.passed_over?

            cost = EffectWakeCost.from_program(program)
            return [] if cost.fits? || cost.tick_cycles.nil?

            wake_cost_reasons(cost) + at_once_reasons(program)
          end

          # Where the game names `effects_at_once:`, the number that fits in its place (EffectWakeCost.most_at_once_that_fits).
          def self.at_once_reasons(program)
            named = IR::Tunes.effects_at_once(program) or return []
            most = EffectWakeCost.most_at_once_that_fits(program)
            if most.nil?
              ["The sound driver names `effects_at_once: #{named}`. Not even one effect at a time fits in one tick. Make the effects simpler."]
            else
              ["The sound driver names `effects_at_once: #{named}`. The sound program cannot run that many effects at once inside one tick. " \
               "The most it can run is #{most}. Use `effects_at_once: #{most}` or a lower number, or leave it out."]
            end
          end

          def self.wake_cost_reasons(cost)
            limit = cost.tick_cycles - EffectWakeCost::WAKE_MARGIN
            found = []
            found << "The dearest wake takes #{cost.wake} cycles. It must end within #{limit} cycles, which is one tick of #{cost.tick_cycles} cycles " \
                     "less a margin of #{EffectWakeCost::WAKE_MARGIN}." if cost.wake > limit
            found << "The dearest key-on takes #{cost.key_on} cycles. It must come within one tick of #{cost.tick_cycles} cycles." if cost.key_on > cost.tick_cycles
            found
          end

          def self.timer_reasons(program)
            return [] if Lowering::Sound.timer_habits_played?(program)

            unless Runtime::SoundProgram.timer_clock(program)
              return ["The timer is not one the sound unit can make. Its rate must divide the 8000 counts a second of the sound unit's timer " \
                      "into a whole number of counts, and its first wake must fall where the sound unit can place it."]
            end
            return ["A song changes its tempo. The sound program counts the timer with one steady tempo for each song."] unless Lowering::Sound.songs_in_one_tempo?(program)

            clock = Runtime::SoundProgram.timer_clock(program)
            if clock.at_once && clock.starts_on_tick
              return ["The sound driver names `effects_at_once: #{clock.at_once}` and `effects_start: :on_next_tick`. " \
                      "The sound program cannot use both. Remove `effects_at_once:` or `effects_start: :on_next_tick`."]
            end

            ["The sound driver's habits (the effects' count at a song's start, or silent music that stops ticks) are not a set the sound program plays."]
          end

          def self.message(reasons)
            "This game names a sound driver on a timer, and the Super Nintendo's sound program cannot play its sound. " \
              "The console's other player cannot follow a timer, so the game would sound different from the interpreter. Reasons:\n" \
              "#{reasons.map { |reason| "- #{reason}" }.join("\n")}\n" \
              "To fix this, change the game so the sound program can play it, or remove the sound driver."
          end
        end
      end
    end
  end
end
