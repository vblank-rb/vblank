# frozen_string_literal: true

require "test_helper"

# A screen drawn from tiles keeps its planes in whole texture pages of video memory, in a grid two
# across and two down, and planes of different sizes can leave one of those pages taken and unused.
# A game with more pictures than fit beside the planes is given that page for the rest.
#
# Each game here has more pictures than fit beside its planes, enough to fill the unused page whole,
# so anything written into it shows as a wrong picture, and a plane read from it shows as a wrong
# background. The planes go past all their edges, with cells changed and maps switched, and the
# whole picture is held to the interpreter's on every pass (PS1::CheckedRun).
class TestPS1PlaneGapPictures < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # Eight pictures of 128 × 128, each of 1024 colours, so each is kept at a colour to a place: a
  # quarter of a texture page across and half one down. Four fit beside the planes and four fill a
  # page.
  SIDE = 128
  PICTURES = Ractor.make_shareable(Array.new(8) do |number|
    Array.new(SIDE) { |y| Array.new(SIDE) { |x| VBlank::Graphics::Color.rgb8((x % 32) * 8, (y % 32) * 8, number * 32) } }
  end)

  # A tile of 64 colours, a letter to a pixel: more than a colour table of 16 holds, so a background
  # of it takes two texels a halfword.
  LETTERS = Ractor.make_shareable([*"A".."Z", *"a".."z", *"0".."9", "+", "="])
  SHADES = Ractor.make_shareable(LETTERS.each_with_index.to_h do |letter, at|
    [letter, VBlank::Graphics::Color.rgb(at % 8 * 3, at / 8 * 3, 24)]
  end)
  SHADED = Ractor.make_shareable(LETTERS.each_slice(8).map(&:join).join("\n"))

  # A map +across+ by +down+ cells with no two rows or columns alike near each other, so a plane
  # scrolled or filled wrong shows.
  def self.map(across, down, keys) = Array.new(down) { |row| Array.new(across) { |column| keys[((column * 7) + (row * 3) + (row / 5)) % keys.length] }.join }

  def self.art(game)
    test = self
    game.instance_eval do
      image(:r, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:g, "#" => :green, "." => :transparent) { (["###....."] * 3 + ["########"] * 5).join("\n") }
      image(:w, "#" => :white, "." => :blue) { (["####...."] * 4 + ["#" * 8] * 4).join("\n") }
      image(:shade, test::SHADES) { test::SHADED }
      tiles :flat, "r" => :r, "g" => :g, "w" => :w
      tiles :rich, "s" => :shade, "r" => :r, "w" => :w
    end
  end

  # The pictures as sprites, two on the screen at a time, a pair a pass.
  def self.pictures(game)
    test = self
    test::PICTURES.each_with_index.map do |rows, number|
      game.image :"big#{number}", data: rows
      game.sprite :"big#{number}_sprite", at: [-200, 0], image: :"big#{number}"
    end
  end

  # A board of 64 × 64 cells at two texels a halfword and a sky of 64 × 32 at four: the page under
  # the sky's is taken and unused. Both go past every edge, with the corner cells changed.
  def test_a_board_and_a_sky_leave_a_page_that_holds_pictures
    test = self.class
    game = VBlank.game("BOARD AND SKY", consoles: %i[ps1]) do
      screen :tiled
      test.art(self)
      sky = background :sky, tiles: :flat, map: test.map(64, 32, "rg w")
      board = background :board, tiles: :rich, map: test.map(64, 64, "s  r   w ")
      big = test.pictures(self)
      passes = 0
      game_loop do
        passes += 1
        board.scroll_by 24, 19
        sky.scroll_by(-21, -13)
        board.set_tile 63, 63, "w"
        board.set_tile 0, 0, "r"
        board.set_tile passes % 64, 33, "s"
        sky.set_tile 63, 31, "g"
        sky.set_tile passes % 64, 31, "w"
        turn = (passes / 2) % 4
        big.each_with_index do |picture, number|
          picture.x = number / 2 == turn ? 8 + ((number % 2) * 176) : -200
          picture.y = (number % 2) * 100
        end
      end
    end

    assert_checked_passes(game, 30)
  end

  # Three backgrounds of a page each: the fourth page is unused. The middle one switches between
  # two maps.
  def test_three_backgrounds_leave_a_page_that_holds_pictures
    test = self.class
    game = VBlank.game("THREE DEEP", consoles: %i[ps1]) do
      screen :tiled
      test.art(self)
      far = background :far, tiles: :flat, map: test.map(32, 32, "g ")
      middle = background :middle, tiles: :flat, map: { one: test.map(32, 32, "r   "), two: test.map(32, 32, " w  ") }
      near = background :near, tiles: :flat, map: test.map(32, 32, "  w     ")
      big = test.pictures(self)
      passes = 0
      game_loop do
        passes += 1
        far.scroll_by 17, 9
        middle.scroll_by(-23, 18)
        near.scroll_by 11, -29
        middle.show_map((passes / 7) % 2)
        near.set_tile 31, 31, "r"
        far.set_tile passes % 32, 0, "w"
        turn = (passes / 2) % 4
        big.each_with_index do |picture, number|
          picture.x = number / 2 == turn ? 8 + ((number % 2) * 176) : -200
          picture.y = (number % 2) * 100
        end
      end
    end

    assert_checked_passes(game, 30)
  end

  # A map bigger than a plane is brought in a strip at a time, onto a plane two pages across and one
  # down. With a background of 64 × 64 beside it, one page is left unused.
  def test_a_big_map_bringing_in_strips_leaves_a_page_that_holds_pictures
    test = self.class
    game = VBlank.game("STRIPS", consoles: %i[ps1]) do
      screen :tiled
      test.art(self)
      board = background :board, tiles: :flat, map: test.map(64, 64, "g   ")
      world = background :world, tiles: :flat, map: test.map(100, 90, "r w     ")
      big = test.pictures(self)
      passes = 0
      x = 0
      y = 0
      game_loop do
        passes += 1
        x += passes < 16 ? 37 : -29
        y += passes < 16 ? 31 : -23
        world.scroll_to x, y
        world.set_tile((x / 8) + 1, (y / 8) + 1, "w")
        world.set_tile((x / 8) + 39, (y / 8) + 29, "r")
        board.scroll_by(-19, 27)
        board.set_tile 63, passes % 64, "w"
        turn = (passes / 2) % 4
        big.each_with_index do |picture, number|
          picture.x = number / 2 == turn ? 8 + ((number % 2) * 176) : -200
          picture.y = (number % 2) * 100
        end
      end
    end

    assert_checked_passes(game, 30)
  end

  # Two scenes with backgrounds of different sizes on the same planes: the game goes to the second
  # and back, so each plane holds a small map over what a big one left.
  def test_scenes_with_different_planes_keep_the_pictures_in_the_unused_page
    test = self.class
    game = VBlank.game("TWO PLACES", consoles: %i[ps1]) do
      screen :tiled
      test.art(self)
      big = test.pictures(self)
      scene :wide do
        sky = background :wide_sky, tiles: :flat, map: test.map(64, 32, "g w ")
        floor = background :floor, tiles: :rich, map: test.map(64, 64, "s r ")
        sky.scroll_by 41, 7
        floor.scroll_by 33, 29
        floor.set_tile 63, 63, "w"
      end
      scene :small do
        hills = background :hills, tiles: :flat, map: test.map(32, 32, "r   ")
        ground = background :ground, tiles: :flat, map: test.map(32, 32, "w g  ")
        hills.scroll_by(-27, 17)
        ground.scroll_by 13, -31
        ground.set_tile 31, 31, "r"
      end
      passes = 0
      place = :wide
      game_loop do
        passes += 1
        place = passes % 20 < 10 ? :wide : :small
        case place
        when :wide then call :wide
        when :small then call :small
        end
        turn = (passes / 2) % 4
        big.each_with_index do |picture, number|
          picture.x = number / 2 == turn ? 8 + ((number % 2) * 176) : -200
          picture.y = (number % 2) * 100
        end
      end
    end

    assert_checked_passes(game, 45)
  end

  # A square two wholes to each side, facing the viewer.
  SQUARE = Ractor.make_shareable([[-1.0, 1.0, 0.0], [1.0, 1.0, 0.0], [1.0, -1.0, 0.0], [-1.0, -1.0, 0.0]])

  # Sixteen faces' pictures of 64 x 64, each of more colours than a table holds.
  FACE_PICTURES = Ractor.make_shareable(Array.new(16) { |n| Array.new(64 * 64) { |k| (k + (n * 401)) & 0x7FFF } })

  # A face's picture keeps a copy of its first column and row past its far edges, so no dot shows
  # along a face. The copies take room, and a build that cannot place them leaves them out. A scene
  # of faces and a scene of tiles: beside the planes there is room for these pictures without the
  # copies, and with them only using the unused page too.
  def test_face_pictures_keep_their_edge_copies_with_the_unused_page
    test = self.class
    corners = [[0, 0], [64, 0], [64, 64], [0, 64]]
    faces = Array.new(FACE_PICTURES.length) { |n| { points: [0, 1, 2, 3], picture: :"face#{n}", on_picture: corners } }
    game = VBlank.game("FACES AND TILES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      test.art(self)
      test::FACE_PICTURES.each_with_index { |data, n| image :"face#{n}", width: 64, height: 64, data: data }
      place :crowd, points: test::SQUARE, faces: faces
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      scene :room do
        screen :bitmap, tear_free: true
        clear_screen :black
        draw_place :crowd, seen_by: eye
      end
      scene :outside do
        screen :tiled
        sky = background :sky, tiles: :flat, map: test.map(64, 32, "rg w")
        board = background :board, tiles: :flat, map: test.map(64, 64, "g  r")
        sky.scroll_by 5, 3
        board.scroll_by(-7, 2)
      end
      passes = 0
      place_shown = :room
      game_loop do
        passes += 1
        place_shown = passes % 8 < 4 ? :room : :outside
        case place_shown
        when :room then call :room
        when :outside then call :outside
        end
      end
    end

    assert PS1.new.build(game.program(console: :ps1)).built.picture_borders
    assert_checked_passes(game, 16)
  end

  private def assert_checked_passes(game, passes)
    run = PS1::CheckedRun.new.run(game.program(console: :ps1), frames: passes + 4)

    assert_operator run[:passes], :>=, passes / 2
  end
end
