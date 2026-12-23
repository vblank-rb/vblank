# frozen_string_literal: true

require "test_helper"
require "differential"
require "all/vblank/ruby_compiler/test_drawn_array_put_in_layer"

# The Advance's cartridge puts a drawn Array setup gave a layer where the interpreter puts it.
class TestDrawnArrayPutInLayerOnTheAdvance < Minitest::Test
  include LayeredArch
  include Differential

  def test_both_backends_draw_the_guard_behind_the_arch
    assert_backends_agree(guard_put_behind_the_arch(:gba).program(console: :gba), frames: 3, name: "PUTLAY")
  end
end
