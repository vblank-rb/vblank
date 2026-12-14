# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A part that paints a row of keys and lights the ones the game carries, as the last line of a
# block over a Hash: the line's answer is the painting, which nobody uses.
class KeyRow
  METALS = { gold: 3, silver: 4 }.freeze

  def initialize(builder) = @b = builder

  def draw(keys)
    METALS.each_with_index do |(name, metal), n|
      @b.fill_rect 10 + (n * 20), 10, 8, 8, :gray
      @b.fill_rect 10 + (n * 20), 10, 8, 8, :yellow if carrying(keys, name)
    end
  end

  def draw_list(keys)
    [3, 4].each_with_index do |metal, n|
      @b.fill_rect 10 + (n * 20), 30, 8, 8, :gray
      @b.fill_rect 10 + (n * 20), 30, 8, 8, :yellow if carrying(keys, n.zero? ? :gold : :silver)
    end
  end

  def carrying(keys, name) = ((keys / (name == :gold ? 1 : 2)) % 2) == 1
end

# The answer of a block's last line that nobody uses is never kept as a place, so it does not
# matter that it is the painting.
class TestOneLineIfEndingABlockOverFillRect < Minitest::Test
  include CompiledProgram

  def color(name) = VBlank::Graphics::Color.resolve(name)

  def test_the_lit_key_is_painted_and_the_dark_one_is_not
    program = compiled_program do
      screen :bitmap
      row = KeyRow.new(self)
      keys = 1
      game_loop do
        row.draw(keys)
        keys = (keys * 5) % 4 # stays 1, but the game works it out
      end
    end
    played = game_player.run(program, frames: 3)
    screen = played.screen

    assert_equal color(:yellow), screen.pixel(12, 12)
    assert_equal color(:gray), screen.pixel(32, 12)
  end

  def test_the_same_over_a_list
    program = compiled_program do
      screen :bitmap
      row = KeyRow.new(self)
      keys = 1
      game_loop do
        row.draw_list(keys)
        keys = (keys * 5) % 4 # stays 1, but the game works it out
      end
    end
    screen = game_player.run(program, frames: 3).screen

    assert_equal color(:yellow), screen.pixel(12, 32)
    assert_equal color(:gray), screen.pixel(32, 32)
  end
end
