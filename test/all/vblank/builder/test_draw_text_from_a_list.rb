# frozen_string_literal: true

require "test_helper"
require "differential"

# Words nobody knew when the cartridge was built: a name kept in a list and drawn with `draw_text`,
# a letter at a time, each at its own width.
class TestDrawTextFromAList < Minitest::Test
  include Differential

  WHITE = 0x7FFF
  BLACK = 0

  # The game as the compiler reads it, built for this run's console.
  private def compiled(name, &block)
    VBlank.game(name, consoles: [game_console], plain_ruby: :compiled, &block)
          .program(console: game_console, variant: VBlank::Testing.variant)
  end

  # A font whose letters are told apart by their widths: I a line, W as wide as three. The name is
  # drawn whole, or +length+ items of it from +from+.
  private def name_game(from: 0, length: 3)
    compiled("NAMEGAME") do
      screen :bitmap
      font :thin do
        glyph "I", "#\n#"
        glyph "W", "###\n# #"
      end
      name = Array.new(capacity: 8)
      [73, 87, 73].each { |code| name << code }
      game_loop do
        clear_screen :black
        name[0] = name[0] # a list is an Array the game changes
        draw_text name, 10, 20, :white, font: :thin, from: from, length: length
      end
    end
  end

  private def lit(program, x, y) = game_player.run(program, frames: 3).screen.pixel(x, y) == WHITE

  def test_a_name_in_a_list_is_drawn_at_each_letters_own_width
    program = name_game

    assert lit(program, 10, 20), "I"
    refute lit(program, 11, 20), "the gap after it"
    assert lit(program, 12, 20), "W's first column"
    assert lit(program, 14, 20), "W's last column"
    refute lit(program, 13, 21), "the hole in W"
    refute lit(program, 15, 20), "the gap after it"
    assert lit(program, 16, 21), "the last I, at its own place and not a fixed width's"
  end

  def test_the_console_draws_the_name_as_the_interpreter_does
    program = name_game

    assert_backends_agree(program, frames: 3, name: "NAMES")
  end

  def test_from_and_length_pick_a_run_of_the_list
    program = name_game(from: 1, length: 1)

    assert lit(program, 10, 20), "W's first column, where the run starts"
    assert lit(program, 12, 20), "W's last column"
    refute lit(program, 14, 20), "nothing of the I after it"
  end

  def test_the_place_can_be_worked_out_as_the_game_runs
    program = compiled("PLACE") do
      screen :bitmap
      name = Array.new(capacity: 4)
      name << 65
      across = 30
      game_loop do
        clear_screen :black
        across += 1
        name[0] = name[0] # a list is an Array the game changes
        draw_text name, across, 20, :white
      end
    end

    assert_equal WHITE, game_player.run(program, frames: 2).screen.pixel(32 + 2, 20)
  end

  private def sentence_codes_game(codes)
    compiled("CODES") do
      screen :bitmap
      line = Array.new(capacity: 8)
      codes.each { |code| line << code }
      left = 10
      game_loop do
        clear_screen :black
        line[0] = line[0] # a list is an Array the game changes
        draw_text line, left, 20, :white, font: :default
      end
    end
  end

  # A sentence in a list, drawn in a built-in font, where +across+ and +down+ are variables the
  # game works out (so the place is not known while building, as played text never is).
  private def sentence_game(words, font:, color: :white, across: 10, down: 20, length: nil)
    compiled("SENTENCE") do
      screen :bitmap
      line = Array.new(capacity: 40)
      words.each_byte { |code| line << code }
      left = across
      top = down
      game_loop do
        clear_screen :black
        line[0] = line[0] # a list is an Array the game changes
        draw_text line, left, top, color, font: font, length: length
      end
    end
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
      program = sentence_codes_game(codes)

      assert_backends_agree(program, frames: 3, name: "CODES")
    end
  end

  def test_codes_past_the_font_come_out_the_same_in_a_font_whose_table_is_a_power_of_two
    program = compiled("POW2") do
      screen :bitmap
      font :eight do
        glyph "A", "#.......\n.#......\n..#.....\n...#....\n....#...\n.....#..\n......#.\n.......#"
        glyph "~", "########\n#......#\n#......#\n#......#\n#......#\n#......#\n#......#\n########"
      end
      line = Array.new(capacity: 8)
      [65, 200, -1, 126].each { |code| line << code }
      game_loop do
        clear_screen :black
        line[0] = line[0] # a list is an Array the game changes
        draw_text line, 10, 20, :white, font: :eight
      end
    end

    assert_backends_agree(program, frames: 3, name: "POW2")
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
      program = compiled("ALL") do
        screen :bitmap
        line = Array.new(capacity: 160)
      (-8...152).each { |code| line << code }
        game_loop do
          clear_screen :black
          line[0] = line[0] # a list is an Array the game changes
          10.times { |k| draw_text line, 2, 2 + (k * 9), :white, font: font, from: k * 16, length: 16 }
        end
      end

      assert_backends_agree(program, frames: 3, name: "ALL")
    end
  end
end
