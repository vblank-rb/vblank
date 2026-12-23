# frozen_string_literal: true

require "test_helper"
require "published_comments"

# A thing that writes its box down, so a test can read where its edges were.
WordedThing = Struct.new(:x, :y, :box) do
  drawn_as facing: { left: :walker, right: :walker }
end

# The pages ArrayOfThings and Thing tell a game author which words an Array of Structs answers. The
# words' methods are the pool's, so what holds a page to the truth is a game that writes each of
# them and plays.
class TestArrayOfThings < Minitest::Test
  private def worded_game
    VBlank.game("WORDS", consoles: [game_console]) do
      screen :tiled
      layers :floor, :top
      colors :mine, %i[transparent green]
      colors :hurt, %i[transparent red]
      image(:walker, "#" => :green, colors: :mine) { "########\n" * 8 }
      image(:brick, "#" => :blue) { "########\n" * 8 }
      tiles :walls, "#" => :brick, solid: ["#"]
      room = background :room, tiles: :walls, map: ["  #   ", "      "]
      things = Array.new(capacity: 2)
      things << WordedThing.new(0, 0, 0)
      things.blocked_by(room)
      game_loop do
        things.put_in_layer :top
        things.each do |t|
          t.face :right
          t.draw_with :hurt
          t.move(:right) if t.can_move?(:right)
          t.clamp_to_screen
          t.box = t.left + (t.top * 1000) + (t.right * 10_000) + (t.bottom * 1_000_000)
        end
      end
    end
  end

  def test_each_word_does_what_its_page_says
    player = game_player
    player.run(worded_game.program(console: game_console), frames: 20)

    # One pixel a pass, stopped by the wall at x 16 with its right edge against it.
    assert_equal [8], player.pool(:things, :x).compact
    assert_equal [8 + 0 + 160_000 + 8_000_000], player.pool(:things, :box).compact
  end

  def test_the_game_above_writes_every_word_the_pages_list
    written = File.read(__FILE__)
    words = PublishedComments.handles.select { |handle| PublishedComments::WORDS_OF.key?(handle.name) }
                             .flat_map { |handle| PublishedComments.handle_methods(handle) }
                             .map { |label, _, _| label[/#(\S+)/, 1] }

    refute_empty words
    words.each { |word| assert_match(/\.#{Regexp.escape(word)}(?!\w)/, written, "no line writes `#{word}`") }
  end
end
