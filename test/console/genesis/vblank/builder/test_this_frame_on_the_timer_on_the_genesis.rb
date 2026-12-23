# frozen_string_literal: true

require "test_helper"
require "this_frame_on_the_timer_game"

# `this_frame: true` on the Genesis with a sound driver on its timer: the sound starts at the call,
# frames into a long pass too, with what the pass asked before it. The cartridge's moments are
# checked beside the old sound's in test/lowering/genesis.
class TestThisFrameOnTheTimerOnTheGenesis < Minitest::Test
  include ThisFrameOnTheTimerGame

  # A wake a frame, the driver's own two, and more than four.
  WAKES = [1, 2, FASTER].freeze

  private def timer_console = :genesis

  private def long_turns = 20_000

  def test_calls_are_heard_as_the_interpreter_hears_them
    WAKES.each do |wakes|
      [0, long_turns].each { |turns| assert game_player.run(this_frame_game(wakes: wakes, turns: turns), frames: 30), "#{wakes} #{turns}" }
    end
  end

  def test_requests_around_a_call_are_heard_as_the_interpreter_hears_them
    [%i[stop now_song], %i[plain_song stop now], %i[now_song stop], %i[bell now], %i[now bell],
     %i[quieter now_song]].each do |asks|
      [1, 2].each do |wakes|
        [0, long_turns].each { |turns| assert game_player.run(mixed_game(asks, wakes: wakes, turns: turns), frames: 30), "#{asks} #{wakes}" }
      end
    end
  end

  # The pass goes on for frames after the call, and its wakes play at the volume the call was
  # made with.
  def test_a_call_takes_the_volume_set_by_then
    [%i[mute now_song], %i[now_song mute], %i[mute now], %i[quieter now_song]].each do |asks|
      [1, 2].each do |wakes|
        assert game_player.run(mixed_game(asks, wakes: wakes, after: long_turns), frames: 30), "#{asks} #{wakes}"
      end
    end
  end

  def test_calls_before_the_game_loop_are_heard_as_the_interpreter_hears_them
    [%i[now_song], %i[now], %i[quieter now_song]].each do |setup|
      WAKES.each { |wakes| assert game_player.run(mixed_game([], wakes: wakes, setup: setup), frames: 20), "#{setup} #{wakes}" }
    end
  end

  # A row block is game code too, run for each row on every pass, so a call in it starts its sound.
  def test_a_call_from_a_row_block_is_heard_as_the_interpreter_hears_it
    chime = chime_score
    program = VBlank.game("ROW CALL", consoles: %i[genesis]) do
      screen :tiled
      enable_sound
      sound_driver interrupts_per_second: 120
      sfx = sound_effects :sfx, { chime: chime }
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      logo.scroll_each_row do |row|
        sfx.play :chime, this_frame: true if row == 10
        0
      end
      game_loop { wait_vblank }
    end.program(console: :genesis)

    assert game_player.run(program, frames: 20)
  end

  # A call made on a button's press, a pass after the blank's interrupt read the pad, with the pad
  # read again while the pass goes on.
  def test_a_call_on_a_buttons_press_is_heard_as_the_interpreter_hears_it
    chime = chime_score
    program = VBlank.game("PAD CALL", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 120
      sfx = sound_effects :sfx, { chime: chime }
      presses = var(:presses, 0)
      busy = var(:busy, 0)
      game_loop do
        if pressed(:a)
          sfx.play :chime, this_frame: true
          repeat(20_000) { busy += 1 }
          presses += 1 if held(:a)
        end
        wait_vblank
      end
    end.program(console: :genesis)

    run = game_player.input_each_frame { |frame| frame % 12 < 6 ? [:a] : [] }.run(program, frames: 40)

    assert_operator run[:presses], :>=, 2
  end

  private def chime_score
    Score.new(tempo: 125, ticks_per_beat: 24, length: 2, plays_once: true,
              parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :A5, length: 1)])])
  end

  def test_the_build_takes_it
    report = VBlank::IR::ProgramChecks.findings_for!(
      this_frame_game(wakes: 2), checks: VBlank::IR::Guardrails.program_checks_for_build(cartridge: true)
    )

    assert report.raise_on_error!
  end
end
