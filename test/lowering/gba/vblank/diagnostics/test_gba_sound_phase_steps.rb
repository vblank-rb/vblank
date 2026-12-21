# frozen_string_literal: true

require "test_helper"
require "sound_comparison"
require "tmpdir"

# The desktop build's volume steps fall where the Advance's do, to the sample, not to the quarter
# of a frame the comparison of notes allows (test_native_sound_phase.rb holds the notes). The
# sequencer's grid step is 1/512 s (Diagnostics::SoundPhase::GRID_CLOCKS), under half of that
# quarter frame, so a phase one grid step off still passes a note's start and end. The steps are
# therefore read directly, as test_gbc_sound_phase_steps.rb reads the Color's: the volume of each
# wave of a high note, and the time of each wave the volume falls on, counted from the note's first
# wave. A wave of 1760 Hz is 0.57 ms, under a third of a grid step.
class TestGBASoundPhaseSteps < Minitest::Test
  include SoundComparison

  PITCH = 1760
  GRID_STEP_SECONDS = VBlank::Diagnostics::SoundPhase::GRID_CLOCKS.fdiv(VBlank::Diagnostics::SoundPhase::ADVANCE.units_a_second)
  # A step is seen to the wave it falls in, in each recording, so two readings of one step may be a
  # wave of the note either side of each other: two waves, 1.1 ms. A grid step off is three and a
  # half.
  TWO_WAVES_SECONDS = 2.0 / PITCH
  FRAMES = 70
  # The volume falls a step for each of 15 levels; a step is a fifteenth of the first wave's height.
  LEVELS = 15
  MOST_FRAMES = 120

  # A beep on pass +count+ == +at+ after +spins+ turns of setup. +sound_on+ is the pass sound is
  # first switched on: nil for before the game loop, as a game does by default.
  private def beep_after_setup(spins, sound_on: nil)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    builder.instance_eval do
      count = var :count, 0
      repeat(spins) { count += 1 } if spins.positive?
      enable_sound unless sound_on
      game_loop do
        count += 1
        enable_sound if sound_on && count == spins + sound_on
        beep PITCH, duty: :quarter, decay: :medium, volume: 15 if count == spins + (sound_on || 0) + 4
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
  # console's. It is read from the emulator: the write's moment and the blank before it (the start
  # bit of the second square voice's frequency register).
  private def trigger_delay_seconds(program)
    kit = VBlank::Console.for(:gba)
    kit.load_emulator!
    Dir.mktmpdir do |dir|
      path = File.join(dir, "steps.gba")
      kit.builder.cartridge_for(program, title: "STEPS").write(path)
      core = RubyGBAEmulator::Core.new(path)
      begin
        register = VBlank::Console::Hardware::REG_SOUND2CNT_H
        core.watch(register, true)
        blanks = []
        MOST_FRAMES.times do
          core.run_frame
          blanks << core.global_time
          write = core.take_changes.find { |change| change[:address] == register && change[:now].anybits?(0x8000) }
          next unless write

          return (write[:cycle] - blanks.reverse.find { |blank| blank <= write[:cycle] }).fdiv(VBlank::Diagnostics::SoundPhase::ADVANCE.units_a_second)
        end
        flunk "the beep is never sounded"
      ensure
        core.destroy
      end
    end
  end

  private def steps_apart(program, first_tick_moved_by: 0)
    rate = Native::HeadlessRun::SOUND_RATE
    first_tick = VBlank::Diagnostics::SoundPhase.of(program, sample_rate: rate)
    flunk "the phase of the console's sequencer is not read" if first_tick.nil?

    ours = console_steps(program)
    theirs = native_steps(program, first_tick + first_tick_moved_by)
    flunk "the console's volume never steps" if ours.size < 4
    delay = trigger_delay_seconds(program)
    [ours, theirs, ours.zip(theirs).map { |one, other| other && (other - delay - one).abs }]
  end

  [150, 300, 450, 750, 900, 1050, 1500, 1800, 2000].each do |spins|
    define_method(:"test_the_volume_steps_fall_where_the_advances_do_after_#{spins}_turns_of_setup") do
      ours, theirs, apart = steps_apart(beep_after_setup(spins))

      assert_operator theirs.size, :>=, ours.size - 1, "the desktop steps as often as the console"
      assert_operator apart.compact.max, :<=, TWO_WAVES_SECONDS, "steps: #{ours.first(6)} against #{theirs.first(6)}"
    end
  end

  # Nearest wrong: the first tick one grid step later, as a skipped step is, or earlier.
  [150, 450, 1500].each do |spins|
    [1, -1].each do |direction|
      define_method(:"test_a_phase_one_grid_step_#{direction.positive? ? 'late' : 'early'}_moves_the_steps_after_#{spins}_turns_of_setup") do
        step = (Native::HeadlessRun::SOUND_RATE * GRID_STEP_SECONDS).round * direction
        _, _, apart = steps_apart(beep_after_setup(spins), first_tick_moved_by: step)

        assert_operator apart.compact.max, :>, TWO_WAVES_SECONDS
      end
    end
  end

  # A game that first switches its sound on inside the game loop: the phase is the console's too,
  # read from where that write falls, and never a default that is silently another.
  [150, 450].each do |spins|
    define_method(:"test_the_volume_steps_fall_where_the_advances_do_when_sound_is_switched_on_in_the_loop_after_#{spins}_turns_of_setup") do
      ours, theirs, apart = steps_apart(beep_after_setup(spins, sound_on: 3))

      assert_operator theirs.size, :>=, ours.size - 1
      assert_operator apart.compact.max, :<=, TWO_WAVES_SECONDS, "steps: #{ours.first(6)} against #{theirs.first(6)}"
    end
  end

  # A game that never switches its sound on has no phase to read: a check against the console says
  # so in plain words, and does not hand the desktop build a default.
  def test_a_game_that_never_switches_its_sound_on_has_no_phase_and_says_so
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    builder.instance_eval { game_loop { wait_vblank } }
    builder.finalize_program

    error = assert_raises(ArgumentError) { VBlank::Diagnostics::SoundPhase.of(builder.program, sample_rate: Native::HeadlessRun::SOUND_RATE) }

    assert_match "sound", error.message
  end
end
