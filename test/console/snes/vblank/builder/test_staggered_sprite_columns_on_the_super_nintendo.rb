# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# The Super Nintendo draws 34 slivers of 8 pixels on a line of the screen, a see-through one like
# any other, and leaves the rest out. So where a picture's lit rows do not fill whole rows of
# pieces, the build cuts its left side from the last lit row up and its right side from the first
# lit row down. Only the lit rows then carry every sliver, and two rows of pictures close together
# lose nothing.
class TestStaggeredSpriteColumnsOnTheSuperNintendo < Minitest::Test
  include CompiledProgram

  RED = Color.resolve(:red)
  GREEN = Color.resolve(:green)
  BLUE = Color.resolve(:blue)

  private def program(&block)
    compiled_program(options: VBlank::Cartridge::Options.new(console: :snes), &block)
  end

  # Pictures that hold a left side alike, and differ in where their right side ends, would cut their
  # left sides apart at different rows, which no tiles share. Where that runs the console out of
  # sprite tiles, the game is built with every picture on the grid's cut, as it fit before.
  def test_a_game_out_of_sprite_tiles_with_sides_cut_apart_is_built_on_the_grid
    arts = (0...100).to_h { |i| [:"frame#{i}", frame_of(left: i % 25, right: i, bottom: 20 + (i / 25))] }
    game = program do
      screen :tiled
      arts.each { |name, data| image name, width: 32, height: 24, data: data, colors: %i[transparent red] }
      arts.each_key { |name| sprite name, at: [0, 230] }
      game_loop {}
    end
    built = VBlank::IR::Backends::SpriteLines.pieces_built(game)

    assert_equal [[16, 8, 16, 16], [0, 8, 16, 16]], built.fetch([:frame0, nil])
  end

  # An oval +wide+ across, lit on rows +first+ to +last+ of a picture +tall+.
  private def oval(wide, tall, first, last)
    middle = (first + last + 1) / 2.0
    (0...tall).map do |y|
      (0...wide).map do |x|
        across = (x + 0.5 - (wide / 2.0)) / (wide / 2.0)
        down = (y + 0.5 - middle) / ((last - first + 1) / 2.0)
        (across * across) + (down * down) <= 1 ? "#" : "."
      end.join
    end
  end

  # A picture of 32×24 whose left half is the same for every picture of one +left+, drawn on rows 10
  # to 20, and whose right half, unlike every other, is drawn from row 10 to +bottom+.
  private def frame_of(left:, right:, bottom:)
    (0...24).flat_map do |y|
      (0...32).map do |x|
        side = x < 16 ? left : right
        rows = x < 16 ? 10..20 : 10..bottom
        coded = [12, 18].include?(y) && x % 16 != 0 && side[(x % 16) - 1] == 1
        rows.cover?(y) && (x % 8 == 0 || coded) ? :red : :transparent
      end
    end
  end

  # Where each sprite's lit pixels do not show in +color+, or its unlit ones do, on a screen where
  # no two sprites' pictures share a pixel.
  private def wrong_pixels(screen, sprites)
    sprites.flat_map do |art, at_x, at_y, color|
      art.each_with_index.flat_map do |row, y|
        row.each_char.with_index.filter_map do |dot, x|
          screen_x = at_x + x
          screen_y = at_y + y
          next unless screen_x.between?(0, 255) && screen_y.between?(0, 223)

          shown = screen.pixel(screen_x, screen_y)
          [screen_x, screen_y] unless dot == "#" ? shown == color : shown != color
        end
      end
    end
  end

  # Five pieces of 32×24 lit on rows 9 to 20 in a row, and five more 13 lines lower. Cut on the
  # grid, each takes four slivers on rows 8 to 23, so the lines both rows' boxes cover would hold
  # forty.
  def test_two_close_rows_of_pictures_lose_no_slivers
    art = oval(32, 24, 9, 20)
    rows = art.join("\n")
    game = program do
      screen :tiled
      image(:upper, "#" => :red, "." => :transparent) { rows }
      image(:lower, "#" => :green, "." => :transparent) { rows }
      5.times { |i| sprite :upper, at: [4 + (i * 49), 60] }
      5.times { |i| sprite :lower, at: [4 + (i * 49), 73] }
      game_loop {}
    end
    screen = game_player.run(game, frames: 3).screen
    placed = (0...5).flat_map { |i| [[art, 4 + (i * 49), 60, RED], [art, 4 + (i * 49), 73, GREEN]] }

    assert_empty wrong_pixels(screen, placed)
  end

  # What the cut costs, held so that a rule which mends it is seen. A man lit on rows 10 to 22 has
  # his right side cut from row 10, two lines below his box, and on those lines the six men add a
  # sliver each to the thirty of the ten full blocks under them. The console draws thirty-four, so
  # two are lost from the blocks, which are declared last and so stand in front. Cut on the grid,
  # nothing is lost here. These sprites never hide or move, so the build stops on the two rows
  # unless the screen allows them.
  def test_a_full_row_just_under_a_cut_row_loses_slivers
    man = oval(24, 24, 10, 22).join("\n")
    block = Array.new(24, "#" * 24)
    rows = block.join("\n")
    game = program do
      screen :tiled, allow_crowded_rows: true
      image(:block, "#" => :green, "." => :transparent) { rows }
      image(:man, "#" => :red, "." => :transparent) { man }
      6.times { |i| sprite :man, at: [i * 24, 40] }
      10.times { |i| sprite :block, at: [i * 24, 64] }
      game_loop {}
    end
    screen = game_player.run(game, frames: 3).screen
    lost = wrong_pixels(screen, (0...10).map { |i| [block, i * 24, 64, GREEN] })

    assert_equal({ 64 => 16, 65 => 16 }, lost.map(&:last).tally)
  end

  # Shapes of many sizes cut every way the two sides can be, turned both ways, recoloured, at each
  # edge of the screen and above and past it: every pixel where the picture has it.
  def test_a_picture_cut_apart_draws_the_pixels_it_had
    ring = (0...24).map { |y| (0...24).map { |x| [x - 11.5, y - 13].map(&:abs).max.between?(5, 9) ? "#" : "." }.join }
    corner = ["#" + ("." * 23)] + Array.new(23, "." * 24)
    ell = (0...24).map { |y| (0...24).map { |x| x < 6 || y.between?(16, 21) ? "#" : "." }.join }
    speckled = Random.new(5)
    block = (0...24).map { |y| (0...40).map { y.between?(3, 17) && speckled.rand < 0.8 ? "#" : "." }.join }
    shapes = { man: oval(24, 24, 10, 22), king: oval(24, 24, 2, 22), wide: oval(32, 24, 1, 12),
               tall: oval(24, 32, 13, 30), flat: oval(24, 16, 3, 9), ring: ring, corner: corner,
               ell: ell, block: block }
    pictures = shapes.transform_values { |art| art.join("\n") }
    listed = shapes[:king].join.each_char.map { |dot| dot == "#" ? :red : :transparent }
    game = program do
      screen :tiled
      pictures.each { |name, rows| image(name, "#" => :red, "." => :transparent) { rows } }
      image :listed, width: 24, height: 24, data: listed, colors: %i[transparent red]
      colors :cold, %i[transparent blue]
      sprite :man, at: [20, 20]
      sprite :king, at: [70, 20]
      sprite :wide, at: [120, 20]
      sprite :tall, at: [170, 20]
      sprite :flat, at: [220, 20]
      sprite :ring, at: [20, 70]
      sprite :corner, at: [70, 70]
      sprite :ell, at: [120, 70]
      sprite :block, at: [170, 70]
      sprite(:listed, at: [220, 70]).draw_with :cold
      sprite mirror(:man), at: [20, 120]
      sprite upside_down(:king), at: [70, 120]
      sprite mirror(upside_down(:wide)), at: [120, 120]
      sprite mirror(:block), at: [170, 120]
      sprite :king, at: [-13, 40]
      sprite :king, at: [100, -9]
      sprite :tall, at: [243, 100]
      sprite :man, at: [200, 213]
      sprite :king, at: [45, -1]
      game_loop {}
    end
    screen = game_player.run(game, frames: 3).screen

    mirrored = ->(art) { art.map(&:reverse) }
    placed = [[:man, 20, 20], [:king, 70, 20], [:wide, 120, 20], [:tall, 170, 20], [:flat, 220, 20],
              [:ring, 20, 70], [:corner, 70, 70], [:ell, 120, 70], [:block, 170, 70],
              [:king, -13, 40], [:king, 100, -9], [:tall, 243, 100], [:man, 200, 213], [:king, 45, -1]]
             .map { |name, x, y| [shapes[name], x, y, RED] }
    placed += [[shapes[:king], 220, 70, BLUE], [mirrored.call(shapes[:man]), 20, 120, RED], [shapes[:king].reverse, 70, 120, RED],
               [mirrored.call(shapes[:wide].reverse), 120, 120, RED], [mirrored.call(shapes[:block]), 170, 120, RED]]

    assert_empty wrong_pixels(screen, placed)
  end
end
