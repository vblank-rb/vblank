# frozen_string_literal: true

require "test_helper"

# An option `image` does not know is refused, so that a mistyped one never draws a wrong picture in
# silence. Each way of giving a picture its pixels takes options of its own, so each has a test
# here: an option that one of them takes can be a mistake in another.
class TestImageUnknownOptions < Minitest::Test
  FIXTURE = VBlank.root.join("test/fixtures/import_2x2.png").to_s.freeze
  OWN = %i[transparent red blue].freeze
  PLACES = Array.new(64, 1).freeze

  private def build(&block)
    b = Builder.new
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  # The words of the refusal, which must name the picture and the mistyped option, and list an
  # option that this kind of picture takes.
  private def assert_refused(picture, mistyped, takes:, &)
    error = assert_raises(ArgumentError) { build(&) }

    [picture, mistyped, takes].each { |words| assert_includes error.message, words }
    error.message
  end

  # ---- each way of giving the pixels ----

  # The option for this is `transparent:`. A picture of the data pack's pixels does take
  # `see_through:`, so one list of every option there is would let it pass here.
  def test_a_picture_given_flat_data_refuses_an_option_of_another_kind_of_picture
    error = assert_raises(ArgumentError) do
      VBlank.build("REPRO", console: :gba, consoles: %i[gba], err: nil, out: nil) do
        screen :bitmap
        image :dot, width: 2, height: 1, data: [0x7C1F, 0x001F], see_through: true
        blit :dot, 10, 10
        halt
      end
    end

    assert_includes error.message, "image :dot"
    assert_includes error.message, "see_through:"
    assert_includes error.message, "transparent:"
  end

  def test_a_picture_given_rows_refuses_an_unknown_option
    assert_refused("image :dot", "transparant:", takes: "transparent:") do
      image :dot, data: [%i[red blue]], transparant: true
    end
  end

  def test_a_picture_from_a_file_refuses_an_unknown_option
    assert_refused("image :photo", "see_through:", takes: "transparent:") do
      image :photo, from: FIXTURE, width: 2, height: 2, see_through: true
    end
  end

  def test_art_drawn_in_text_refuses_an_unknown_option
    assert_refused("image :ship", "colours:", takes: "colors:") do
      image(:ship, "#" => :red, colours: OWN) { "##\n" }
    end
  end

  def test_a_picture_of_pieces_refuses_an_unknown_option
    assert_refused("image :frame", "sise:", takes: "size:") do
      image :frame, colors: OWN, pieces: [[0, 0, PLACES]], sise: [16, 16]
    end
  end

  def test_a_picture_lit_by_a_shading_refuses_an_unknown_option
    message = assert_refused("image :wall", "see_through:", takes: "places:") do
      screen :bitmap, tear_free: true
      shading :fade, colors: [0x7FFF, 0x0000], levels: [[1, 1], [0, 1]]
      image :wall, width: 8, height: 8, shading: :fade, places: PLACES, see_through: 0
    end

    refute_includes message, "colors:", "a picture lit by a shading is refused colors:, so it is not told it takes them"
  end

  def test_a_picture_given_places_refuses_an_unknown_option
    assert_refused("image :link", "transparent:", takes: "first_color_solid:") do
      image :link, width: 8, height: 8, colors: OWN, places: PLACES, transparent: true
    end
  end

  def test_a_picture_the_game_paints_refuses_an_unknown_option
    assert_refused("image :tag", "console_fromat:", takes: "console_format:") do
      screen :tiled
      image :tag, from: Array.new(32, 0, width: :byte), width: 8, height: 8, colors: OWN, console_fromat: true
    end
  end

  # ---- what is not a mistyped option ----

  # A character of the map is a String, so none is taken for an option, whatever it is.
  def test_art_drawn_in_text_takes_any_character_in_its_map
    program = build do
      screen :bitmap
      clear_screen :blue
      image :ship, "." => :transparent, "#" => :red, "s" => :green, ":" => :white, colors: %i[transparent red green white] do
        ".#s:\n"
      end
      blit :ship, 10, 10
      halt
    end
    screen = game_player.run(program).screen

    assert_equal %i[blue red green white].map { |color| Color.resolve(color) }, (10..13).map { |x| screen.pixel(x, 10) }
  end

  def test_an_option_given_as_nil_is_as_if_left_out
    program = build { image :dot, width: 1, height: 1, data: [:red], pieces: nil, size: nil, see_through: nil }

    assert(program.each.any? { |node| node.kind == :bitmap && node.name == :dot })
  end

  # ---- the option that gives the pixels, mistyped ----

  def test_a_picture_whose_pixels_are_given_by_a_mistyped_option_says_how_to_give_them
    assert_refused("image :photo", "frm:", takes: "from:") do
      image :photo, frm: FIXTURE, width: 2, height: 2
    end
  end

  # ---- border, which takes what image takes ----

  def test_a_border_refuses_an_unknown_option_in_its_own_name
    message = assert_refused("border", "see_through:", takes: "transparent:") do
      border width: 2, height: 1, data: %i[red blue], see_through: true
    end

    refute_includes message, "__border"
  end

  def test_a_border_drawn_in_text_refuses_an_unknown_option_in_its_own_name
    message = assert_refused("border", "colours:", takes: "colors:") do
      border("#" => :blue, colours: OWN) { "#\n" }
    end

    refute_includes message, "__border"
  end
end
