# frozen_string_literal: true

require "test_helper"

# A drop shown as a sprite that steps right a pixel a pass.
BlockedDrop = Struct.new(:x, :y) do
  drawn_as :drop
end

# An Array of Structs drawn as sprites told `blocked_by` a background in setup: each thing answers
# `can_move?` against the background's solid tiles, as a pool's thing does.
class TestDrawnArrayBlockedBy < Minitest::Test
  private def game_with_a_wall(&)
    VBlank.game("BLOCKED", consoles: [game_console], plain_ruby: :compiled, &)
  end

  def test_things_stop_against_a_wall_of_the_background
    game = game_with_a_wall do
      screen :tiled
      image(:drop, "#" => :green) { "########\n" * 8 }
      image(:wall, "#" => :red) { "########\n" * 8 }
      tiles :walls, "#" => :wall, solid: ["#"]
      room = background :room, tiles: :walls, map: ["  #   ", "      "]
      drops = Array.new(capacity: 2)
      drops.blocked_by(room)
      started = 0
      game_loop do
        if started == 0
          drops << BlockedDrop.new(0, 0)
          started = 1
        end
        drops.each { |d| d.x += 1 if d.can_move?(:right) }
      end
    end
    player = game_player
    player.run(game.program(console: game_console), frames: 20)

    assert_equal [8], player.pool(:drops, :x).compact
  end

  def test_an_array_of_things_that_are_not_drawn_is_refused
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      game_with_a_wall do
        screen :tiled
        image(:wall, "#" => :red) { "########\n" * 8 }
        tiles :walls, "#" => :wall, solid: ["#"]
        room = background :room, tiles: :walls, map: ["  #   "]
        counts = Array.new(capacity: 2)
        counts.blocked_by(room)
        game_loop { counts << 1 }
      end.program(console: game_console)
    end

    assert_match(/`blocked_by` on an Array/, error.message)
  end

  def test_an_array_with_no_capacity_has_no_blocked_by
    assert_raises(NoMethodError) { [].blocked_by(:room) }
  end
end
