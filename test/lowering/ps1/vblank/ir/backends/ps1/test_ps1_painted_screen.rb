# frozen_string_literal: true

require "test_helper"

# What only the PlayStation's own program can show about a painted screen: where the picture is in
# its video RAM, read straight from the emulator (PS1::HeadlessRun), and that the checked run reads
# every pixel of it. What the verbs draw is in test/all, where this run plays them against the
# interpreter pixel for pixel.
class TestPS1PaintedScreen < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  BLUE = VBlank::Graphics::Color.resolve(:blue)
  RED = VBlank::Graphics::Color.resolve(:red)

  # The checked run compares the whole picture: the screen the interpreter plays is the PlayStation's,
  # its bottom right corner included. (The builder checks a written number against the Advance's
  # screen, so the corner is a number the game works out.)
  def test_the_checked_run_reads_the_whole_picture
    run = PS1::CheckedRun.new.run(program_of do
      right = 319
      bottom = 239
      game_loop do
        clear_screen :blue
        draw_rect_at right, bottom, 1, 1, :red
      end
    end, frames: 3)

    assert_equal [320, 240], [run.screen.width, run.screen.height]
    assert_equal 320 * 240, run.screen.shown.size
    assert_equal RED, run.screen.pixel(319, 239)
    assert_equal BLUE, run.screen.pixel(318, 239)
  end

  # A tear-free screen draws each pass into the page not shown, and the pages trade places at the frame
  # boundary: the console shows each pass's picture, which the check reads from the page the chip
  # displays (PS1::HeadlessRun#picture_of_pass), so pages that did not trade places are a difference.
  def test_a_tear_free_screen_shows_each_passes_picture
    run = PS1::CheckedRun.new.run(program_of do
      screen :bitmap, tear_free: true
      n = 0
      game_loop do
        n += 1
        clear_screen :blue
        draw_rect_at 0, 0, n, 4, :red
      end
    end, frames: 7)

    assert_equal RED, run.screen.pixel(6, 0)
    assert_equal BLUE, run.screen.pixel(7, 0)
  end

  # A black pixel of a picture is 0000h, the one colour the graphics chip leaves undrawn, so the picture's
  # colour table keeps it with its top bit set (TextureMemory, TEXEL_DRAWN): drawn black, not see-through.
  def test_a_black_pixel_of_a_picture_is_drawn_black
    run = PS1::CheckedRun.new.run(program_of do
      image :eye, "K" => :black, "W" => :white, "." => :transparent do
        "WK."
      end
      game_loop do
        clear_screen :red
        blit :eye, 10, 10
      end
    end, frames: 3)

    assert_equal [VBlank::Graphics::Color.resolve(:white), 0, RED], [10, 11, 12].map { |x| run.screen.pixel(x, 10) }
  end

  # A picture wider than one piece the graphics chip reads (PaintedArt::PIECE_WIDTH_TEXELS) is drawn as several,
  # each in its place, and cut at both edges of the screen as the interpreter cuts it.
  def test_a_picture_cut_into_pieces_lands_whole_and_clipped
    run = PS1::CheckedRun.new.run(program_of do
      image :band, data: Array.new(300 * 4) { |i| ((i * 37) & 0x7FFF) | 1 }, width: 300, height: 4
      x = -40
      game_loop do
        clear_screen :black
        blit :band, x, 10
        blit :band, 100, 237
        x += 7
      end
    end, frames: 12)

    assert_equal 1, run.screen.pixel(100, 237), "the band's first pixel, at the bottom edge"
  end

  # Eight pictures of 192 × 256 are more than video RAM holds beside the screen at a colour a pixel.
  # Kept as palette numbers (PS1::TextureMemory), 4 bits a pixel for the six of 16 colours and 8 for the
  # two of 200, they fit, and every pass draws its picture exactly: see-through pixels show the red
  # behind, and black ones are black.
  def test_more_pictures_than_fit_at_fifteen_bits_draw_exactly
    pictures = (0...8).map { |n| picture_of_colors(n, n < 6 ? 16 : 201) }
    run = PS1::CheckedRun.new.run(program_of do
      names = pictures.each_index.map { |n| :"picture#{n}" }
      names.zip(pictures) { |name, data| image name, data: data, width: 192, height: 256, transparent: true }
      shown = 0
      game_loop do
        clear_screen :red
        blit names, (shown * 13) - 20, -8, showing: shown
        shown += 1
      end
    end, frames: 8)

    refute run.screen.shown.all?(RED), "the last pass drew a picture"
  end

  # The pictures go beside the screen's pages in video RAM, and a game whose pictures do not fit there
  # even as palette numbers (these have thousands of colours, so they are kept a colour a pixel) is
  # refused in plain words.
  def test_pictures_too_big_for_video_ram_are_refused
    error = assert_raises(PS1::TextureMemory::Full) do
      PS1.new.build(program_of do
        8.times do |n|
          image :"big#{n}", data: Array.new(192 * 256) { |i| (i + n) | 1 }, width: 192, height: 256
        end
        game_loop { 8.times { |n| blit :"big#{n}", 0, 0 } }
      end)
    end

    assert_match(/video memory/, error.message)
    assert_match(/fewer colours/, error.message)
  end

  # A painted screen with a camera keeps the picture it shows in video RAM too, two screens of
  # it, past the maps of the game's scenes drawn from tiles. Maps that leave no room for it are
  # refused, never written past the edge of video RAM, where they would land on the screen.
  def test_a_camera_with_no_room_for_its_picture_is_refused
    { "one large map" => [64, 1], "three maps" => [32, 3] }.each do |maps, (cells, count)|
      error = assert_raises(VBlank::BuildError, maps) { PS1.new.build(camera_beside_maps(cells, count)) }

      assert_match(/video memory/, error.message, maps)
      assert_match(/camera/, error.message, maps)
    end
  end

  # A painted screen in blocks is shown from a copy of the picture too, in the same place. Pictures
  # that fit beside the screen alone, and leave no room for it, are refused.
  def test_blocks_with_no_room_for_their_picture_are_refused
    crowded = lambda do |pixelates|
      program_of do
        5.times do |n|
          image :"big#{n}", data: Array.new(192 * 256) { |i| (i + n) | 1 }, width: 192, height: 256
        end
        game_loop do
          5.times { |n| blit :"big#{n}", 0, 0 }
          pixelate 4 if pixelates
        end
      end
    end

    assert PS1.new.build(crowded.call(false))
    error = assert_raises(VBlank::BuildError) { PS1.new.build(crowded.call(true)) }

    assert_match(/video memory/, error.message)
    assert_match(/in blocks/, error.message)
  end

  # The one copy of the picture is kept for every reason the game has to show it from a copy, so a
  # refusal that asks for only one of them gone would free nothing: it asks for each.
  def test_a_refusal_for_the_picture_shown_asks_for_every_reason_for_it_to_go
    crowded = lambda do |extra|
      program_of do
        5.times do |n|
          image :"big#{n}", data: Array.new(192 * 256) { |i| (i + n) | 1 }, width: 192, height: 256
        end
        if extra == :sprites
          image(:hero, "#" => :green) { (["########"] * 8).join("\n") }
          sprite :hero, at: [10, 10], over_picture: true
        end
        game_loop do
          5.times { |n| blit :"big#{n}", 0, 0 }
          camera 1, 0 if extra == :camera
          pixelate 4
        end
      end
    end

    { camera: [/do not move the camera/, /do not pixelate/],
      sprites: [/do not put sprites over the picture/, /do not pixelate/] }.each do |extra, asked|
      error = assert_raises(VBlank::BuildError, extra.to_s) { PS1.new.build(crowded.call(extra)) }

      asked.each { |words| assert_match(words, error.message, extra.to_s) }
    end
  end

  def test_a_camera_with_room_beside_the_maps_is_built
    assert PS1.new.build(camera_beside_maps(32, 2))
  end

  # A game that fades its painted screen draws it by number and shows a copy in its colours
  # (PS1::PaintedNumbers). A game that stops shows the page it showed, copied again in the colours of the
  # fade it stopped under: on a tear-free screen that is the page before the stopping pass's, which the
  # stopping pass never trades for its own.
  def test_a_tear_free_screen_stopping_under_a_new_fade_shows_the_page_before_faded
    run = PS1::CheckedRun.new.run(program_of do
      screen :bitmap, tear_free: true
      n = 0
      game_loop do
        n += 1
        clear_screen :blue
        draw_rect_at 0, 0, n * 10, 10, :red
        if n == 4
          fade :black, 50
          draw_rect_at 0, 20, 10, 10, :white
          halt
        end
      end
    end, frames: 8)

    shown = (0..40).step(10).map { |x| run.screen.pixel(x, 0) }
    assert_equal [true, true, true, false, false], shown.map { |color| color != run.screen.pixel(0, 200) },
                 "the third pass's page, three blocks of red, under the fade"
    refute_equal RED, run.screen.pixel(0, 0), "faded"
  end

  # A picture and words drawn while a fade is in force are drawn in their own colours' numbers: only the
  # table the page is shown through is walked, never the tables the pictures are read through.
  def test_pictures_and_words_drawn_under_a_fade_show_their_colours_faded
    run = PS1::CheckedRun.new.run(program_of do
      image :eye, "K" => :black, "W" => :white, "R" => :red, "." => :transparent do
        "WKR.\nRWK."
      end
      n = 0
      game_loop do
        n += 1
        fade :black, n * 20
        clear_screen :blue
        blit :eye, 10 + n, 10
        draw_text "HI", 40, 40, :yellow
      end
    end, frames: 5)

    refute_equal BLUE, run.screen.pixel(0, 0), "the fade is in force"
  end

  # A faded screen of as many colours as there are numbers, 256 with black and the red behind, is shown
  # exactly: the copy reads only the low byte of each pixel (PS1::PaintedNumbers), so a number of 128 or
  # more is its own colour's, and every pass's picture is the interpreter's.
  def test_a_faded_screen_of_as_many_colours_as_there_are_numbers_is_shown_exactly
    picture = picture_of_colors(1, 256)
    run = PS1::CheckedRun.new.run(program_of do
      image :many, data: picture, width: 192, height: 256, transparent: true
      n = 0
      game_loop do
        n += 1
        fade :black, n * 20
        clear_screen :red
        blit :many, 40 + n, -8
      end
    end, frames: 5)

    refute_equal RED, run.screen.pixel(0, 0), "the fade is in force"
  end

  # The numbers a painted screen is drawn in are MOST_COLORS, so a game that fades a screen it draws in more
  # colours is refused in plain words, as not made yet.
  def test_a_faded_screen_of_more_colours_than_there_are_numbers_is_refused
    error = assert_raises(VBlank::IR::Backends::NotMadeYet) do
      PS1.new.build(program_of do
        image :many, data: Array.new(16 * 17) { |i| (i * 97) | 1 }, width: 16, height: 17
        game_loop do
          blit :many, 0, 0
          fade :black, 50
        end
      end)
    end

    assert_match(/more than 256 colours/, error.message)
  end

  private

  # A 192 × 256 picture of +count+ colours, the see-through one and black among them, each pixel's colour
  # moving on from its neighbour's so a texel read from the wrong place shows.
  def picture_of_colors(number, count)
    colors = [:transparent, 0, *(2...count).map { |k| (((number * 997) + (k * 1237)) & 0x7FFF) | 1 }]
    Array.new(192 * 256) { |at| colors[((at % 192 * 7) + (at / 192 * 13) + number) % count] }
  end

  # A painted scene that moves the camera, and a scene of +count+ backgrounds of +cells+ cells
  # each way.
  def camera_beside_maps(cells, count)
    program_of do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      mode = 0
      scene :title do
        screen :bitmap
        camera mode, 0
      end
      scene :field do
        screen :tiled
        count.times { |n| background :"field#{n}", tiles: :ground, map: ["#" * cells] * cells }
      end
      game_loop do
        mode = 0 if pressed(:a) # a write, so that mode is a number the game keeps
        case mode
        when 0 then call :title
        when 1 then call :field
        end
      end
    end
  end

  def program_of(&game)
    builder = Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program.copy.tap { |program| program.console = :ps1 }
  end
end
