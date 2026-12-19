# frozen_string_literal: true

require "test_helper"

# A key of a PC keyboard (IR::Buttons::KEYBOARD_NAMES) is held only in a program for a console that
# has a keyboard. Anywhere else the interpreter refuses it in plain words, instead of a hold that
# does nothing.
class TestReferenceKeyboardKeys < Minitest::Test
  private def program_for(console)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    builder.instance_eval do
      presses = var :presses, 0
      game_loop { presses += 1 if pressed(:any) }
    end
    builder.finalize_program
    builder.program
  end

  def test_holding_a_key_in_an_advance_game_is_refused_naming_the_key_and_the_buttons_it_has
    error = assert_raises(ArgumentError) { Reference.new.hold(:key_space).run(program_for(:gba), frames: 2) }

    assert_match(/key_space/, error.message)
    assert_match(/Game Boy Advance/, error.message)
    assert_match(/start/, error.message)
  end

  def test_a_key_in_a_script_is_refused_on_its_frame
    interpreter = Reference.new.input_each_frame { |frame| frame == 2 ? :key_q : [] }

    assert_raises(ArgumentError) { interpreter.run(program_for(:gba), frames: 4) }
  end

  def test_a_dos_program_is_held_a_key_and_reads_no_button_from_it
    played = Reference.new.hold(:key_space).run(program_for(:dos), frames: 3)

    assert_equal 0, played[:presses]
  end

  def test_a_name_that_is_no_button_or_key_is_still_unknown
    assert_raises(VBlank::IR::ProgramError) { Reference.new.hold(:key_nothing).run(program_for(:dos), frames: 2) }
  end
end
