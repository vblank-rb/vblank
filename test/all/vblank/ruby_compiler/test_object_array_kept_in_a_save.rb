# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct a game keeps in an Array it saves.
SavedBug = Struct.new(:x, :y)

# The same, drawn as a sprite.
SavedDrawnBug = Struct.new(:x, :y) { drawn_as :bug }

# An Array of a game's objects kept in a save record is saved with the objects' fields and how many
# it holds, and a load puts back what the save held. The answers are worked out by hand, since the
# Ruby run has no save memory.
class TestObjectArrayKeptInASave < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "SavedBug", "SavedDrawnBug"]

  def test_a_load_puts_back_the_objects_the_save_held
    player = played_game(10, :compiled) do
      bugs = Array.new(capacity: 4)
      files = save_data(:game) { keep bugs }
      m = count = first = last = 0
      game_loop do
        m += 1
        bugs << SavedBug.new(m * 10, m) if m < 3
        files[0].save if m == 3
        if m == 5
          bugs.shift
          bugs << SavedBug.new(99, 9)
          bugs[0].x = 77
        end
        files[0].load if m == 7
        count = bugs.size
        first = bugs[0].x
        last = bugs[bugs.size - 1].x
      end
    end
    # [10, 20] saved on pass 3; pass 5 makes it [77, 99]; the load on pass 7 puts [10, 20] back.
    assert_equal [2, 10, 20], [player[:count], player[:first], player[:last]]
  end

  # Things drawn as sprites are saved with their Array too: how many there are, their fields and
  # their order, and the next one added is a new one. A new game (`reset`) empties the Array, as it
  # does one of a plain Struct.
  def test_a_load_puts_back_the_things_drawn_as_sprites
    counts = []
    places = []
    program = built_program(:compiled) do
      screen :tiled
      image(:bug, "#" => :yellow) { Minitest::Test::SOLID_TILE }
      bugs = Array.new(capacity: 4)
      files = save_data(:game) { keep bugs }
      m = count = place = 0
      game_loop do
        m += 1
        bugs << SavedDrawnBug.new(m * 10, m) if m < 3
        files[0].save if m == 3
        if m == 5
          bugs.shift
          bugs << SavedDrawnBug.new(99, 9)
        end
        files[0].load if m == 7
        files.reset if m == 9
        bugs << SavedDrawnBug.new(7, 7) if m == 8 || m == 10
        count = bugs.size
        place = 0
        bugs.each { |bug| place = (place * 100) + bug.x }
      end
    end
    player = game_player
    player.each_vblank do
      counts << player[:count]
      places << player[:place]
    end
    player.run(program, frames: 13)

    assert_equal [0, 1, 2, 3, 0, 1], counts.chunk_while { |one, two| one == two }.map(&:first)
    assert_equal [0, 10, 1020, 2099, 1020, 102_007, 0, 7], places.chunk_while { |one, two| one == two }.map(&:first)
  end

  # An error names the Array as the game wrote it.
  def test_a_drawn_array_kept_in_two_records_is_named_as_written
    error = assert_raises(ArgumentError) do
      built_program(:compiled) do
        screen :tiled
        image(:bug, "#" => :yellow) { Minitest::Test::SOLID_TILE }
        bugs = Array.new(capacity: 4)
        files = save_data(:game) { keep bugs }
        others = save_data(:other) { keep bugs }
        game_loop do
          bugs << SavedDrawnBug.new(1, 1) if bugs.empty?
          files[0].save
          others[0].save
        end
      end
    end

    assert_match(/:other keeps the Array `bugs`.*keep it in one of them/, error.message)
  end
end
