# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A square of 16×16 is one row of the sprite table and two strips on each of its lines, the blank
# one too. One whose left or right half draws nothing is kept as its two pieces of 8×8, one strip
# on each line, at the price of a row more in the table, while the table has room for it.
class TestSpritesWithABlankSideOnTheSuperNintendo < Minitest::Test
  include CompiledProgram

  # A wide mark that draws six pixels at each of its ends.
  MARK = Array.new(16) { "#" * 6 + "." * 20 + "#" * 6 }.freeze

  # Nine marks on one row hold 36 strips as squares, and 18 as pieces of 8×8.
  def test_a_row_of_marks_with_a_see_through_middle_is_all_there
    game = marks_game((0...9).map { |i| [i * 26, 40] })
    screen = game_player.run(game, frames: 3).screen

    assert_marks_drawn screen, (0...9).map { |i| [i * 26, 40] }
    assert_empty Reference.new.run(game, frames: 3).crowded_rows
    assert_equal [[8, 8]] * 4, mark_pieces(game)
  end

  # Forty marks take 160 rows of the table as pieces of 8×8, which has 128, and 80 as squares. So
  # they stay squares, and every one is drawn.
  def test_marks_past_the_room_of_the_table_stay_squares
    places = (0...40).map { |i| [(i % 8) * 32, 8 + ((i / 8) * 24)] }
    game = marks_game(places)

    assert_marks_drawn game_player.run(game, frames: 3).screen, places
    assert_equal [[16, 16]] * 2, mark_pieces(game)
  end

  # Marks that can put no more on a row than the console draws stay squares: the pieces of 8x8
  # take more time on every frame.
  def test_marks_too_few_to_crowd_a_row_stay_squares
    places = (0...9).map { |i| [i * 20, i * 24] }
    game = marks_game(places)

    assert_marks_drawn game_player.run(game, frames: 3).screen, places
    assert_equal [[16, 16]] * 2, mark_pieces(game)
  end

  # A picture one piece wide has no side to be joined to.
  def test_a_picture_eight_wide_is_never_a_square
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :snes)) do
      screen :tiled
      image(:end, "#" => :red, "." => :transparent) { (["######.."] * 16).join("\n") }
      sprite :end, at: [10, 40]
      sprite :end, at: [40, 40]
      game_loop {}
    end
    game_player.run(game, frames: 3)

    assert_equal [[8, 8]] * 2, built_pieces(game, :end)
  end

  # Pictures of random pieces, many with a blank side, drawn as the interpreter draws them. The
  # run of the cartridge is checked against it pixel for pixel.
  def test_random_pictures_are_drawn_as_the_interpreter_draws_them
    random = Random.new(34)
    pictures = Array.new(12) { |number| random_picture(random, number) }
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :snes)) do
      screen :tiled
      pictures.each_with_index do |rows, number|
        image(:"random#{number}", "#" => :red, "o" => :green, "." => :transparent) { rows }
        sprite :"random#{number}", at: [(number % 4) * 60, (number / 4) * 48]
      end
      game_loop {}
    end
    screen = game_player.run(game, frames: 3).screen
    interpreter = Reference.new.run(game, frames: 3).screen

    assert_equal (0...224).map { |y| (0...256).map { |x| interpreter.pixel(x, y) } },
                 (0...224).map { |y| (0...256).map { |x| screen.pixel(x, y) } }
  end

  private def marks_game(places)
    mark = MARK
    compiled_program(options: VBlank::Cartridge::Options.new(console: :snes)) do
      screen :tiled
      image(:mark, "#" => :red, "." => :transparent) { mark.join("\n") }
      places.each { |place| sprite :mark, at: place }
      game_loop {}
    end
  end

  private def assert_marks_drawn(screen, places)
    red = VBlank::Graphics::Color.resolve(:red)
    places.each do |x, y|
      16.times do |down|
        [*0...6, *26...32].each { |across| assert_equal red, screen.pixel(x + across, y + down), "#{x + across},#{y + down}" }
      end
    end
  end

  # The sizes of the pieces the build made of the picture +name+, and those of the mark's.
  private def built_pieces(game, name)
    game.sprite_pieces_built_on(:snes) { flunk "no build" }.fetch([name, nil]).map { |_, _, wide, tall| [wide, tall] }
  end

  private def mark_pieces(game) = built_pieces(game, :mark)

  # A picture of 3 or 4 pieces each way, each piece blank, full or half full.
  private def random_picture(random, number)
    wide, tall = [[32, 32], [24, 24], [32, 16], [16, 32]][number % 4]
    cells = (0...(tall / 8)).map do
      (0...(wide / 8)).map { [nil, nil, "########", "o......."].sample(random: random) }
    end
    cells.flat_map { |row| Array.new(8) { row.map { |cell| cell || "........" }.join } }.join("\n")
  end
end
