# frozen_string_literal: true

require "test_helper"
require "sound_comparison"
require "tmpdir"

# The desktop build's volume steps fall where the console's do, to the sample, not to the quarter of
# a frame the comparison of notes allows (test_gbc_sound_phase.rb holds the notes). A sequencer tick
# is 1/512 s, under half of that quarter frame, so a phase one tick off still passes a note's start
# and end. The steps are therefore read directly: the volume of each wave of a high note, and the
# time of each wave the volume falls on, counted from the note's first wave. A wave of 1760 Hz is
# 0.57 ms, a third of a tick, so the step is placed to a third of a tick.
class TestGBCSoundPhaseSteps < Minitest::Test
  include SoundComparison

  PITCH = 1760
  TICK_SECONDS = 1 / 512.0
  # A step is seen to the wave it falls in, in each recording, so two readings of one step may be a
  # wave of the note either side of each other: two waves, 1.1 ms. A tick off is three and a half.
  TWO_WAVES_SECONDS = 2.0 / PITCH
  FRAMES = 70
  # The volume falls a step for each of 15 levels; a step is a fifteenth of the first wave's height.
  LEVELS = 15

  private def beep_after_setup(spins)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      count = var :count, 0
      repeat(spins) { count += 1 } if spins.positive?
      enable_sound
      game_loop do
        count += 1
        beep PITCH, duty: :quarter, decay: :medium, volume: 15 if count == 4 + spins
      end
    end
    builder.finalize_program
    builder.program
  end

  # Each wave of +samples+ as [seconds, height]: where its rising edge is and how far it jumps, over
  # four samples (the emulator's output spreads an edge over a few).
  private def waves_of(samples, rate)
    edges = (0...(samples.size - 4)).map { |at| samples[at + 4] - samples[at] }
    top = edges.max.to_f
    return [] if top <= 0

    waves = []
    at = 0
    while at < edges.size
      if edges[at] > top / 4
        reach = (at...[at + 5, edges.size].min)
        waves << [at.fdiv(rate), edges[reach].max]
        at += (rate * 0.5 / PITCH).round
      else
        at += 1
      end
    end
    waves
  end

  # The seconds, from the note's first wave, of each wave where the volume has fallen a step.
  private def step_times(samples, rate)
    waves = waves_of(samples, rate)
    full = waves.first(3).map(&:last).sort[1]
    first = waves.first&.first
    volumes = waves.map { |_, height| (height * LEVELS / full.to_f).round }
    fallen = waves.each_index.select { |at| at.positive? && volumes[at] < volumes[at - 1] }
    fallen.map { |at| waves[at].first - first }
  end

  private def console_steps(program)
    heard = VBlank::Diagnostics::SoundRecording.of(program, on: :cartridge, frames: FRAMES + 3, only: :square2)
    step_times(heard.samples, heard.rate)
  end

  private def native_steps(program, first_tick)
    heard = VBlank::Diagnostics::SoundRecording.of(program, on: :native, frames: FRAMES, only: :square2, sequencer_first_tick: first_tick)
    step_times(heard.samples, heard.rate)
  end

  # Seconds from the blank that starts a pass to the write that sounds the beep: the console's
  # processor takes that long to reach it, and the desktop build sounds a note as its pass starts. A
  # step is read from the note's first wave, so the desktop's reads that much later than the
  # console's. It is read from the emulator, the write's moment and the blank before it
  # (NR24, bit 7: start the note).
  private def trigger_delay_seconds(program)
    kit = VBlank::Console.for(:gbc)
    kit.load_emulator!
    Dir.mktmpdir do |dir|
      path = File.join(dir, "steps.gbc")
      kit.builder.cartridge_for(program, title: "STEPS").write(path)
      core = RubyGBAEmulator::Core.new(path)
      begin
        core.watch(VBlank::Console::GBCHardware::NR24, true)
        blanks = []
        MOST_FRAMES.times do
          core.run_frame
          blanks << core.global_time
          write = core.take_changes.find { |change| change[:address] == VBlank::Console::GBCHardware::NR24 && change[:now].anybits?(0x80) }
          next unless write

          return (write[:cycle] - blanks.reverse.find { |blank| blank <= write[:cycle] }).fdiv(VBlank::Diagnostics::SoundPhase::COLOR.units_a_second)
        end
        flunk "the beep is never sounded"
      ensure
        core.destroy
      end
    end
  end

  MOST_FRAMES = 120

  private def steps_apart(program, first_tick_moved_by: 0)
    rate = Native::HeadlessRun::SOUND_RATE
    first_tick = VBlank::Diagnostics::SoundPhase.of(program, sample_rate: rate) + first_tick_moved_by
    ours = console_steps(program)
    theirs = native_steps(program, first_tick)
    flunk "the console's volume never steps" if ours.size < 4
    delay = trigger_delay_seconds(program)
    [ours, theirs, ours.zip(theirs).map { |one, other| other && (other - delay - one).abs }]
  end

  [150, 300, 450, 750, 900, 1050, 1500, 1800, 2000].each do |spins|
    define_method(:"test_the_volume_steps_fall_where_the_consoles_do_after_#{spins}_turns_of_setup") do
      ours, theirs, apart = steps_apart(beep_after_setup(spins))

      assert_operator theirs.size, :>=, ours.size - 1, "the desktop steps as often as the console"
      assert_operator apart.compact.max, :<=, TWO_WAVES_SECONDS, "steps: #{ours.first(6)} against #{theirs.first(6)}"
    end
  end

  # Nearest wrong: the first tick one sequencer tick later, as a skipped tick is, or earlier.
  [150, 450, 1500].each do |spins|
    [1, -1].each do |direction|
      define_method(:"test_a_phase_one_tick_#{direction.positive? ? 'late' : 'early'}_moves_the_steps_after_#{spins}_turns_of_setup") do
        tick = (Native::HeadlessRun::SOUND_RATE * TICK_SECONDS).round * direction
        _, _, apart = steps_apart(beep_after_setup(spins), first_tick_moved_by: tick)

        assert_operator apart.compact.max, :>, TWO_WAVES_SECONDS
      end
    end
  end
end
