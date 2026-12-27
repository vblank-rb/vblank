# frozen_string_literal: true

require "test_helper"

# What a moved camera adds to placing a sprite on the Super Nintendo, measured in the emulator. It
# is two subtractions, one across and one down, each a load, a subtract and a store for each half of
# the number, made where the placing routine reads it. Worked out first and pushed and pulled back,
# they cost several times the bound. A console's own games keep the camera in the direct page and
# subtract it as they write each sprite.
class TestSNESCameraSpriteCost < Minitest::Test
  SPRITES = 64
  LINES = 262
  CLOCKS_A_LINE = 1364
  CLOCKS_A_SPRITE = 200

  Dot = Struct.new(:x, :y) { drawn_as :block }
  BLOCK = VBlank::Testing::InRactors.shareable(Array.new(8) { "#" * 8 }.join("\n"))

  def test_a_camera_adds_little_to_each_plain_sprite
    assert_camera_adds_little(plain: true)
  end

  def test_a_camera_adds_little_to_each_sprite_of_an_array
    assert_camera_adds_little(plain: false)
  end

  private def assert_camera_adds_little(plain:)
    clocks = (lines_busy(plain: plain, camera: true) - lines_busy(plain: plain, camera: false)) * CLOCKS_A_LINE / SPRITES

    assert_operator clocks, :<, CLOCKS_A_SPRITE, "the camera added #{clocks.round} master clocks a sprite"
  end

  private def lines_busy(plain:, camera:)
    rom = game(plain: plain, camera: camera).build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    (1 - rom.profile(out: StringIO.new, frames: 40).idle_share) * LINES
  end

  private def game(plain:, camera:)
    block = BLOCK
    count = SPRITES
    VBlank.game("CAM COST", consoles: %i[snes]) do
      screen :tiled
      image(:block, "#" => :red) { block }
      at = ->(i) { [24 + ((i * 29) % 180), 24 + ((i * 17) % 64)] }
      things = if plain
                 Array.new(count) { |i| sprite :"thing_#{i}", at: at.call(i), facing: { down: :block } }
               else
                 Array.new(count) { |i| Dot.new(*at.call(i)) }
               end
      across = 0
      game_loop do
        across = (across + 1) & 7
        things.each { |thing| thing.y = 24 + ((thing.y + 1) & 63) }
        camera across, 3 if camera
      end
    end
  end
end
