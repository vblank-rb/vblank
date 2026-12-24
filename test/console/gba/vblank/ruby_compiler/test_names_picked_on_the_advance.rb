# frozen_string_literal: true

require "test_helper"
require "stringio"
require "all/vblank/ruby_compiler/test_names_picked_while_the_game_runs"

# Names picked while the game runs for what only the Advance has: part of the screen faded, and
# places.
class TestNamesPickedOnTheAdvance < Minitest::Test
  include RubyAnswers
  include PickedNameGames

  Painted = Struct.new(:c)

  def test_fade_s_under_given_a_name_picked_while_the_game_runs
    line = proc { |name| fade :black, 50, under: name }

    assert_picks_as_written(:ui, :world) { |first, second, picked| showing(line, first, second, picked: picked) }
  end

  # A game whose names the build cannot follow, with a mode that is no color and no button, makes a
  # cartridge: each line stops the game only if such a name comes.
  def test_a_cartridge_is_made_where_a_line_cannot_be_given_the_wrong_names
    { "draw_text" => proc { |sign| draw_text "A", 9, 9, sign.c },
      "draw_number" => proc { |sign| draw_number 1, 9, 9, sign.c },
      "flash_screen" => proc { |sign| flash_screen sign.c, frames: 3 } }.each do |verb, line|
      game = VBlank.game("PICKED", consoles: [:gba]) do
        screen :bitmap
        signs = []
        n = 0
        mode = :title
        game_loop do
          n += 1
          mode = :play if n > 8
          signs << Painted.new(n.even? ? :red : :blue) if signs.size < 3
          signs.each { |sign| instance_exec(sign, &line) }
          draw_rect_at 1, 1, 1, 1, :white if mode == :play
        end
      end
      warnings = StringIO.new
      game.build_rom(console: :gba, out: StringIO.new, err: warnings, profile: false)

      refute_match(/can be given/, warnings.string, verb)
    end
  end

  # `blit` reads a picture's name only as the cartridge is made. A game whose names the build cannot
  # follow gives the line every name it has.
  def test_a_cartridge_is_made_where_blit_is_given_a_picture_or_nil
    pictures = %i[dot dot dot].freeze
    { "a table's" => proc { |_sign, n| pictures[n % 3] }, "a field's" => proc { |sign, _n| sign.c } }.each do |from, read|
      game = VBlank.game("PICKED", consoles: [:gba]) do
        screen :bitmap
        image(:dot, "#" => :red) { "########\n" * 8 }
        signs = []
        n = 0
        mode = :title
        game_loop do
          n += 1
          mode = :play if n > 8
          signs << Painted.new(:dot) if signs.size < 2
          signs.each { |sign| blit((n.even? ? instance_exec(sign, n, &read) : nil), 8, 8) if n > 2 }
          draw_rect_at 1, 1, 1, 1, :white if mode == :play
        end
      end

      assert_operator game.build_rom(console: :gba, out: StringIO.new, err: StringIO.new, profile: false).buffer.bytesize, :>, 0, from
    end
  end

  def test_a_name_tested_for_leaves_no_color_that_is_none_in_the_cartridge
    game = VBlank.game("PICKED", consoles: [:gba]) do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        ink = n.even? ? :red : :none
        draw_text "A", 9, 8, ink unless ink == :none
      end
    end

    assert_operator game.build_rom(console: :gba, out: StringIO.new, err: StringIO.new, profile: false).buffer.bytesize, :>, 0
  end

  # Two picks on one line, where `fade` goes toward black or white only and a test keeps the other
  # color off the line. The layer's lines all refuse that color, which is the color's fault.
  def test_two_picks_on_one_line_where_a_test_keeps_off_a_name_that_is_not_taken
    picked = proc do |name|
      tone = name == :ui ? :black : :red
      fade tone, 50, under: name if tone != :red
    end
    written = proc do |name|
      tone = name == :ui ? :black : :red
      fade :black, 50, under: :ui if tone != :red
    end

    assert_equal pictures_of(showing(written, :ui, :world, picked: true)),
                 pictures_of(showing(picked, :ui, :world, picked: true))
  end

  # The same, for places, which a tear-free screen draws. +eye+ is the game's viewer.
  private def place_cases = {
    "draw_place" => [:left_wall, :right_wall, proc { |name, eye| draw_place name, seen_by: eye }],
    "change_picture, to" => [:red_tile, :green_tile, proc { |name, eye|
      change_picture :left_wall, slot: :red_tile, to: name
      draw_place :left_wall, seen_by: eye
    }]
  }

  PLACE_TITLES = ["draw_place", "change_picture, to"].freeze

  # A spot is a thing with a place of its own, which no variable holds as a number.
  def test_screen_spot_given_a_picked_name_asks_for_a_line_for_each_name
    spot = proc { |name, eye| draw_rect_at screen_spot(name, 0, seen_by: eye).x, 8, 4, 4, :white }
    game = viewing(spot, :left_wall, :right_wall, picked: true)

    error = assert_raises(VBlank::RubyCompiler::Refused) { built_program(:compiled, &game) }
    assert_match(/`screen_spot` gives back a thing/, error.message)
  end

  def test_every_place_case_has_a_title = assert_equal(PLACE_TITLES, place_cases.keys)

  def test_the_cases_here_are_the_ones_the_list_of_verbs_counts
    assert_equal ADVANCE_TITLES, ["fade, under", *PLACE_TITLES, "screen_spot"]
  end

  private def viewing(line, one, two, picked:)
    proc do
      screen :bitmap, tear_free: true
      image(:red_tile, "#" => :red) { "########\n" * 8 }
      image(:green_tile, "#" => :green) { "########\n" * 8 }
      place :left_wall do
        pictures :red_tile, :green_tile
        face point(-1.0, 1.0, 3.0), point(0.0, 1.0, 3.0), point(0.0, -1.0, 3.0), point(-1.0, -1.0, 3.0),
             picture: :red_tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      place :right_wall do
        face point(0.0, 1.0, 3.0), point(1.0, 1.0, 3.0), point(1.0, -1.0, 3.0), point(0.0, -1.0, 3.0),
             picture: :green_tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      n = 0
      game_loop do
        n += 1
        up = n % 4 < 2
        clear_screen :black
        if picked
          instance_exec(up ? one : two, eye, &line)
        elsif up
          instance_exec(one, eye, &line)
        else
          instance_exec(two, eye, &line)
        end
      end
    end
  end

  PLACE_TITLES.each do |title|
    define_method(:"test_#{title.tr(" ,", '_')}_given_a_name_picked_while_the_game_runs") do
      one, two, line = place_cases.fetch(title)

      assert_picks_as_written(one, two) { |first, second, picked| viewing(line, first, second, picked: picked) }
    end
  end
end
