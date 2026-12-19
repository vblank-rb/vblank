# frozen_string_literal: true

require "test_helper"

# A key of a PC keyboard held in a Color game is refused in plain words, naming the key and the
# buttons the Color has. Its number would be wider than the emulator takes, so without the refusal
# the run stops with a bare RangeError.
class TestGBCKeyboardKeys < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  private def program
    VBlank.game("KEYS", consoles: %i[gbc]) do
      screen :tiled
      presses = var :presses, 0
      game_loop { presses += 1 if pressed(:any) }
    end.program(console: :gbc)
  end

  def test_a_key_held_for_the_run_is_refused_cleanly
    error = assert_raises(ArgumentError) { GBC::HeadlessRun.new.hold(:key_space).run(program, frames: 3) }

    assert_match(/key_space/, error.message)
    assert_match(/start/, error.message)
  end

  def test_a_key_in_a_script_is_refused_cleanly
    run = GBC::HeadlessRun.new.input_each_frame { |frame| frame > 1 ? [:key_f5] : [] }

    assert_raises(ArgumentError) { run.run(program, frames: 4) }
  end

  def test_the_color_still_plays_its_own_buttons
    played = GBC::HeadlessRun.new.hold(:start).run(program, frames: 4)

    assert_operator played[:presses], :>=, 1
  end
end
