# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "stringio"

# `draw_in_order` of Arrays of Structs whose block reads a field that holds a whole number in one
# thing and a fraction in another. Reading such a field keeps the thing's place in a variable of
# the build's own for the line, which is no change to the game.
class TestDrawInOrderReadingAMixedField < Minitest::Test
  include RubyAnswers

  Red = Struct.new(:x, :y, :deep) do
    drawn_as :red
  end

  Blue = Struct.new(:x, :y, :deep) do
    drawn_as :blue
  end

  SPOT = [106, 68].freeze
  PASSES = 12

  # The red one stands at a whole number, the blue one at a fraction that goes past it and back.
  private def ordered_game = proc do
    screen :tiled
    image(:red, "#" => :red) { "################\n" * 16 }
    image(:blue, "#" => :blue) { "################\n" * 16 }
    reds = Array.new(capacity: 2)
    blues = Array.new(capacity: 2)
    reds << Red.new(100, 60, 4)
    reds << Red.new(20, 20, 0.5)
    blues << Blue.new(104, 64, 0.5)
    draw_in_order(reds, blues) { |thing| thing.deep.to_i }
    t = 0
    game_loop do
      t += 1
      blues.each { |thing| thing.deep = (t % 9) + 0.5 }
      blues << Blue.new(60, 100, 2) if blues.size < 2
    end
  end

  private def pixels_seen(&game)
    seen = []
    player = game_player
    player.each_vblank { seen << player.screen.pixel(*SPOT) }
    program = VBlank.game("ORDERED", consoles: [game_console], &game).program(console: game_console)
    player.run(program, frames: PASSES)
    seen
  end

  def test_the_order_follows_the_field
    seen = pixels_seen(&ordered_game)

    assert_equal 2, seen.drop(2).uniq.size, "each of the two is in front on some pass"
  end

  # The field holds no true or false anywhere, so no pass can stop at that side of the read.
  def test_the_block_warns_of_no_stop_for_true_or_false
    warnings = StringIO.new

    VBlank.build("ORDERED", console: game_console, out: nil, err: warnings, &ordered_game)

    refute_match(/true or false/, warnings.string)
  end

  def test_a_block_that_writes_the_field_is_refused
    refused("a block that writes the field", /A `draw_in_order` block that changes the game cannot run/) do
      screen :tiled
      image(:red, "#" => :red) { "################\n" * 16 }
      reds = Array.new(capacity: 2)
      reds << Red.new(100, 60, 4)
      reds << Red.new(20, 20, 0.5)
      draw_in_order(reds) do |thing|
        thing.deep += 1
        thing.deep.to_i
      end
      game_loop { reds.each { |thing| thing.x += 1 } }
    end
  end
end
