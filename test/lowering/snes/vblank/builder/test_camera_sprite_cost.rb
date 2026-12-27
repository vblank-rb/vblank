# frozen_string_literal: true

require "test_helper"

# What a moved camera adds to placing a sprite on the Super Nintendo, measured in the emulator. It
# is two subtractions, one across and one down, each a load, a subtract and a store for each half of
# the number, made where the placing routine reads it. Worked out first and pushed and pulled back,
# they cost several times the bound. A console's own games keep the camera in the direct page and
# subtract it as they write each sprite.
class TestSNESCameraSpriteCost < Minitest::Test
  SPRITES = 64
  FEW_SPRITES = 16
  LINES = 262
  CLOCKS_A_LINE = 1364
  CLOCKS_A_SPRITE = 200

  Dot = Struct.new(:x, :y) { drawn_as :block }
  BLOCK = VBlank::Testing::InRactors.shareable(Array.new(8) { "#" * 8 }.join("\n"))

  def test_a_camera_adds_little_to_each_plain_sprite
    assert_camera_adds_little(:plain)
  end

  def test_a_camera_adds_little_to_each_sprite_of_an_array
    assert_camera_adds_little(:array)
  end

  def test_a_camera_above_the_level_adds_little_to_each_sprite
    assert_camera_adds_little(:array, down: -16)
  end

  def test_a_camera_adds_little_to_each_sprite_at_a_place_with_a_fraction
    assert_camera_adds_little(:fractions)
  end

  # A shake costs the game something every pass whatever it draws, so what each sprite adds is told
  # from the difference between many sprites and few.
  def test_a_shaking_screen_adds_little_to_each_sprite
    many = lines_added(:array, sprites: SPRITES, shake: true)
    few = lines_added(:array, sprites: FEW_SPRITES, shake: true)

    assert_adds_little((many - few) / (SPRITES - FEW_SPRITES))
  end

  private def assert_camera_adds_little(kind, down: 3)
    assert_adds_little(lines_added(kind, sprites: SPRITES, down: down) / SPRITES)
  end

  private def assert_adds_little(lines_a_sprite)
    clocks = lines_a_sprite * CLOCKS_A_LINE

    assert_operator clocks, :<, CLOCKS_A_SPRITE, "the camera added #{clocks.round} master clocks a sprite"
  end

  # The lines of each frame that the camera, or the shake, keeps the game busy for.
  private def lines_added(kind, sprites:, down: 3, shake: false)
    lines_busy(kind, sprites: sprites, down: down, camera: true, shake: shake) -
      lines_busy(kind, sprites: sprites, down: down, camera: false, shake: shake)
  end

  private def lines_busy(kind, sprites:, down:, camera:, shake:)
    built = game(kind, sprites: sprites, down: down, camera: camera, shake: shake)
    rom = built.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    (1 - rom.profile(out: StringIO.new, frames: 40).idle_share) * LINES
  end

  private def game(kind, sprites:, down:, camera:, shake:)
    block = BLOCK
    VBlank.game("CAM COST", consoles: %i[snes]) do
      screen :tiled
      image(:block, "#" => :red) { block }
      at = ->(i) { [24 + ((i * 29) % 180), 24 + ((i * 17) % 64)] }
      things = case kind
               when :plain then Array.new(sprites) { |i| sprite :"thing_#{i}", at: at.call(i), facing: { down: :block } }
               when :array then Array.new(sprites) { |i| Dot.new(*at.call(i)) }
               when :fractions then Array.new(sprites) { |i| Dot.new(*at.call(i).map(&:to_f)) }
               end
      across = 0
      passes = 0
      game_loop do
        across = (across + 1) & 7
        passes += 1
        things.each { |thing| thing.y = 24 + ((thing.y.to_i + 1) & 63) } unless kind == :fractions
        things.each { |thing| thing.y += 0.25 } if kind == :fractions
        camera across, down if camera
        shake_screen intensity: 3, frames: 8 if shake && camera && passes & 15 == 0
      end
    end
  end
end
