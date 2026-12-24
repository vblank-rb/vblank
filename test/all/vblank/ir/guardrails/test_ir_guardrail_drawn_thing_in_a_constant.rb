# frozen_string_literal: true

require "test_helper"
require "stringio"

ConstantFish = Struct.new(:x, :y) { drawn_as :fish }

# A thing setup puts in a constant above the game, which the game loop never reads, is in an Array
# and still not drawn: the warning is true of it too.
class TestIRGuardrailDrawnThingInAConstant < Minitest::Test
  # Makes a constant and adds to it, as the game it tests does, which only the main Ractor may.
  runs_on_the_main_ractor!

  def test_a_thing_added_to_a_constant_the_loop_never_reads_is_said
    # Made from a line named outside test/, so the helper that freezes test constants leaves it.
    TOPLEVEL_BINDING.eval("UNREAD_STARTS = []", "unread_starts.rb")
    err = StringIO.new
    VBlank.build("LONE", console: :gba, out: StringIO.new, err: err) do
      screen :tiled
      image(:fish, "#" => :red) { "########\n" * 8 }
      sprite :fish, at: [200, 140]
      UNREAD_STARTS << ConstantFish.new(8, 8)
      game_loop {}
    end

    assert_match(/nothing of ConstantFish is drawn.*while an Array that the game loop uses holds it/, err.string)
  ensure
    TOPLEVEL_BINDING.eval("Object.class_eval { remove_const(:UNREAD_STARTS) if const_defined?(:UNREAD_STARTS) }")
  end
end
