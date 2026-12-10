# frozen_string_literal: true

require "test_helper"
require "differential"

# Words nobody knew when the cartridge was built: a name kept in a list and drawn with `draw_text`,
# a letter at a time, each at its own width.
class TestDrawTextFromAList < Minitest::Test
  include Differential

  WHITE = 0x7FFF
  BLACK = 0

  # A font whose letters are told apart by their widths: I a line, W as wide as three.
  private def name_game(&draw)
    test = self
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      font :thin do
        glyph "I", "#\n#"
        glyph "W", "###\n# #"
      end
      name = list :name, capacity: 8, width: :byte
      "IWI".each_byte { |code| name.push code }
      game_loop do
        clear_screen :black
        test.instance_exec(self, name, &draw)
      end
    end
    b.finalize_program
    b.program
  end

  private def lit(program, x, y) = game_player.run(program, frames: 3).screen.pixel(x, y) == WHITE

  def test_a_name_in_a_list_is_drawn_at_each_letters_own_width
    program = name_game { |b, name| b.draw_text name, 10, 20, :white, font: :thin }

    assert lit(program, 10, 20), "I"
    refute lit(program, 11, 20), "the gap after it"
    assert lit(program, 12, 20), "W's first column"
    assert lit(program, 14, 20), "W's last column"
    refute lit(program, 13, 21), "the hole in W"
    refute lit(program, 15, 20), "the gap after it"
    assert lit(program, 16, 21), "the last I, at its own place and not a fixed width's"
  end

  def test_the_console_draws_the_name_as_the_interpreter_does
    program = name_game { |b, name| b.draw_text name, 10, 20, :white, font: :thin }

    assert_backends_agree(program, frames: 3, name: "NAMES")
  end

  def test_from_and_length_pick_a_run_of_the_list
    program = name_game { |b, name| b.draw_text name, 10, 20, :white, font: :thin, from: 1, length: 1 }

    assert lit(program, 10, 20), "W's first column, where the run starts"
    assert lit(program, 12, 20), "W's last column"
    refute lit(program, 14, 20), "nothing of the I after it"
  end

  def test_the_place_can_be_worked_out_as_the_game_runs
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      name = list :name, capacity: 4, width: :byte
      across = var :across, 30
      name.push 65
      game_loop do
        clear_screen :black
        across += 1
        draw_text name, across, 20, :white
      end
    end
    b.finalize_program

    assert_equal WHITE, game_player.run(b.program, frames: 2).screen.pixel(32 + 2, 20)
  end

  private def sentence_codes_game(codes, width:)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      line = list :line, capacity: 8, width: width
      codes.each { |code| line.push code }
      left = var :left, 10
      game_loop do
        clear_screen :black
        draw_text line, left, 20, :white, font: :default
      end
    end
    b.finalize_program
    b.program
  end

  # A sentence in a list, drawn in a built-in font, where +across+ and +down+ are variables the
  # game works out (so the place is not known while building, as played text never is).
  private def sentence_game(words, font:, color: :white, across: 10, down: 20, length: nil)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      line = list :line, capacity: 40, width: :byte
      words.each_byte { |code| line.push code }
      left = var :left, across
      top = var :top, down
      game_loop do
        clear_screen :black
        draw_text line, left, top, color, font: font, length: length
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_sentence_comes_out_the_same_in_each_built_in_font
    %i[default tiny].each do |font|
      program = sentence_game("HIGH SCORE 0420: ABC xyz", font: font)

      screen = game_player.run(program, frames: 3).screen
      assert (10...60).any? { |x| (20...28).any? { |y| screen.pixel(x, y) == WHITE } }, "#{font} drew something"
      assert_backends_agree(program, frames: 3, name: "SENT")
    end
  end

  def test_a_sentence_comes_out_the_same_in_another_colour
    program = sentence_game("HP 99", font: :default, color: :red)

    assert_backends_agree(program, frames: 3, name: "RED")
  end

  def test_letters_cut_off_at_each_edge_of_the_screen_come_out_the_same
    [[-7, 20], [-2, 20], [232, 20], [236, 20], [10, -3], [10, 154], [10, 158], [-30, 20], [300, 20]].each do |across, down|
      program = sentence_game("ABC12", font: :default, across: across, down: down)

      assert_backends_agree(program, frames: 3, name: "EDGE")
    end
  end

  # A code the font has no letter for draws what the interpreter draws: a table is read inside its
  # ends by wrapping where its length is a power of two and by holding to its ends where it is not
  # (the default font's rows table is not), so only the font's own edge rows show.
  def test_codes_past_the_font_come_out_the_same_in_a_font_whose_table_is_not_a_power_of_two
    [[65, 200, 66], [65, -1, 66], [65, 128, 127, 66], [65, -56, 66]].each do |codes|
      %i[word byte].each do |width|
        program = sentence_codes_game(codes, width: width)

        assert_backends_agree(program, frames: 3, name: "CODES")
      end
    end
  end

  def test_codes_past_the_font_come_out_the_same_in_a_font_whose_table_is_a_power_of_two
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      font :eight do
        glyph "A", "#.......\n.#......\n..#.....\n...#....\n....#...\n.....#..\n......#.\n.......#"
        glyph "~", "########\n#......#\n#......#\n#......#\n#......#\n#......#\n#......#\n########"
      end
      line = list :line, capacity: 8, width: :word
      [65, 200, -1, 126].each { |code| line.push code }
      game_loop do
        clear_screen :black
        draw_text line, 10, 20, :white, font: :eight
      end
    end
    b.finalize_program

    assert_backends_agree(b.program, frames: 3, name: "POW2")
  end

  def test_a_place_at_the_top_of_the_number_range_draws_what_the_interpreter_draws
    [2_147_483_645, 2_147_483_647, -2_147_483_648, -2_147_483_640].each do |across|
      program = sentence_game("HI", font: :default, across: across)

      assert_backends_agree(program, frames: 3, name: "HUGE")
    end
  end

  # The Advance draws a letter its own way, a row of bits at a time, where the interpreter runs the
  # plain loops. This plays every code a list can hold, and some it cannot mean, through both, so
  # the one cannot drift from the other.
  def test_every_code_comes_out_the_same_in_each_font
    %i[default tiny].each do |font|
      b = Builder.new
      b.instance_eval do
        screen :bitmap
        line = list :line, capacity: 160, width: :word
        (-8...152).each { |code| line.push code }
        game_loop do
          clear_screen :black
          10.times { |k| draw_text line, 2, 2 + (k * 9), :white, font: font, from: k * 16, length: 16 }
        end
      end
      b.finalize_program

      assert_backends_agree(b.program, frames: 3, name: "ALL")
    end
  end

  def test_nothing_is_drawn_for_an_empty_run_of_words
    program = sentence_game("HELLO", font: :default, length: 0)

    refute lit(program, 10, 20), "no letters"
    assert_backends_agree(program, frames: 3, name: "NONE")
  end

  def test_nothing_is_drawn_for_an_empty_list
    program = sentence_game("", font: :default)

    refute lit(program, 10, 20), "no letters"
    assert_backends_agree(program, frames: 3, name: "NONE")
  end

  def test_a_font_with_wide_letters_comes_out_the_same
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      font :wide do
        glyph "A", "#########\n#.......#\n#########"
        glyph "B", "####\n#..#\n####"
      end
      line = list :line, capacity: 8, width: :byte
      "ABBA".each_byte { |code| line.push code }
      left = var :left, 230
      game_loop do
        clear_screen :black
        draw_text line, left, 40, :white, font: :wide
      end
    end
    b.finalize_program

    assert_backends_agree(b.program, frames: 3, name: "WIDE")
  end

  def test_a_tiled_screen_is_pointed_at_a_canvas
    error = assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen :tiled
        name = list :name, capacity: 4, width: :byte
        draw_text name, 10, 20, :white
      end
    end

    assert_match(/canvas/, error.message)
  end

  def test_a_place_only_known_from_the_words_is_refused
    error = assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen :bitmap
        name = list :name, capacity: 4, width: :byte
        draw_text name, :center, 20, :white
      end
    end

    assert_match(/not known until the game runs/, error.message)
  end

  def test_from_is_refused_with_words_written_in_the_program
    error = assert_raises(ArgumentError) do
      b = Builder.new
      b.instance_eval do
        screen :bitmap
        draw_text "HI", 10, 20, :white, from: 1
      end
    end

    assert_match(/list of character codes/, error.message)
  end
end
