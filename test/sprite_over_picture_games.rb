# frozen_string_literal: true

# Small bitmap games with a sprite shown over the picture (`sprite ..., over_picture: true`), for
# the verb's tests through `game_player` (test/all/vblank/builder/test_sprite_over_picture.rb) and the
# Advance cartridge's own (test/lowering/gba/vblank/builder/test_sprite_over_picture_cartridge.rb).
# Each game paints its whole picture again on every pass, as a game drawing a 3D view does.
module SpriteOverPictureGames
  # An 8x8 sprite in bands of two rows, three colours and see-through last (what every console's
  # sprite can hold): a wrong copy shows as a wrong band, and the last band shows the picture.
  STRIPES = "RRRRRRRR\nRRRRRRRR\nGGGGGGGG\nGGGGGGGG\nBBBBBBBB\nBBBBBBBB\n........\n........"
  STRIPE_COLORS = { "R" => :red, "G" => :green, "B" => :blue, "." => :transparent }.freeze
  STRIPE_ROWS = %i[red green blue].freeze
  FIELD = :cyan # every channel full or empty, so each console shows it as it is
  START = [100, 60].freeze

  # A 16x16 sprite, red on its top half and blue on its bottom, for a turn or a size: its middle
  # stays where it is and the colours move round it.
  HALVES = Ractor.make_shareable(((["RRRRRRRRRRRRRRRR"] * 8) + (["BBBBBBBBBBBBBBBB"] * 8)).join("\n"))
  HALVES_AT = [100, 60].freeze

  # A field with a yellow bar, painted every pass and shown in blocks of eight, and the striped
  # sprite over it, off the grid of the blocks. +sprites+ is `pixelate`'s own setting.
  private def blocks_under_sprite_program(tear_free: false, sprites: true)
    builder = VBlank::Builder.new
    builder.instance_eval do
      tear_free ? screen(:bitmap, tear_free: true) : screen(:bitmap)
      image(:stripes, STRIPE_COLORS) { STRIPES }
      sprite :stripes, at: START, over_picture: true
      game_loop do
        clear_screen FIELD
        fill_rect 90, 58, 40, 12, :yellow
        pixelate 8, sprites: sprites
      end
    end
    builder.finalize_program
    builder.program
  end

  # The picture of #blocks_under_sprite_program: the picture in blocks, the sprite whole.
  private def assert_sprite_whole_over_blocks(screen)
    STRIPE_ROWS.each_with_index do |color, band|
      8.times do |col|
        assert_equal VBlank::Graphics::Color.resolve(color), screen.pixel(START[0] + col, START[1] + (band * 2) + 1),
                     "sprite pixel (#{col},#{(band * 2) + 1})"
      end
    end
    assert_equal VBlank::Graphics::Color.resolve(:yellow), screen.pixel(103, 71), "a row under the bar, in the block that starts on it"
    assert_equal VBlank::Graphics::Color.resolve(FIELD), screen.pixel(90, 58), "the bar's corner, in the block that starts above it"
  end

  # A field painted every pass, a yellow bar painted under the sprite's place every pass, and the
  # sprite over both, moved +step+ pixels right a pass. +tear_free+ asks for the two-page screen.
  private def over_picture_program(step: 0, tear_free: false)
    builder = VBlank::Builder.new
    builder.instance_eval do
      tear_free ? screen(:bitmap, tear_free: true) : screen(:bitmap)
      image(:stripes, STRIPE_COLORS) { STRIPES }
      gun = sprite :stripes, at: START, over_picture: true
      game_loop do
        clear_screen FIELD
        fill_rect 90, 58, 40, 12, :yellow
        gun.x += step if step.positive?
      end
    end
    builder.finalize_program
    builder.program
  end

  # An 8x8 ship over a painted field, left half the first colour of its list and right half the
  # second, told to draw with another list.
  SHIP = Array.new(64) { |i| (i % 8) < 4 ? :red : :green }.freeze
  SHIP_COLORS = %i[transparent red green].freeze
  HURT_COLORS = %i[transparent yellow white].freeze

  private def recolored_program
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      image :ship, width: 8, height: 8, data: SHIP, colors: SHIP_COLORS
      colors :hurt, HURT_COLORS
      ship = sprite :ship, at: [40, 40], over_picture: true
      game_loop do
        clear_screen FIELD
        ship.draw_with :hurt
      end
    end
    builder.finalize_program
    builder.program
  end

  # The halves sprite over a field painted every pass, told +change+ (a block given the sprite)
  # once, before the loop: a turn or a size.
  private def changed_program(tear_free: false, &change)
    VBlank.game("OVERPIC", consoles: [game_console]) do
      tear_free ? screen(:bitmap, tear_free: true) : screen(:bitmap)
      image(:halves, "R" => :red, "B" => :blue) { HALVES }
      gun = sprite :halves, at: HALVES_AT, over_picture: true
      instance_exec(gun, &change)
      game_loop do
        clear_screen FIELD
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end
end

# `pixelate` puts a painted picture in blocks and leaves a sprite over it whole, as the sprite
# is never part of the picture. For the consoles that show a painted picture in blocks and take
# a `pixelate` that does not name `sprites: false`.
module SpriteOverPictureInBlocksTests
  include SpriteOverPictureGames

  def test_a_sprite_over_the_picture_stays_whole_as_the_picture_goes_in_blocks
    [false, true].each do |tear_free|
      played = game_player.run(blocks_under_sprite_program(tear_free: tear_free), frames: 6)

      assert_sprite_whole_over_blocks(played.screen)
    end
  end
end
