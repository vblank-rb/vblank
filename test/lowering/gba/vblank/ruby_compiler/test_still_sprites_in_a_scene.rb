# frozen_string_literal: true

require "test_helper"
require "differential"

# A sprite a scene shows and never changes is written to the console once, not on every pass. The
# compiler walks a scene's body each pass, so a sprite written there, even inside `once`, must still
# be known as still when no number of it ever changes.
class TestStillSpritesInAScene < Minitest::Test
  include Differential

  TITLE_SPRITES = VBlank::Messages::MadeNames.make(:scene_sprites, scene: :title)
  YELLOW = VBlank::Graphics::Color.rgb(31, 31, 0)

  private def sizes_of(&game)
    program = VBlank.game("STILL", consoles: %i[gba], plain_ruby: :compiled, &game).program(console: :gba)
    assemble_rom(program, name: "STILL").built.placement.sizes
  end

  private def title_with(letters, shown_in_once:)
    proc do
      screen :tiled
      letters.times { |i| image :"letter#{i}", width: 16, height: 16, data: Array.new(256, YELLOW) }
      state = var :state, 0
      scene :title do
        if shown_in_once
          once { letters.times { |i| sprite(:"letter#{i}", at: [(i * 16) + 8, 40]) } }
        else
          letters.times { |i| sprite(:"letter#{i}", at: [(i * 16) + 8, 40]) }
        end
        state = 1 if pressed(:start)
      end
      scene(:playing) { clear_screen :black }
      game_loop { call({ 0 => :title, 1 => :playing }, number: state) }
    end
  end

  def test_sprites_shown_once_in_a_title_cost_no_routine_every_pass
    refute sizes_of(&title_with(4, shown_in_once: true)).key?(TITLE_SPRITES)
  end

  def test_sprites_written_in_a_title_and_never_changed_cost_no_routine_every_pass
    refute sizes_of(&title_with(4, shown_in_once: false)).key?(TITLE_SPRITES)
  end
end
