# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The console holds a number for a Symbol, so where a game stops on a Symbol that names nothing,
# the words say which one it was, and the name of the game's own that is near it.
class TestStopsNameTheSymbol < Minitest::Test
  include RubyAnswers

  def test_a_picture_kept_in_a_variable_is_named
    stops("blit of :shp", /`blit` names no picture of the game: :shp\. Did you mean :ship\?/, passes: 5) do
      screen :bitmap
      image(:dot, "#" => :white) { "########\n" * 8 }
      image(:ship, "#" => :white) { "########\n" * 8 }
      n = 0
      name = :dot
      game_loop do
        n += 1
        name = :shp if n > 3
        blit name, 8, 8
      end
    end
  end

  def test_a_picture_picked_from_an_array_is_named
    stops("blit from an Array", /`blit` names no picture of the game: :shp\. Did you mean :ship\?/, passes: 5) do
      screen :bitmap
      image(:dot, "#" => :white) { "########\n" * 8 }
      image(:ship, "#" => :white) { "########\n" * 8 }
      n = 0
      game_loop do
        n += 1
        blit %i[dot shp][n / 4 % 2], 8, 8
      end
    end
  end

  def test_a_line_that_can_draw_no_picture_names_what_it_asks_for
    refused("blit of :dott alone", /`blit` names no picture of the game: :dott\. Did you mean :dot\?/, on: :compiled) do
      screen :bitmap
      image(:dot, "#" => :white) { "########\n" * 8 }
      n = 0
      game_loop do
        n += 1
        name = n > 3 ? :dott : nil
        blit name, 8, 8 if name
      end
    end
    refused("blit of a made name with no picture", /`blit` names no picture of the game: :far\#\{\.\.\.\}\./, on: :compiled) do
      screen :bitmap
      image(:dot, "#" => :white) { "########\n" * 8 }
      n = 0
      game_loop do
        n += 1
        blit :"far#{n}", 8, 8
      end
    end
  end

  def test_a_routine_kept_in_a_variable_is_named
    stops("call of :titel", /`call` names no routine of the game: :titel\. Did you mean :title\?/, passes: 6) do
      screen :bitmap
      scene(:title) { clear_screen :black }
      n = 0
      mode = :title
      game_loop do
        n += 1
        mode = :titel if n > 3
        call mode
      end
    end
  end

  def test_a_routine_of_a_made_name_is_named
    stops("call :\"level\#{n}\"", /`call` names no routine of the game: :level3\./, passes: 6) do
      n = 0
      total = 0
      func(:level1) { total += 1 }
      func(:level2) { total += 10 }
      game_loop do
        n += 1
        call :"level#{n}"
      end
    end
  end

  def test_a_colour_picked_from_an_array_is_named
    stops("a colour of :gren", /`fill_rect` was given :gren, which is no colour\. Did you mean :green\?/, passes: 8) do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        fill_rect 0, 0, 4, 4, %i[red gren][n / 4 % 2]
      end
    end
  end
end
