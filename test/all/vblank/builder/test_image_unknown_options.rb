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
    message = assert_refused("image :photo", "frm:", takes: "from:") do
      image :photo, frm: FIXTURE, width: 2, height: 2
    end

    assert message.end_with?("or draw the picture in text."), message
    refute_includes message, "picture given data:"
  end

  # size: is right for a picture of pieces, so the author is not told to rename or remove it.
  def test_a_mistyped_pieces_does_not_name_the_size_beside_it
    message = assert_refused("image :frame", "pices:", takes: "pieces:") do
      image :frame, colors: OWN, pices: [[0, 0, PLACES]], size: [16, 16]
    end

    refute_includes message, "size:"
  end

  def test_a_picture_given_places_with_a_mistyped_shading_hears_of_shading
    message = assert_refused("image :wall", "shadng:", takes: "shading:") do
      image :wall, width: 8, height: 8, colors: OWN, shadng: :fade, places: PLACES
    end

    assert_includes message, "give shading: instead of colors:"
  end

  # ---- a String is a character of art drawn in text, and no option of any other picture ----

  def test_an_option_written_as_a_string_is_refused
    message = assert_refused("image :dot", '"see_through"', takes: "transparent:") do
      image :dot, width: 2, height: 1, data: %i[red blue], "see_through" => true
    end

    assert_includes message, "only for the characters of a picture drawn in text"
  end

  def test_an_option_of_the_picture_written_as_a_string_is_told_to_write_it_with_a_colon
    assert_refused("image :dot", '"transparent"', takes: 'write transparent: and not "transparent"') do
      image :dot, width: 2, height: 1, data: %i[red blue], "transparent" => true
    end
  end

  # ---- an option that changes nothing ----

  private def assert_drawn(name, &)
    program = build(&)

    assert(program.each.any? { |node| node.kind == :bitmap && node.name == name }, "image :#{name} was not made")
  end

  def test_false_is_as_if_left_out_where_false_is_what_leaving_it_out_means
    assert_drawn(:dot) { image :dot, width: 1, height: 1, data: [:red], first_color_solid: false, console_format: false }
    assert_drawn(:link) { image :link, width: 8, height: 8, colors: OWN, places: PLACES, transparent: false }
    assert_drawn(:ship) { image(:ship, "#" => :red, transparent: false) { "#\n" } }
  end

  def test_an_option_whose_default_is_not_false_is_still_refused_when_false
    assert_refused("image :dot", "see_through:", takes: "transparent:") do
      image :dot, width: 1, height: 1, data: [:red], see_through: false
    end
  end

  # The options that pick how a picture is made count no more than the others.
  def test_nil_is_as_if_left_out_for_the_options_that_pick_the_kind_of_picture
    assert_drawn(:link) { image :link, width: 8, height: 8, colors: OWN, places: PLACES, shading: nil }
    assert_drawn(:dot) { image :dot, width: 1, height: 1, data: [:red], frame: nil, tiles_from: nil }
  end

  # ---- border, which takes what image takes ----

  def test_a_border_refuses_an_unknown_option_in_its_own_name
    message = assert_refused("border", "see_through:", takes: "transparent:") do
      border width: 2, height: 1, data: %i[red blue], see_through: true
    end

    refute_includes message, "__border"
  end

  def test_a_border_with_a_mistyped_source_of_pixels_is_told_in_its_own_name
    message = assert_refused("border", "frm:", takes: "from:") do
      border frm: FIXTURE, width: 2, height: 2
    end

    assert message.start_with?("border was given frm:."), message
    assert message.end_with?("or draw the picture in text."), message
  end

  def test_a_border_drawn_in_text_refuses_an_unknown_option_in_its_own_name
    message = assert_refused("border", "colours:", takes: "colors:") do
      border("#" => :blue, colours: OWN) { "#\n" }
    end

    refute_includes message, "__border"
  end

  # ---- a picture from the data pack or a set of tiles, with its source left out or mistyped ----

  private def refusal(&)
    assert_raises(ArgumentError) { build(&) }.message
  end

  def test_a_frame_from_the_pack_left_as_nil_is_asked_for_frame
    message = refusal { image :pose, frame: nil, tiles: :any, origin: [8, 8], colors: :hero }

    assert_includes message, "It has no frame:"
    assert_includes message, "frame: pack[:frames].frame(0, layout: FRAME)"
    refute_includes message, "does not take"
  end

  def test_a_mistyped_frame_does_not_blame_tiles_or_origin
    message = refusal { image :pose, frme: 1, tiles: :any, origin: [8, 8], colors: :hero }

    assert_includes message, "was given frme:. A frame from the data pack"
  end

  def test_pieces_of_tiles_with_the_set_left_as_nil_are_asked_for_tiles_from
    message = refusal { image :spin, tiles_from: nil, pieces: [[0, 0, 0]] }

    assert_includes message, "has no tiles_from:"
    assert_includes message, "tiles_from: :ball_tiles, pieces: [[0, 0, 0]]"
  end

  def test_a_mistyped_tiles_from_is_told_of_tiles_from
    assert_refused("image :spin", "tiles_form:", takes: "tiles_from:") do
      image :spin, tiles_form: :ball, pieces: [[0, 0, 0]]
    end
  end

  def test_a_frame_for_a_set_of_tiles_with_no_set_is_told_of_tiles_from
    message = refusal { image :spin, frame: 1, first_tile: 0x40, origin: [8, 16] }

    assert_includes message, "was given first_tile:, origin:. Nothing gives the picture its pixels."
    assert_includes message, "tiles_from:"
  end

  def test_tiles_from_left_as_nil_with_a_frame_names_the_set
    message = refusal { image :spin, tiles_from: nil, frame: 1, first_tile: 0x40, origin: [8, 16] }

    assert_includes message, "has no tiles_from:"
  end

  # A border cannot be a pose of a set, so nothing it is told names one.
  def test_a_border_is_never_told_to_use_tiles_from
    [{ pieces: [[0, 0, 0]] }, { first_tile: 3 }, { tiles_fom: :ball }, { tiles_form: :ball, pieces: [[0, 0, 0]] },
     { frame: 1, first_tile: 3, origin: [8, 16] }, { tiles_from: nil }, { tiles_from: nil, pieces: [[0, 0, 0]] }].each do |options|
      message = refusal { border options }

      refute_includes message.sub(/was given [^.]*\./, ""), "tiles_from", options.inspect
    end
  end

  # What `image` would guess from a likeness or a number's kind is left to the options themselves.
  def test_tiles_that_no_option_names_the_set_of_are_told_every_way_to_give_pixels
    message = refusal { image :spin, tiles_fom: :ball }

    assert_includes message, "was given tiles_fom:. Nothing gives the picture its pixels."
  end

  def test_a_mistyped_places_beside_a_pixel_pictures_option_names_both
    message = refusal { image :art, width: 2, height: 1, colors: OWN, placs: [0, 1], see_through: 3 }

    assert_includes message, "was given placs:, see_through:."
    assert message.end_with?("or draw the picture in text."), message
  end

  # ---- the ways to give pixels ----

  def test_a_picture_with_no_pixels_at_all_is_told_every_way_to_give_them
    [{}, { width: 1, height: 1 }, { width: 1, height: 1, data: nil }].each do |options|
      message = refusal { image :dot, options }

      assert_equal "image :dot has no pixels. To give them, use data:, from:, places:, pieces:, tiles_from: or " \
                   "frame:, or draw the picture in text.", message, options.inspect
    end
  end

  def test_a_border_with_no_pixels_is_told_only_ways_a_border_has
    message = refusal { border width: 1, height: 1 }

    assert_equal "border has no pixels. To give them, use data:, from:, places:, pieces: or frame:, or draw " \
                 "the picture in text.", message
  end

  def test_false_for_an_option_that_gives_the_pixels_is_refused
    %i[data from places pieces shading tiles_from frame].each do |option|
      message = refusal { image :dot, width: 1, height: 1, option => false }

      assert_includes message, "was given #{option}: false.", option.to_s
    end
  end

  def test_from_beside_data_says_to_remove_one
    [{ from: FIXTURE }, { from: [0] * 64 }].each do |source|
      message = refusal { image :dot, source.merge(width: 8, height: 8, data: %i[red]) }

      assert_includes message, "was given both from: and data:", source.inspect
      assert_includes message, "remove one of the two"
    end
  end

  # ---- a String that names an option ----

  def test_a_string_for_the_option_that_gives_the_pixels_is_told_the_colon
    size = { width: 1, height: 1 }
    { "data" => %i[red], "from" => FIXTURE }.each do |key, value|
      message = refusal { image :dot, size.merge(key => value) }

      assert_includes message, "write #{key}: and not #{key.inspect}", key
    end
  end

  def test_a_string_for_shading_beside_places_is_told_the_colon
    message = refusal { image :wall, width: 8, height: 8, colors: OWN, places: PLACES, "shading" => :fade }

    assert_includes message, 'write shading: and not "shading"'
  end

  # With the colon, the option would only be refused again beside the one already there.
  def test_a_string_for_pixels_already_given_is_told_to_remove_it
    [["from", { data: %i[red], width: 1, height: 1 }],
     ["data", { width: 8, height: 8, colors: OWN, places: PLACES }],
     ["data", { from: FIXTURE, width: 2, height: 2 }],
     ["places", { data: %i[red], width: 1, height: 1 }],
     ["data", { data: %i[red], width: 1, height: 1 }]].each do |key, options|
      message = refusal { image :dot, options.merge(key => FIXTURE) }

      assert message.end_with?("To fix this, remove #{key.inspect}."), "#{key}: #{message}"
    end
  end

  def test_a_border_takes_the_same_string_advice
    message = refusal { border({ "data" => %i[red], width: 1, height: 1 }) }

    assert_equal 'border was given "data". To fix this, write data: and not "data".', message
  end

  def test_shading_is_named_only_beside_a_slip_of_it
    message = refusal { image :wall, width: 8, height: 8, colors: OWN, places: PLACES, widthx: 8 }

    refute_includes message, "shading:"
  end

  def test_a_string_of_more_than_one_character_is_no_character_of_art
    assert_refused("image :ship", '"##"', takes: "colors:") do
      image(:ship, "#" => :red, "##" => :blue) { "##\n" }
    end
  end

  # ---- border ----

  def test_a_border_from_an_array_or_a_set_of_tiles_is_refused_in_plain_words
    painted = refusal { border from: [0] * 64, width: 8, height: 8, colors: OWN }
    posed = refusal { border tiles_from: :ball, pieces: [[0, 0, 0]] }

    assert_includes painted, "border was given from: an Array"
    assert_includes posed, "border was given tiles_from:"
  end

  def test_an_error_from_further_in_says_border
    message = refusal { border width: 2, height: 1, colors: OWN, places: [0, 1], first_color_solid: 3 }

    assert_includes message, "border was given first_color_solid: 3"
    refute_includes message, "__border"
  end
end
