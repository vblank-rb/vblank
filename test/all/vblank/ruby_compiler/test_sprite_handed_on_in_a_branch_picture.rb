# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A sprite made in setup and only handed to a name by a branch is on the screen from the start,
# as in Ruby, and one the game hid stays hidden when that line runs.
class TestSpriteHandedOnInABranchPicture < Minitest::Test
  include CompiledProgram

  RED = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:red))

  def test_a_sprite_made_in_setup_is_shown_before_a_branch_hands_it_on
    %i[bitmap tiled].each do |kind|
      assert_equal [true] * 8, reds(kind, hidden: false), kind.to_s
    end
  end

  def test_a_sprite_the_game_hid_stays_hidden_when_a_branch_hands_it_on
    %i[bitmap tiled].each do |kind|
      assert_equal [false] * 8, reds(kind, hidden: true), kind.to_s
    end
  end

  # Whether pixel (19, 19), inside the sprite, is red after each of the first eight passes.
  private def reds(kind, hidden:)
    (1..8).map do |frames|
      program = compiled_program do
        screen kind
        image(:hero, "#" => :red) { (["#" * 8] * 8).join("\n") }
        other = sprite :hero, at: [16, 16]
        other.hide if hidden
        hero = nil
        m = 0
        func :play do
          hero = other if m == 4
        end
        game_loop { m += 1; call :play }
      end
      game_player.run(program, frames: frames).screen.pixel(19, 19) == RED
    end
  end
end
