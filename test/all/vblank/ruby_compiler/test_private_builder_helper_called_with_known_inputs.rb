# frozen_string_literal: true

require "test_helper"
# A private helper of the builder, written with no receiver and given what is known while
# building, runs as Ruby does: its own friendly error is the game's.
# as Ruby does: its own friendly error is the game's.
class TestPrivateBuilderHelperCalledWithKnownInputs < Minitest::Test
  private def build(&block)
    game = VBlank.game("HELPERS", consoles: %i[gba], plain_ruby: :compiled, &block)
    game.checked_program(err: nil, console: :gba)
  end

  def test_a_helper_that_refuses_its_input_gives_its_own_error
    error = assert_raises(ArgumentError) do
      build do
        screen :bitmap
        game_loop { check_button!(:bogus) }
      end
    end

    assert_match(/not a known button/, error.message)
  end

  def test_a_helper_that_accepts_its_input_builds
    program = build do
      screen :bitmap
      game_loop { check_button!(:a) }
    end

    refute_nil program
  end
end
