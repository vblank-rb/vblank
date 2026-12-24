# frozen_string_literal: true

require "test_helper"
require "compiled_program"
require "fade_by_steps_rule"

# What only the Game Boy Color has of a fade by steps: a list of sprite colours numbered past a
# byte, and pictures that show their first colour.
class TestFadeByStepsOnTheColor < Minitest::Test
  include CompiledProgram
  include FadeByStepsRule

  private def console = :gbc

  # More lists of sprite colours than the console numbers in a byte, in one scene, so it keeps them
  # in pages: each sprite changes its list under a screen that is all white, and the last ones are
  # shown whole when the fade goes.
  def test_more_than_254_sprite_lists_change_under_a_white_screen
    sprites = 8
    each = 33
    program = compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image :ship, width: 8, height: 8, data: Array.new(64, :red), colors: %i[transparent red]
      scene :field do
        ships = Array.new(sprites) do |i|
          lists = Array.new(each) do |step|
            colors :"list#{i}_#{step}", [:transparent, rgb(step % 32, i * 3, 7)]
            :"list#{i}_#{step}"
          end
          ship = sprite :"ship#{i}", at: [8 + (i * 16), 40], facing: { ship: :ship }
          [ship, lists]
        end
        # `var`: declared inside a scene's body, and set once at power-on.
        tick = var :tick, 0
        ships.each { |ship, lists| ship.draw_with lists, showing: tick.clamp(0, each - 1) }
        fade :white, by: 31 if tick < each
        fade :white, by: 0 if tick >= each
        tick += 1
      end
      mode = 0
      game_loop do
        mode += 1 if pressed(:a) # a write, so that mode is a number the game keeps
        call({ 0 => :field }, number: mode)
      end
    end
    player = game_player
    seen = []
    player.each_vblank { |_frame| seen << player.screen.pixel(12, 44) }
    player.run(program, frames: each + 8)

    assert_equal [0x7FFF], seen[3...each].uniq, "white while the lists change"
    last = (each - 1) % 32
    assert_equal last | (7 << 10), seen.last
    assert_equal last | (21 << 5) | (7 << 10), player.screen.pixel(124, 44)
  end

  # Pictures that show their list's first colour, on a field and on a bar that shares its colours.
  def test_a_bar_sharing_the_colors_of_pictures_that_show_place_0_fades_with_its_field
    lists = { c0: [[3, 17, 29], [31, 0, 9]], c1: [[28, 5, 14], [2, 30, 22]] }
    program = compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      lists.each { |name, list| colors name, list.map { |c| rgb(*c) } }
      image :split, width: 8, height: 8, colors: :c0, places: Array.new(64) { |i| (i % 8) / 4 },
                    first_color_solid: true
      tiles :ground, "#" => :split
      field = background :field, tiles: :ground, map: ["#" * 32] * 32
      status_bar :score, tiles: :ground, map: ["#" * 32], top: 136, shares_colors_with: field
      pass = 0
      game_loop do
        field.draw_with %i[c0 c1], showing: pass.clamp(0, 9) / 4
        fade :white, by: 10 if pass < 4
        fade :white, back_by: 12 if pass >= 4 && pass < 8
        fade :black, by: 7 if pass >= 8
        pass += 1
      end
    end
    seen = { 2 => [:c0, :white_by, 10], 6 => [:c1, :white_back, 12], 12 => [:c2, :black_by, 7] }
    seen.each do |frames, (name, kind, n)|
      screen = game_player.run(program, frames: frames).screen
      # Past the second list the pictures are in their own colours.
      list = lists.fetch(name, lists[:c0])
      [1, 137].each do |y|
        at = "row #{y}, frame #{frames}"
        assert_equal color_of(list[0], kind, n), screen.pixel(1, y), "place 0, #{at}"
        assert_equal color_of(list[1], kind, n), screen.pixel(5, y), "place 1, #{at}"
      end
    end
  end
end
