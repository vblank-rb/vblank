# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "heavy_copies_game"
require "ractor_workers"

# A game that moves its sound driver's clock between the frame's pace and a timer
# (`sound_driver_clock`) while it tints a color every pass, on one map. The tint makes the blank's
# copies long, so a pass can end a blank later than the one its requests were first given, after the
# timer's interrupt is due to hear them. The checked run holds every wake and note to the
# interpreter's.
class TestGBCSoundDriverClockBesideATint < Minitest::Test
  include RactorWorkers

  GBC = VBlank::IR::Backends::GBC
  DriverTimer = GBC::Runtime::DriverTimer

  runs_on_the_main_ractor! # the nearest-wrong cartridges are built with the runtime changed for the build

  # The passes, of every PASSES_A_ROUND, on which the game changes its clock.
  PASSES_A_ROUND = 50

  def test_the_wakes_keep_the_interpreters_time_at_60_wakes_a_second
    assert_plays_as_interpreted 60, to_timer: 6, to_frames: 17, frames: 160
  end

  def test_the_wakes_keep_the_interpreters_time_at_83_wakes_a_second
    assert_plays_as_interpreted 83, to_timer: 3, to_frames: 28, frames: 120
  end

  def test_the_wakes_keep_the_interpreters_time_at_150_wakes_a_second
    assert_plays_as_interpreted 150, to_timer: 3, to_frames: 28, frames: 120
  end

  def test_the_wakes_keep_the_interpreters_time_at_240_wakes_a_second
    assert_plays_as_interpreted 240, to_timer: 3, to_frames: 28, frames: 120
  end

  # A pass's end is named with the next blank, and the publish renames it where that blank has
  # begun already. A wake of the alarm waiting on it is then finished there.
  def test_a_wake_waiting_as_the_pass_is_renamed_is_finished_there
    run = assert_plays_as_interpreted_run(renamed_pass_game, frames: 160)

    assert_includes run.sound_arrivals.map(&:kind), :wake_finished_renamed,
                    "no wake waited as a pass was renamed, so this game does not reach the path"
  end

  # Finished before the pass's requests are taken back, the wake hears the change at the blank
  # the pass no longer ends on.
  def test_a_wake_finished_before_the_pass_is_taken_back_is_refused
    hearing_at_the_old_blank do
      assert_refused(renamed_pass_game, frames: 160)
    end
  end

  def test_a_wake_finished_a_blank_late_is_refused_at_60_wakes_a_second
    finishing_a_blank_late do
      error = assert_refused(program(60, 6, 17), frames: 160)

      assert_match(/after a blank that began after its raise/, error.message)
    end
  end

  # At this pace several wakes come due in the time, and the notes show it as well.
  def test_a_wake_finished_a_blank_late_is_refused_at_150_wakes_a_second
    finishing_a_blank_late { assert_refused(program(150, 3, 28), frames: 120) }
  end

  private def assert_plays_as_interpreted(rate, to_timer:, to_frames:, frames:)
    assert_plays_as_interpreted_run(program(rate, to_timer, to_frames), frames: frames)
  end

  private def assert_plays_as_interpreted_run(game, frames:)
    run = GBC::CheckedRun.new.run(game, frames: frames)

    assert_operator run.sound_entries_made.size, :>, frames
    run
  end

  private def assert_refused(game, frames:)
    assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      GBC::CheckedRun.new.run(game, frames: frames)
    end
  end

  # A game whose copies are long (28 cells, 40 sprites and a tint every pass), so some pass runs
  # past the blank it named while a wake of the alarm waits on it.
  private def renamed_pass_game
    tune = HeavyCopiesGame.tune
    VBlank.game("HEAVY CLOCK", consoles: %i[gbc]) do
      screen :tiled
      image(:dark, "#" => :blue, "." => :black) { (["##..##.."] * 8).join("\n") }
      image(:light, "#" => :yellow, "." => :red) { (["#..##..#"] * 8).join("\n") }
      image(:ball, "#" => :white) { Minitest::Test::SOLID_TILE }
      tiles :set, "a" => :dark, "b" => :light
      world = background :world, tiles: :set, map: Array.new(32) { "a" * 32 }
      balls = Array.new(40) { |n| sprite :ball, at: [(n % 20) * 8, (n / 20) * 8] }
      sound_driver interrupts_per_second: 300
      music = songs :music, [tune]
      music.play 0
      phase = 0
      count = 0
      game_loop do
        sound_driver_clock :timer if count % 11 == 2
        sound_driver_clock :frames if count % 11 == 7
        28.times { |n| world.set_tile n % 20, n / 20, phase }
        balls.each { |ball| ball.x = (count + ball.x) & 127 }
        tint :blue, (count & 7) * 10
        phase = 1 - phase
        count = count + 1
      end
    end.program(console: :gbc)
  end

  # The nearest wrong to finishing a waiting wake as the publish takes the pass back: one heard
  # first, with the change still listed for the blank it named.
  private def hearing_at_the_old_blank(&block)
    timer = DriverTimer
    while_swapped(timer, :emit_publish_again, lambda do |asm, memory|
      asm.define_singleton_method(:label) do |name|
        super(name)
        next unless name == "rt_timer_publish_again"

        load(:a, [memory[timer::CLOCK_PENDING]])
        and_a(:a)
        call(:nz, "rt_timer_finish_wake_renamed")
      end
      begin
        __real_emit_publish_again(asm, memory)
      ensure
        asm.singleton_class.remove_method(:label)
      end
    end, &block)
  end

  # The nearest wrong to playing a finished wake before the next blank: a cartridge that lets a
  # whole blank begin between finishing it and playing it.
  private def finishing_a_blank_late(&block)
    hardware = VBlank::Console::GBCHardware
    while_swapped(DriverTimer, :emit_finish_wake, lambda do |asm, memory, plan|
      asm.define_singleton_method(:label) do |name|
        super(name)
        next unless name == "rt_timer_finished_counted"

        ei # the wakes go on coming due meanwhile, and wait behind it
        label("rt_test_late_drawing") # into the drawn lines
        load_high(:a, hardware::LY)
        cp_a(hardware::SCREEN_HEIGHT)
        jump_relative(:nc, "rt_test_late_drawing")
        label("rt_test_late_blank") # and on into the blank after them
        load_high(:a, hardware::LY)
        cp_a(hardware::SCREEN_HEIGHT)
        jump_relative(:c, "rt_test_late_blank")
        di
      end
      begin
        __real_emit_finish_wake(asm, memory, plan)
      ensure
        asm.singleton_class.remove_method(:label)
      end
    end, &block)
  end

  private def program(rate, to_timer, to_frames)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    tune = SoundMomentsGame.tune
    round = PASSES_A_ROUND
    builder.instance_eval do
      screen :tiled
      image(:block, "#" => :green) { (["########"] * 8).join("\n") }
      tiles :blocks, "x" => :block
      background :ground, tiles: :blocks, map: ["xx"]
      sound_driver interrupts_per_second: rate
      music = songs :music, [tune]
      count = 0
      amount = 0
      game_loop do
        music.play 0 if count == 0
        sound_driver_clock :timer if count % round == to_timer
        sound_driver_clock :frames if count % round == to_frames
        amount = count % 8
        tint :red, amount * 5
        count = count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end
end
