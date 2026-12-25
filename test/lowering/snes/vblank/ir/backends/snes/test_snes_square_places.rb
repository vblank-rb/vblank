# frozen_string_literal: true

require "test_helper"
require "stringio"

# A Super Nintendo draws four squares of 8×8 as one of its 128 sprite entries, and the build puts
# those squares of 16×16 where a picture takes the fewest entries with no row of it wider than
# on the grid of 16 from its corner (SpritePieces.big_squares). Every picture here is held to
# its own pixels, and the checked run holds the cartridge to the interpreter.
class TestSNESSquarePlaces < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  COLORS = { "." => :transparent, "r" => :red, "w" => :white, "g" => :green }.freeze
  SIDE = 24

  # A man of 20×14 pixels at the foot of a picture of 24×24, rows 10 to 23, as a board game may
  # draw one: six squares of 8×8 are drawn in it, none in its top row of them.
  SITTING = Array.new(SIDE) do |y|
    Array.new(SIDE) do |x|
      next "." if y < 10 || x > 19
      next "w" if y == 10 || y == 23 || x.zero? || x == 19

      ((x + y) % 5).zero? ? "g" : "r"
    end.join
  end.freeze

  # Where the +number+th of a board of men stands, eight across.
  def self.place(number) = [8 + ((number % 8) * 30), 40 + ((number / 8) * 32)]

  private def checked(frames: 3, &game)
    program = VBlank.game("PLACES", consoles: %i[snes], &game).program(console: :snes)
    SNES::CheckedRun.new.run(program, frames: frames)
  end

  # Whether every drawn pixel of +rows+ put at +x+, +y+, on the picture's rows +down+, is on the
  # screen in its colour.
  private def pixels_wrong(run, rows, x, y, down: 0...rows.length)
    down.flat_map do |line|
      rows[line].each_char.with_index.filter_map do |letter, across|
        next if letter == "."

        shown = run.screen.pixel(x + across, y + line)
        [across, line] unless shown == VBlank::Graphics::Color.resolve(COLORS.fetch(letter))
      end
    end
  end

  private def lettered_board(men:)
    proc do
      screen :tiled
      image(:man, TestSNESSquarePlaces::COLORS) { TestSNESSquarePlaces::SITTING.join("\n") }
      draw_text "ABCDEFGHIJ", 8, 8, :white
      draw_text "KLMNOPQRST", 8, 200, :white
      men.times { |n| sprite :"piece#{n}", image: :man, at: TestSNESSquarePlaces.place(n) }
      game_loop { }
    end
  end

  private def strip(run, top) = (0...8).map { |down| (0...256).map { |x| run.screen.pixel(x, top + down) } }

  # A man is one square of 16×16 over its drawn rows and two squares of 8×8: 72 entries for 24
  # men, so the sprites of one screen and twenty letters stay within the table's 128.
  def test_two_dozen_men_drawn_low_in_their_pictures_and_twenty_letters_are_all_there
    err = StringIO.new
    VBlank.build("PLACES", console: :snes, out: StringIO.new, err: err, &lettered_board(men: 24))
    run = checked(&lettered_board(men: 24))

    refute_match(/sprite table|on row/, err.string)
    24.times do |number|
      assert_empty pixels_wrong(run, SITTING, *self.class.place(number)), "number #{number}"
    end
    # The letters as a screen with nothing else on it shows them.
    alone = checked(&lettered_board(men: 0))
    [8, 200].each do |top|
      assert_operator strip(alone, top).flatten.uniq.length, :>, 1, "the letters alone draw at row #{top}"
      assert_equal strip(alone, top), strip(run, top), "every letter of row #{top}"
    end
  end

  LOWER = [0, 29, 58, 87, 116, 145].freeze
  UPPER = [0, 29, 58, 87, 116, 145, 174, 232].freeze

  # Fourteen men, six of them eight rows below the other eight and behind them. Their squares
  # start eight rows down the picture, so the console's 34 slivers of a row are passed only on
  # the rows both ranks are drawn on, 56 to 63, where the man in front loses parts, and the
  # interpreter leaves out the same ones. With squares at the picture's corner, the lower men's
  # blank rows would count on rows 48 to 55 too, and the man in front would lose parts there.
  def test_a_row_past_the_slivers_loses_the_same_parts_as_the_interpreter_says
    run = checked do
      screen :tiled
      image(:man, TestSNESSquarePlaces::COLORS) { TestSNESSquarePlaces::SITTING.join("\n") }
      TestSNESSquarePlaces::LOWER.each_with_index { |x, n| sprite :"lower#{n}", image: :man, at: [x, 48] }
      TestSNESSquarePlaces::UPPER.each_with_index { |x, n| sprite :"upper#{n}", image: :man, at: [x, 40] }
      game_loop { }
    end

    UPPER.each { |x| assert_empty pixels_wrong(run, SITTING, x, 40, down: 8...16), "the upper man at #{x}" }
    LOWER.each { |x| assert_empty pixels_wrong(run, SITTING, x, 48, down: 16...24), "the lower man at #{x}" }
    refute_empty pixels_wrong(run, SITTING, UPPER.last, 40, down: 16...24), "the man in front loses a part"
  end
  # A pole of 8×16 pixels low in a picture of 16×24, one 8×8 square in each of two squares of the
  # grid.
  POLE = (Array.new(8, "." * 16) + Array.new(16, "#{'r' * 8}#{'.' * 8}")).freeze

  # Twenty poles 12 pixels apart take 20 of the console's 34 slivers of a row as pieces of 8×8, and
  # would take 40 with a square over each.
  def test_twenty_poles_on_one_row_are_all_there
    run = checked do
      screen :tiled
      image(:pole, TestSNESSquarePlaces::COLORS) { TestSNESSquarePlaces::POLE.join("\n") }
      20.times { |n| sprite :"pole#{n}", image: :pole, at: [n * 12, 80] }
      game_loop { }
    end

    20.times { |n| assert_empty pixels_wrong(run, POLE, n * 12, 80), "pole #{n}" }
  end

  # The pixels of an 8×8 square that says +number+: a bit of it on each of the first pixels of the
  # top row, in +letter+, and a last pixel that is always drawn.
  def self.numbered(number, letter)
    (Array.new(8) { |x| number[x] == 1 ? letter : "." }.join + ("." * 55) + letter).scan(/.{8}/)
  end

  # Twenty sprites of one full picture of 32×32 and a sprite of 130 poses of poles, each pose its
  # own two 8×8 squares: 276 tiles. A square over each pole would take four tiles a pose and pass
  # the console's 512, and then no sprite of the game could keep its squares.
  FULL = Array.new(32) do |y|
    (0...4).map { |column| TestSNESSquarePlaces.numbered(((y / 8) * 4) + column + 1, "w")[y % 8] }.join
  end.freeze

  def self.pole_pose(number)
    Array.new(8, "." * 16) +
      (numbered(number, "r") + numbered(number, "g")).map { |line| "#{line}#{'.' * 8}" }
  end

  def self.full_place(number) = [(number % 8) * 32, 8 + ((number / 8) * 40)]

  def test_many_poses_of_poles_cost_no_sprite_its_squares
    game = proc do
      screen :tiled
      image(:full, TestSNESSquarePlaces::COLORS) { TestSNESSquarePlaces::FULL.join("\n") }
      poses = Array.new(130) do |n|
        name = :"pose#{n}"
        image(name, TestSNESSquarePlaces::COLORS) { TestSNESSquarePlaces.pole_pose(n).join("\n") }
        name
      end
      20.times { |n| sprite :"full#{n}", image: :full, at: TestSNESSquarePlaces.full_place(n) }
      hero = sprite :hero, at: [40, 160], facing: poses.to_h { |name| [name, name] }
      hero.face :pose129
      game_loop { }
    end
    run = checked(&game)

    20.times { |n| assert_empty pixels_wrong(run, FULL, *self.class.full_place(n)), "full picture #{n}" }
    assert_empty pixels_wrong(run, self.class.pole_pose(129), 40, 160), "the pose"
  end

  FEET = %w[r g w].freeze # The colours of a walking man's feet, left to right

  # A man of 24×16 pixels at the foot of a picture of 24×24, whose lower half says which pose it is:
  # one square over the middle of him takes four tiles of its own each pose, where the grid's
  # square is over his upper half, the same in every pose.
  def self.walking_pose(number)
    top = (0...8).map { |y| (0...3).map { |column| numbered(column + 1, "w")[y] }.join }
    feet = (0...8).map { |y| FEET.map { |letter| numbered(number + 4, letter)[y] }.join }
    Array.new(8, "." * 24) + top + feet
  end

  # A game of 22 such men, one walking through all +count+ poses and 21 standing in the last: 110
  # rows of the sprite table with each square on the grid of 16, and 132 cut into 8×8 squares, past
  # its 128.
  private def walking_men(count)
    proc do
      screen :tiled
      poses = Array.new(count) do |n|
        name = :"pose#{n}"
        image(name, TestSNESSquarePlaces::COLORS) { TestSNESSquarePlaces.walking_pose(n).join("\n") }
        name
      end
      hero = sprite :hero, at: TestSNESSquarePlaces.place(0), facing: poses.to_h { |name| [name, name] }
      hero.face poses.last
      (1..21).each { |n| sprite :"man#{n}", image: poses.last, at: TestSNESSquarePlaces.place(n) }
      game_loop { }
    end
  end

  private def assert_every_man_whole(count)
    err = StringIO.new
    VBlank.build("PLACES", console: :snes, out: StringIO.new, err: err, &walking_men(count))
    run = checked(&walking_men(count))

    refute_match(/8×8|sprite table/, err.string)
    22.times do |number|
      assert_empty pixels_wrong(run, self.class.walking_pose(count - 1), *self.class.place(number)), "man #{number}"
    end
  end

  # 130 poses fit the console's 512 tiles on the grid and not with a square moved over each man's
  # middle.
  def test_poses_that_share_tiles_only_on_the_grid_keep_the_grids_squares
    assert_every_man_whole(130)
  end

  # With 103 poses, the tiles of 8×8 still fit where there is no place left for the last poses'
  # moved squares. Those poses would take six rows each with no word of it.
  def test_a_moved_square_with_no_place_for_its_tiles_is_not_cut_small
    assert_every_man_whole(103)
  end
  # Two screens of 80 full pictures, whose tiles run out before any square is moved, so each screen
  # takes its own, and then a screen of the walking men, whose moved squares run out of them. Those
  # go back on the grid; cutting that screen small would lose a man.
  def test_a_screen_keeps_the_grids_squares_where_its_moved_ones_do_not_fit
    game = proc do
      screen :tiled
      2.times do |screen_number|
        crowd = Array.new(80) do |n|
          name = :"full#{screen_number}_#{n}"
          image(name, TestSNESSquarePlaces::COLORS) { TestSNESSquarePlaces.numbered_full((screen_number * 80) + n).join("\n") }
          name
        end
        scene(:"crowded#{screen_number}") do
          sprite :"far#{screen_number}", at: [80, 80], facing: crowd.to_h { |name| [name, name] }
        end
      end
      poses = Array.new(130) do |n|
        name = :"pose#{n}"
        image(name, TestSNESSquarePlaces::COLORS) { TestSNESSquarePlaces.walking_pose(n).join("\n") }
        name
      end
      scene(:men) do
        hero = sprite :hero, at: TestSNESSquarePlaces.place(0), facing: poses.to_h { |name| [name, name] }
        hero.face poses.last
        (1..21).each { |n| sprite :"man#{n}", image: poses.last, at: TestSNESSquarePlaces.place(n) }
      end
      state = 2
      game_loop do
        state = 0 if pressed(:a) # a write, so that state is a number the game keeps
        call({ 0 => :crowded0, 1 => :crowded1, 2 => :men }, number: :state)
      end
    end
    err = StringIO.new
    VBlank.build("PLACES", console: :snes, out: StringIO.new, err: err, &game)
    run = checked(&game)

    refute_match(/8×8|sprite table/, err.string)
    22.times do |number|
      assert_empty pixels_wrong(run, self.class.walking_pose(129), *self.class.place(number)), "man #{number}"
    end
  end

  # A full picture of 16×16 whose four 8×8 squares say +number+, each in a way of its own.
  def self.numbered_full(number)
    top = (0...8).map { |y| "#{numbered(number, 'r')[y]}#{numbered(number, 'g')[y]}" }
    bottom = (0...8).map { |y| "#{numbered(number, 'w')[y]}#{numbered(number + 80, 'r')[y]}" }
    top + bottom
  end
end
