# frozen_string_literal: true

require "test_helper"

# `pixelate` on a PlayStation's painted screen. The PlayStation's graphics chip has no mosaic, so
# the build draws the picture in blocks itself, as the screen is shown: the picture the game paints
# stays whole. The run's player compares every pass's picture with the interpreter's.
class TestPixelateOnThePlayStation < Minitest::Test
  include VBlank::IR::Build

  # One size a pass, of each kind: each a different way a block falls on the screen's 320×240, past
  # both ends of the sizes there are too, which stop at that end.
  SIZES = [1, 2, 3, 5, 8, 16, 7, 1, 11, -3, 40, 13, 6, 9, 4, 1].freeze
  # Where the camera is put, one a pass, with a size of block each.
  MOVES = [[0, 0, 4], [12, 0, 4], [-12, 0, 5], [0, 9, 3], [0, -9, 16], [7, -5, 7], [-33, 21, 1],
           [0, 0, 1], [3, 4, 2], [319, 1, 6], [-319, -239, 8], [0, 0, 8], [1, 1, 16], [0, 0, 1],
           [1, 0, 2], [-1, 0, 2], [0, 1, 2], [0, -1, 2], [-40, 30, 2], [40, -30, 2], [0, 239, 3],
           [-319, -239, 2], [400, 300, 2], [0, 0, 2]].freeze

  private def game_of(&block)
    VBlank.game("PIXELPS1", consoles: [game_console], &block).program(console: game_console)
  end

  # A picture with nothing on a grid: dots of several colours, a block of colour here and there,
  # and dots in the last column and row, where the last blocks are cut short.
  private def picture
    proc do
      clear_screen :blue
      fill_rect 0, 0, 21, 13, :red
      fill_rect 101, 71, 39, 19, :green
      fill_rect screen_width - 17, screen_height - 11, 17, 11, :white
      repeat 80 do |i|
        pixel (i * 37) % screen_width, (i * 23) % screen_height, :yellow
        pixel (i * 29) % screen_width, (i * 3) % screen_height, :red
      end
      fill_rect screen_width - 1, 0, 1, screen_height, :yellow
      fill_rect 0, screen_height - 1, screen_width, 1, :green
    end
  end

  # A game that steps a size a pass, painting once before the loop, or each pass (+tear_free+).
  private def stepped_game(sizes:, tear_free:)
    paint = picture
    game_of do
      screen :bitmap, tear_free: tear_free
      size_of = table :sizes, sizes, width: :word
      instance_exec(&paint)
      pass = 0
      game_loop do
        instance_exec(&paint) if tear_free
        pixelate size_of[pass]
        pass += 1
        halt if pass >= sizes.length
      end
    end
  end

  private def assert_blocks_of(drawn, shown, size)
    wrong = (0...shown.height).to_a.product((0...shown.width).to_a).reject do |y, x|
      shown.pixel(x, y) == drawn.pixel(x - (x % size), y - (y % size))
    end

    assert_empty wrong.first(5), "#{wrong.size} pixels are not the colour at the corner of their #{size}x#{size} block"
  end

  def test_every_size_of_block_on_one_page_and_two
    [false, true].each do |tear_free|
      drawn = game_player.run(stepped_game(sizes: [1], tear_free: tear_free)).screen
      (1..SIZES.length).each do |passes|
        size = SIZES[passes - 1].clamp(1, 16)
        shown = game_player.run(stepped_game(sizes: SIZES.first(passes), tear_free: tear_free)).screen

        assert_blocks_of(drawn, shown, size)
      end
    end
  end

  # Each place the camera goes, the blocks stay fixed to the screen, over the picture moved and over
  # the black past its edges.
  private def moved_game(tear_free:, shake: false)
    moves = MOVES
    paint = picture
    game_of do
      screen :bitmap, tear_free: tear_free
      at_x = table :at_x, moves.map { |x, _, _| x }, width: :word
      at_y = table :at_y, moves.map { |_, y, _| y }, width: :word
      size_of = table :sizes, moves.map(&:last), width: :word
      instance_exec(&paint)
      pass = 0
      game_loop do
        instance_exec(&paint) if tear_free
        shake_screen intensity: 5, frames: 9 if shake && pass == 1
        camera at_x[pass], at_y[pass] unless shake && pass.between?(1, 9)
        pixelate size_of[pass]
        pass += 1
        halt if pass >= moves.length
      end
    end
  end

  def test_blocks_stay_on_the_screen_as_the_camera_moves
    [false, true].each { |tear_free| game_player.run(moved_game(tear_free: tear_free)) }
  end

  def test_blocks_with_a_screen_shake
    [false, true].each { |tear_free| game_player.run(moved_game(tear_free: tear_free, shake: true)) }
  end

  # A game whose camera never moves, shown while its picture is painted a pixel more each pass, and
  # back to the picture as drawn: what was painted while in blocks is still there, to the pixel.
  def test_the_picture_comes_back_as_painted
    [false, true].each do |tear_free|
      prog = game_of do
        screen :bitmap, tear_free: tear_free
        clear_screen :gray
        pass = 0
        game_loop do
          fill_rect pass * 7, 30, 4, 4, :red
          pixelate 16 if pass == 2
          pixelate 1 if pass == 8
          pass += 1
          halt if pass >= 10
        end
      end
      seen = game_player.run(prog)

      # The square of the seventh pass, on the page shown at the end with one page or two.
      assert_equal VBlank::Testing.shown(:red), seen.screen.pixel(43, 31), "tear_free: #{tear_free}"
    end
  end

  private def faded_game(tear_free:, camera:)
    paint = picture
    game_of do
      screen :bitmap, tear_free: tear_free
      instance_exec(&paint)
      pass = 0
      game_loop do
        instance_exec(&paint) if tear_free
        camera pass * 7 - 20, 13 - pass * 3 if camera
        pixelate 1 + (pass % 9)
        fade :white, pass * 9 if pass < 4
        fade :black, by: pass * 2 if pass.between?(4, 6)
        fade :white, back_by: pass if pass.between?(7, 8)
        tint :red, pass * 7 if pass >= 9
        pass += 1
        halt if pass >= 13
      end
    end
  end

  def test_blocks_of_a_faded_and_tinted_picture
    [false, true].product([false, true]).each do |tear_free, camera|
      game_player.run(faded_game(tear_free: tear_free, camera: camera))
    end
  end

  # Sprites over the picture are drawn on top of the blocks, as the interpreter shows them, and the
  # blocks move under them with the camera.
  def test_sprites_over_the_blocks
    paint = picture
    [false, true].product([false, true]).each do |tear_free, camera|
      prog = game_of do
        screen :bitmap, tear_free: tear_free
        instance_exec(&paint)
        image(:hero, "#" => :green, "o" => :white) { (["########", "#oooooo#"] * 4).join("\n") }
        hero = sprite :hero, at: [33, 41], over_picture: true
        other = sprite :hero, at: [301, 229], over_picture: true
        pass = 0
        game_loop do
          instance_exec(&paint) if tear_free
          hero.x += 3
          other.y -= 2
          camera pass * 3, -pass if camera
          pixelate pass % 7
          pass += 1
          halt if pass >= 14
        end
      end
      game_player.run(prog)
    end
  end

  # A timer's handler paints while the picture is shown in blocks: on a tear-free screen its
  # painting waits for the page the next pass draws.
  def test_a_timer_that_paints_while_in_blocks
    [false, true].each do |tear_free|
      prog = game_of do
        screen :bitmap, tear_free: tear_free
        at = 0
        pass = 0
        beat = timer :beat, per_second: 20
        beat.on_tick do
          fill_rect (at % 30) * 9, 100, 5, 7, :white
          at += 1
        end
        clear_screen :blue
        game_loop do
          clear_screen :blue if tear_free
          fill_rect pass, 3, 2, 2, :red
          pixelate 3 + (pass % 4)
          pass += 1
          halt if pass >= 40
        end
      end
      game_player.run(prog)
    end
  end

  # A frame ended in the middle of a pass shows the picture as it then is, in blocks.
  def test_a_wait_in_the_middle_of_a_pass
    [false, true].each do |tear_free|
      prog = game_of do
        screen :bitmap, tear_free: tear_free
        clear_screen :blue
        pass = 0
        game_loop do
          clear_screen :blue
          fill_rect pass * 5, 10, 9, 9, :red
          pixelate 6
          wait_vblank
          fill_rect pass * 5, 40, 9, 9, :white
          pixelate 4 if pass.odd?
          pass += 1
          halt if pass >= 8
        end
      end
      game_player.run(prog)
    end
  end

  # Scenes painting screens of one page and two, each in blocks: the size outlasts the screen it was
  # set on.
  def test_a_change_of_scene_and_of_pages_while_in_blocks
    prog = game_of do
      screen :bitmap
      mode = 0
      pass = 0
      scene(:one) do
        screen :bitmap
        clear_screen :blue
        fill_rect 11, 13, 50, 30, :red
      end
      scene(:two) do
        screen :bitmap, tear_free: true
        clear_screen :black
        fill_rect 101, 113, 50, 30, :green
      end
      pixelate 8
      game_loop do
        mode = (pass / 3) % 2
        case mode
        when 0 then call :one
        when 1 then call :two
        end
        pixelate 5 if pass == 7
        pass += 1
        halt if pass >= 12
      end
    end

    game_player.run(prog)
  end

  # A part of the picture kept and put back while the screen is in blocks is kept from the picture
  # as painted, not from the blocks.
  def test_save_region_reads_the_picture_as_painted
    prog = program(
      screen(:bitmap), clear_screen(:blue), fill_rect(13, 13, 11, 11, :red),
      backing_buffer(:under, width: 16, height: 16),
      pixelate(size: int(6)),
      save_region(:under, int(11), int(11)),
      fill_rect(11, 11, 16, 16, :green),
      restore_region(:under, int(11), int(11)),
      wait_vblank,
      halt
    )

    seen = game_player.run(prog)

    assert_equal VBlank::Testing.shown(:red), seen.screen.pixel(18, 18)
  end

  # The walk out to the biggest block and back.
  def test_the_walk_out_and_back_in
    paint = picture
    [false, true].each do |tear_free|
      prog = game_of do
        screen :bitmap, tear_free: tear_free
        instance_exec(&paint)
        pass = 0
        game_loop do
          instance_exec(&paint) if tear_free
          pixelate_out frames: 5 if pass == 1
          pixelate_in if pass == 9
          pass += 1
          halt if pass >= 18
        end
      end
      game_player.run(prog)
    end
  end

  # A place drawn before the screen is shown in blocks: the passes go on.
  def test_blocks_over_a_drawn_place
    prog = game_of do
      screen :bitmap, tear_free: true
      place(:wall) do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             color: :red
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      pass = 0
      game_loop do
        clear_screen :blue
        draw_place :wall, seen_by: eye
        pixelate 1 + (pass % 5)
        pass += 1
        halt if pass >= 8
      end
    end
    game_player.run(prog)
  end

  # A screen drawn from tiles is not made in blocks yet, and nor is a game that shows one beside a
  # painted screen.
  def test_a_screen_drawn_from_tiles_is_refused
    [proc { screen :tiled }, proc { screen :bitmap; screen :tiled }].each do |screens|
      prog = game_of do
        instance_exec(&screens)
        game_loop { pixelate 4 }
      end
      error = assert_raises(VBlank::IR::Backends::PS1::Lowering::NotMadeYet) do
        VBlank::IR::Backends::PS1.new.build(prog)
      end

      assert_match(/pixelate/, error.message)
    end
  end
end
