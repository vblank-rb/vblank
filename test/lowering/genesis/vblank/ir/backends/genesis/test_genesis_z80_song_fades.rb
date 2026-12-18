# frozen_string_literal: true

require "test_helper"
require "stringio"

# A noise part whose hits fade (`decay:` on a Score::Part) played by the Z80
# (Runtime::ClockPlayer). The PSG has no loudness counting of its own, so the player steps a fading
# hit's loudness itself, once a song tick, with the count the 68000's player keeps (Runtime::Sound,
# rt_sound_fades): a step of loudness every `step` 64ths of a second, a frame being
# IR::Tunes::COUNTED_A_FRAME 256ths of a 64th, the first step a frame after the hit. A song of a
# clock-driven game is laid out a tick a frame. The interpreter's answer for how loud a hit is
# after some ticks is IR::Tunes.faded_volume.
class TestGenesisZ80SongFades < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Driver = Runtime::ClockDriver
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites
  Tunes = VBlank::IR::Tunes

  WAKES = 50

  # The retail driver's 95th percentile of the clock cycles after the Timer B overflow its steady
  # ticks write the noise voice's loudness for a step that follows no write of the voice's pitch in
  # its wake (457 steps, title tune frames 894 to 1500 of the retail cartridge, median 139770,
  # maximum 211029 cycles; the same measurement the falls are held to, since every such write there
  # is the noise voice's).
  RETAIL_STEADY_NOISE_STEP_P95_CYCLES = 156_144

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  # A noise part with a hit on tick 1 that fades at +decay+, and a second part that sounds a note on
  # every tick, so each tick's wake is known by the writes it makes.
  private def fading_and_ruler(decay: :fast, volume: 15, hits: [note(1, :A5, 20, volume: 15)])
    ruler = (0...24).map { |tick| note(tick, tick.even? ? :C5 : :D5, 1, volume: 5) }
    Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true,
              parts: [Score::Part.new(plays: :noise, decay: decay, volume: volume, notes: hits), Score::Part.new(notes: ruler)])
  end

  private def program_of(score)
    game = VBlank.game("Z80 FADES", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  Latch = Data.define(:value, :wake, :late_by)

  # The loudness writes of PSG voice +voice+ in the order made, each with the number of the wake it
  # was made in and its cycles after that wake's overflow.
  private def loudness_writes(score, voice, frames: 80)
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score), frames: frames) }
    overflows = run.z80_log.overflows
    starts = run.z80_log.arrivals.first.cycle
    run.sound_clock.sound_writes.filter_map do |chip, _register, value, clock|
      next unless chip == :psg && clock >= starts && (value & 0xF0) == (0x90 | (voice << 5))

      wake = overflows.rindex { |at| at <= clock } or next
      Latch.new(value: value & 0x0F, wake: wake, late_by: clock - overflows.fetch(wake))
    end
  end

  # The ticks (from the hit's, 1 on) the interpreter's count steps the volume on, with the
  # attenuation each leaves it at, for a hit struck at +volume+.
  private def expected_steps(volume, step, ticks = 40)
    volumes = (0..ticks).map { |n| Tunes.faded_volume(volume, step, n) }
    (1..ticks).filter_map { |n| [n, Chip::ATTENUATION.fetch(volumes.fetch(n))] if volumes.fetch(n) != volumes.fetch(n - 1) }
  end

  # The faded volume is the 68000's count: every frame adds COUNTED_A_FRAME, a step of volume leaves
  # each time `step` 64ths (a step of 256ths) have been counted, and the hit's own frame counts
  # nothing.
  def test_faded_volume_is_the_count_the_68000_player_keeps
    [1, 3, 5, 7].each do |step|
      counted = 0
      volume = 15
      (0..120).each do |frames|
        assert_equal volume, Tunes.faded_volume(15, step, frames), "step #{step}, #{frames} frames"
        counted += Tunes::COUNTED_A_FRAME
        while counted >= step * 256 && volume.positive?
          counted -= step * 256
          volume -= 1
        end
      end
    end
  end

  def test_a_hit_that_does_not_fade_holds_its_volume
    assert_equal 9, Tunes.faded_volume(9, 0, 500)
  end

  def test_the_z80_logs_a_fading_hit_as_the_interpreter_does
    program = program_of(fading_and_ruler)
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: 90) }.z80_log.entries
    interpreter = Reference.new.run(program, frames: 90).audio

    assert_operator z80.size, :>=, 20
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    assert(z80.any? { |entry| entry.first == :noise && entry.last.is_a?(Hash) && entry.last[:decay] == :fast })
  end

  # Each step of loudness is written on the wake of the tick it is due on, to the value the
  # interpreter's count gives. A step of 1 is a little over one a tick, so now and then a tick
  # drops two.
  def test_the_voice_steps_its_loudness_on_the_wake_of_each_tick_the_count_says
    score = fading_and_ruler
    writes = loudness_writes(score, Chip::NOISE_VOICE)
    ruler = loudness_writes(score, 0)
    strike, *steps = writes
    expected = expected_steps(15, 1)

    assert_equal 0, strike.value
    assert_equal ruler.fetch(1).wake, strike.wake
    steps = steps.first(expected.size)
    assert_equal expected.map(&:last), steps.map(&:value)
    assert_equal expected.map { |n, _| ruler.fetch(1 + n).wake }, steps.map(&:wake)
  end

  def test_a_slower_fade_steps_less_often
    score = fading_and_ruler(decay: :slow)
    writes = loudness_writes(score, Chip::NOISE_VOICE)
    expected = expected_steps(15, 5, 19).map(&:last) # the hit lasts 20 ticks

    assert_equal [0, *expected], writes.first(expected.size + 1).map(&:value)
  end

  def test_a_fading_hit_goes_silent_and_stays_there
    score = fading_and_ruler(decay: :fast, volume: 3, hits: [note(1, :A5, 20, volume: 3)])
    writes = loudness_writes(score, Chip::NOISE_VOICE)
    ruler = loudness_writes(score, 0)

    assert_equal [Chip::ATTENUATION.fetch(3), Chip::ATTENUATION.fetch(2), Chip::ATTENUATION.fetch(1), 15], writes.first(4).map(&:value)
    assert_operator writes.fetch(4).wake, :>=, ruler.fetch(20).wake, "nothing but the note's end writes after silence"
  end

  # A rest stops the fade: the voice is silenced and no later step writes over it.
  def test_a_rest_ends_the_fade
    hits = [note(1, :A5, 3, volume: 15), note(8, :A5, 2, volume: 15)]
    values = loudness_writes(fading_and_ruler(decay: :slow, hits: hits), Chip::NOISE_VOICE, frames: 90).map(&:value)

    assert_equal 0, values.first
    assert_equal [0, 15, 0], values.first(3) # silence at the rest, then the next hit: no step of the first slips in between
  end

  def test_each_step_is_written_no_later_than_the_retail_driver_writes_its_steady_ones
    steps = loudness_writes(fading_and_ruler, Chip::NOISE_VOICE)[1, 12]

    assert_equal 12, steps.size
    assert_operator steps.map(&:late_by).max, :<=, RETAIL_STEADY_NOISE_STEP_P95_CYCLES
  end

  # The longest tick of a song with a fading hit and a ruler part, held to what the retail driver's
  # tick costs (ClockDriver::COMPILE_TICK_P95_TSTATES).
  def test_every_tick_of_a_fading_song_costs_no_more_than_the_retail_drivers_95th_percentile
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(fading_and_ruler), frames: 80) }
    arrivals = run.z80_log.arrivals
    ticks = arrivals.each_index.filter_map do |at|
      next unless arrivals[at].kind == :wake

      ended = arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns } or next
      (ended.cycle - arrivals[at].cycle) / Driver::CYCLES_A_TSTATE
    end

    assert_operator ticks.size, :>=, 60
    assert_operator ticks.max, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end

  # The checked run played over the fading song, with the chips' registers it reads at the games'
  # waits changed by +change+ (given each read's [entries, [psg registers, fm registers]]).
  private def checked_run_with_chip_reads_changed(&change)
    run = Class.new(Genesis::CheckedRun) { define_method(:chip_reads) { super().map(&change) } }
    Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(fading_and_ruler), frames: 90) }
  end

  def test_the_checked_run_passes_a_fading_song_and_compares_its_fading_voice
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(fading_and_ruler), frames: 90) }
    midway = Chip::ATTENUATION.fetch(14)..Chip::ATTENUATION.fetch(1)

    assert(run.chip_reads.any? { |_, (psg, _)| midway.cover?(psg[Chip.psg_volume_register(Chip::NOISE_VOICE)]) }, "a read found the voice mid-fade")
  end

  # A step the chip holds one off the count's is named.
  def test_a_step_one_wrong_is_named_by_the_checked_run
    changed = false
    register = Chip.psg_volume_register(Chip::NOISE_VOICE)
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      checked_run_with_chip_reads_changed do |logged, (psg, fm)|
        next [logged, [psg, fm]] if changed || !psg[register].between?(1, 14)

        changed = true
        [logged, [psg.dup.tap { |registers| registers[register] += 1 }, fm]]
      end
    end

    assert changed, "a read found the voice mid-fade"
    assert_match(/fading voice 3 .*holds attenuation/, failure.message)
  end

  # A step a tick late: the chip is read a tick before the count says, so the voice holds the level
  # before it.
  def test_a_step_a_tick_late_is_named_by_the_checked_run
    run = Class.new(Genesis::CheckedRun) { define_method(:song_ticks_at_chip_reads) { super().map { |ticks| ticks && ticks + 1 } } }
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(fading_and_ruler), frames: 90) }
    end

    assert_match(/fading voice 3 .*holds attenuation/, failure.message)
  end

  # A hit that swells in on the noise voice is still the next slice's, refused in plain words.
  def test_a_noise_hit_that_swells_is_still_refused
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 8, plays_once: true,
                      parts: [Score::Part.new(plays: :noise, swell: :fast, notes: [note(0, :C4, 4, volume: 5)])])
    error = assert_raises(VBlank::IR::Backends::Genesis::Lowering::NotMadeYet) do
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(score), frames: 10) }
    end

    assert_match(/fade/, error.message)
  end
end
