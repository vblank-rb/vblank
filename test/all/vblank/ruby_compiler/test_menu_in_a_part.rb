# frozen_string_literal: true

require "test_helper"

# A part that holds the game's builder, as game code the compiler walks where a game calls it.
class MenuPickPart
  def initialize(build)
    @build = build
  end

  # A row picked with A: 1 on the pass the press picks it, and 0 on the others.
  def picks_by_menu(name)
    picks = 0
    @build.menu(name, at: [40, 40], press: :a) { |rows| rows.item("GO") { picks += 1 } }
    picks
  end
end

# A menu row picked from a part's method counts as the same menu written in the game loop.
class TestMenuInAPart < Minitest::Test
  # The picks each pass of a compiled game reports, with A held from the start.
  private def picks_each_pass(bare:)
    program = VBlank.game("PICKS", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      part = MenuPickPart.new(self)
      last = 0
      game_loop do
        if bare
          picks = 0
          menu(:bare_menu, at: [40, 40], press: :a) { |rows| rows.item("GO") { picks += 1 } }
          last = picks
        else
          last = part.picks_by_menu(:part_menu)
        end
      end
    end.program(console: :gba)
    seen = []
    player = game_player
    player.hold(:a)
    player.each_vblank { seen << player[:last] }
    player.run(program, frames: 4)
    seen
  end

  def test_a_menu_row_picked_in_a_parts_method_counts_as_the_bare_verb_does
    bare = picks_each_pass(bare: true)

    assert_equal [0, 1, 0, 0], bare, "one on the pass the press picks the row, none on the others"
    assert_equal bare, picks_each_pass(bare: false)
  end
end
