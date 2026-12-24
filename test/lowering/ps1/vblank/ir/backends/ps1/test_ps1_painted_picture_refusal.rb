# frozen_string_literal: true

require "test_helper"

# A picture the game paints from a list is not made on the PlayStation's screen of tiles yet, and
# the build says so in the author's words, not by the step of the compiler that would copy it.
class TestPS1PaintedPictureRefusal < Minitest::Test
  def test_the_build_names_what_the_game_does
    error = assert_raises(VBlank::BuildError) do
      VBlank.build("PAINTED", console: :ps1, out: StringIO.new, err: StringIO.new) do
        screen :tiled, backdrop: :blue
        colors :ink, %i[transparent white red]
        pixels = Array.new(32, 0, width: :byte)
        tag = image :tag, from: pixels, width: 8, height: 8, colors: :ink
        sprite :label, image: :tag, at: [40, 40]
        game_loop do
          pixels[0] = 0x21
          tag.changed
        end
      end
    end

    assert_includes error.message, "paints a picture from a list"
    refute_includes error.message, "copy_owed_tiles"
  end
end
