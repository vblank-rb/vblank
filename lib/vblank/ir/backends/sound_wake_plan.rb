# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # How a cartridge counts the wakes of a sound driver's timer
      # (`sound_driver interrupts_per_second:`), worked out from the program once and written as
      # whole numbers a runtime can keep. The interpreter counts the same wakes at their exact
      # moments (IR::SoundTimeline, Reference::SoundProgram), so a runtime that adds these numbers
      # wake by wake and frame by frame plays each wake in the frame, and the line of it, that the
      # interpreter does.
      #
      # A moment is kept in lines of the screen and a fraction of a line, as a count of +units+ to
      # the line, so that the driver's period and its first wake are both whole numbers of units. A
      # runtime adds +wake+ to the next wake's place each wake and takes a frame (lines a frame
      # times +units+) off it each frame, so nothing is divided and nothing drifts.
      module SoundWakePlan
        # +wake+ and +first+ are the period and the first wake's distance past blank 1, in lines
        # (Rationals); +units+ is what a line is counted in; +song_steps+ is, for each song as it
        # is numbered, what its count adds a wake from each tick of its own
        # (IR::Tunes.song_wake_steps); +effect_step+ is what the effects' count adds a wake,
        # IR::Tunes::CLOCK_MODULUS for a tick on every wake; the rest are the driver's habits
        # (Audio::SoundDriver); +shape_step+ is what the count of the shapes' frames adds a wake
        # (Audio::ShapeClock), nil where a wake is one frame of them or the game has none, and
        # +slides+ whether any note of the game slides.
        Plan = Data.define(:wake, :first, :units, :song_steps, :effect_step, :on_song_tempo,
                           :count_at_song_start, :starts_on_tick, :silent_stops_ticks,
                           :keeps_last_request, :effects_at_once, :shape_step, :slides) do
          # Can a wake make more than one tick due? Only a tempo faster than the wakes can, and a
          # game with none keeps the one walk a wake and pays nothing for a loop over the ticks.
          def multiple_ticks_per_wake?
            effect_step > IR::Tunes::CLOCK_MODULUS ||
              song_steps.any? { |stretches| stretches.any? { |_, step| step > IR::Tunes::CLOCK_MODULUS } }
          end

          # Must a runtime with 16-bit words keep the steps longer? A game whose wakes walk
          # several ticks must, and so must one with a song step of exactly a tick: that is
          # 65536, which is nought in 16 bits and would never come round. With
          # `effects_tempo: :song` the effects' own step is what the shared count adds before any
          # song, so it is one too.
          def wide_steps?
            multiple_ticks_per_wake? ||
              (on_song_tempo && effect_step == IR::Tunes::CLOCK_MODULUS) ||
              song_steps.any? { |stretches| stretches.any? { |_, step| step == IR::Tunes::CLOCK_MODULUS } }
          end
        end

        module_function

        # The plan of a program whose driver names a timer, or nil. +most_units+ is the most a line
        # may be counted in, so that a fraction of a line times a frame's lines fits the runtime's
        # numbers.
        def of(program, most_units:)
          return nil unless IR::Tunes.effect_interrupt_rate(program)

          console = program.described_console
          timeline = IR::SoundTimeline.of(program)
          wakes = timeline.wakes_a_second
          wake = Rational(timeline.wake_period) / console.cycles_a_line
          first = Rational(timeline.first_wake - timeline.blank(1)) / console.cycles_a_line
          units = [wake.denominator.lcm(first.denominator), most_units].min
          steps = IR::Tunes.declared_songs(program).map { |song| IR::Tunes.song_wake_steps(song, wakes) }
          Plan.new(wake: wake, first: first, units: units, song_steps: steps,
                   effect_step: IR::Tunes.effect_tempo_step(program) || IR::Tunes::CLOCK_MODULUS,
                   on_song_tempo: IR::Tunes.effects_on_tune_tempo?(program),
                   count_at_song_start: IR::Tunes.effect_count_at_song_start(program),
                   starts_on_tick: IR::Tunes.effects_start_on_tick?(program),
                   silent_stops_ticks: IR::Tunes.silent_music_stops_ticks?(program),
                   keeps_last_request: IR::Tunes.keeps_last_request?(program),
                   effects_at_once: IR::Tunes.effects_at_once(program),
                   shape_step: (console.sound_shape_step(wakes) if IR::Tunes.steps_by_frame?(program)),
                   slides: IR::Tunes.slides?(program))
        end
      end
    end
  end
end
