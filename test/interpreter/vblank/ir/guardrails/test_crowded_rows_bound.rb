# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# The check for crowded rows must not count less than a console draws. Random pictures and games:
# what it takes a row to hold, held to the pieces the build makes, and what it reports, held to
# what a play leaves out.
class TestCrowdedRowsBound < Minitest::Test
  include CompiledProgram

  SpriteLines = VBlank::IR::Backends::SpriteLines

  # One picture as a game gives it: its pieces, or its size and the rows and columns it draws.
  Picture = Data.define(:width, :height, :lit, :pieces) do
    def art = Array.new(height) { |y| Array.new(width) { |x| lit.any? { |xs, ys| xs.cover?(x) && ys.cover?(y) } ? "#" : "." }.join }
  end

  PICTURE_SEEDS = 24
  PICTURES_A_GAME = 6

  # Before the Super Nintendo's build the check takes each row from the pictures alone. The build
  # cuts two sides of some pictures at rows of their own, so it must allow for that and for pieces
  # over each other.
  def test_the_bound_taken_before_the_build_is_not_below_what_the_build_cuts
    outside_the_box = 0
    (1..PICTURE_SEEDS).each do |seed|
      random = Random.new(seed)
      pictures = Array.new(PICTURES_A_GAME) { |i| i < 3 ? banded_picture(random) : any_picture(random) }
      program = program_of(:snes) { pictures.each_with_index.map { |picture, i| [picture, i, [[i * 36, 20]]] } }

      pictures.each_index do |i|
        name = :"picture#{i}"
        node = program.walk.find { |one| one.kind == :bitmap && one.name == name }
        places = SpriteLines.places_built(program, name, nil)
        image = VBlank::IR::Assets::Image.of(node)
        outside_the_box += 1 if places.any? { |_, down, _, tall| down.negative? || down + tall > (image.height + 7) / 8 * 8 }

        at = [random.rand(-20..240), random.rand(-20..150)]
        assert_not_below(image, places, at, "seed #{seed}, picture #{i}")
      end
    end
    assert_operator outside_the_box, :>, 0, "no picture was cut outside its box, so nothing tried that"
  end

  def test_a_play_that_loses_pixels_is_reported_on_the_super_nintendo
    assert_every_loss_reported(:snes, sides: [8, 16, 24, 32], counts: 6..24, row_holds: 272)
  end

  def test_a_play_that_loses_pixels_is_reported_on_the_color
    assert_every_loss_reported(:gbc, sides: [8, 16, 24], counts: 3..14, row_holds: 80)
  end

  def test_a_play_that_loses_pixels_is_reported_on_the_genesis
    assert_every_loss_reported(:genesis, sides: [8, 16, 24, 32], counts: 6..24, row_holds: 320)
  end

  GAME_SEEDS = 60

  # Random still games: where a play of one leaves out a pixel that would be seen, the check must
  # report something. +row_holds+ is how many pixels of sprites the console draws on a row. Half
  # the games are rows of sprites placed anywhere; half are two rows that meet, their widths near
  # what the row holds, which is where a count that is a little low misses.
  private def assert_every_loss_reported(console, sides:, counts:, row_holds:)
    lost = 0
    (1..GAME_SEEDS).each do |seed|
      random = Random.new(seed)
      program = program_of(console) do
        seed.even? ? rows_anywhere(random, sides, counts) : rows_that_meet(random, sides, row_holds)
      end
      next if VBlank::IR::Backends::Reference.new.run(program, frames: 3).crowded_row_messages.empty?

      lost += 1
      found = VBlank::IR::Guardrails::Checks::CrowdedSpriteRows.new.detect(program)
      refute_empty found, "seed #{seed} on #{console} loses pixels in a play, and the check reports nothing"
    end
    assert_operator lost, :>=, GAME_SEEDS / 8, "too few of the games lose pixels to try the check"
  end

  private def rows_anywhere(random, sides, counts)
    Array.new(random.rand(1..3)) do |i|
      picture = [any_picture(random, sides: sides), banded_picture(random)].sample(random: random)
      [picture, i, row_of_places(random, counts)]
    end
  end

  # A row of pictures a count by widths might get wrong (bands, or pieces over each other), and a
  # row of full blocks that just reaches it, the two filling a row of the screen by their widths.
  private def rows_that_meet(random, sides, row_holds)
    first = random.rand(2).zero? ? banded_picture(random) : overlapping_picture(random)
    width = first.pieces ? first.pieces.map { |dx, _, own| dx + Integer.sqrt(own.size) }.max : first.width
    height = first.pieces ? first.pieces.map { |_, dy, own| dy + Integer.sqrt(own.size) }.max : first.height
    block_wide = sides.sample(random: random)
    block_tall = sides.sample(random: random)
    block = Picture.new(width: block_wide, height: block_tall, lit: [[0...block_wide, 0...block_tall]], pieces: nil)
    count = random.rand(3..6)
    blocks = [((row_holds - (count * ((width + 7) / 8 * 8))) / block_wide) + random.rand(-1..0), 1].max
    top = 40 + random.rand((-block_tall - 6)..(height + 6))
    [[first, 0, Array.new(count) { |i| [(i * 37) % 200, 40] }],
     [block, 1, Array.new(blocks) { |i| [(i * 23) % 216, top] }]]
  end

  private def overlapping_picture(random)
    pieces = Array.new(random.rand(3..4)) { [random.rand(0..2) * 4, random.rand(0..4) * 4, Array.new(256, random.rand(1..2))] }
    Picture.new(width: 0, height: 0, lit: [], pieces: pieces)
  end

  private def row_of_places(random, counts)
    left = random.rand(-12..40)
    top = random.rand(-10..90)
    step = random.rand(5..20)
    Array.new(random.rand(counts)) { |i| [left + (i * step), top + [0, 0, 0, 3, 8].sample(random: random)] }
  end

  # A game whose block gives [picture, its number, the places of the sprites drawn with it] each.
  private def program_of(console, &groups)
    drawn = groups.call
    game = proc do
      screen :tiled
      drawn.each do |picture, number, places|
        name = :"picture#{number}"
        color = %i[red green blue][number % 3]
        if picture.pieces
          image name, colors: [:black, color, :white], pieces: picture.pieces
        else
          art = picture.art
          image(name, "#" => color, "." => :transparent) { art.join("\n") }
        end
        places.each_with_index { |at, i| sprite :"sprite#{number}_#{i}", image: name, at: at }
      end
      game_loop {}
    end
    compiled_game(options: VBlank::Cartridge::Options.new(console: console), &game).program
  end

  # A picture that draws a band of its rows, the kind the Super Nintendo's build can cut in two.
  private def banded_picture(random)
    width = [16, 24, 32].sample(random: random)
    height = [16, 24, 32].sample(random: random)
    first = random.rand(0...(height - 2))
    last = random.rand((first + 1)...height)
    Picture.new(width: width, height: height, lit: [[0...width, first..last]], pieces: nil)
  end

  # Blocks of pixels in a picture of any size, or pieces that can lie over each other.
  private def any_picture(random, sides: [8, 16, 24, 32])
    return pieced_picture(random) if random.rand(3).zero?

    width = sides.sample(random: random) - [0, 0, 3].sample(random: random)
    height = sides.sample(random: random) - [0, 0, 5].sample(random: random)
    lit = Array.new(random.rand(1..3)) do
      x = random.rand(0...width)
      y = random.rand(0...height)
      [x..random.rand(x...width), y..random.rand(y...height)]
    end
    Picture.new(width: width, height: height, lit: lit, pieces: nil)
  end

  private def pieced_picture(random)
    pieces = Array.new(random.rand(2..5)) do
      side = [8, 16].sample(random: random)
      [random.rand(0..3) * 4, random.rand(0..3) * 4, Array.new(side * side, random.rand(1..2))]
    end
    Picture.new(width: 0, height: 0, lit: [], pieces: pieces)
  end

  # Is the bound of +image+ at +at+ as large as what +places+ take, on every row and in every count?
  private def assert_not_below(image, places, at, which)
    screen = { screen_width: 256, screen_height: 224 }
    cut_rows = VBlank::Console.for(:snes).sprite_cut_lines(image)
    bound = SpriteLines.most_taken_by_line(image, *at, cut_rows: cut_rows, **screen)
    SpriteLines.taken_by_line(places, *at, **screen).each do |line, taken|
      most = bound.fetch(line) { flunk("#{which}: row #{line} holds #{taken.to_h}, and the bound has nothing there") }
      %i[pieces strips pixels].each do |unit|
        assert_operator most.count(unit), :>=, taken.count(unit), "#{which}: row #{line}, #{unit}"
      end
    end
  end
end
