# frozen_string_literal: true

require "test_helper"
require "many_tiles"

# The Sega Genesis draws 20 sprites and 320 pixels of sprites on a row of the screen, and one of
# its sprites holds up to 32 pixels across. So words written in the game are drawn as sprites of
# up to 32 pixels, not one for each letter.
# The letters the made-up words are written in.
LettersOfTheAlphabet = "ABCDEFGHIJKLMNOPQRSTUVWX"

# Lines of words that share no square of picture: drawn in wide sprites their pictures take more
# tiles than the background below them leaves free, and a letter at a time a few dozen.
ManyLines = Ractor.make_shareable(Array.new(6) do |line|
  random = Random.new(line)
  Array.new(20) { LettersOfTheAlphabet[random.rand(LettersOfTheAlphabet.length)] }.join
end)

# Twenty letters from four, so their wide sprites take a tile each and the letters only four.
JumbledLetters = "ABBACDCABDADBCCBDAAC"

# A background of +tiles+ tiles of its own, fifty across so that the map fits in a plane. The
# console's video memory holds under 1,500, so this many leave room for very few pictures of words.
module FieldOfTiles
  def self.map(game, tiles, name: :field, from: 0)
    rows = ManyTiles.declare(game, name, tiles, :blue, from: from).flatten.compact.each_slice(50).to_a
    rows[-1] += [0] * (50 - rows[-1].length)
    rows
  end

  def self.background(game, tiles) = game.background(:field, tiles: :field, map: map(game, tiles))
end

# Shows one of two lines, the second of them: the first is under a test that is never true.
class OneOfTwoLines < VBlank::Scene
  def initialize
    @wanted = 0
  end

  def update
    @wanted += 0
    draw_text JumbledLetters, 8, 8, :white if @wanted == 1
    draw_text JumbledLetters, 8, 40, :white if @wanted == 0
  end
end

# A row whose two halves never show together: twelve letters of 8 pixels, or ten of 32 and one of 8.
class TwoHalvesOfARow < VBlank::Scene
  def initialize
    @passes = 0
  end

  def update
    @passes += 1
    if @passes % 2 == 0
      draw_text "BBBBBBBBBBBB", 0, 8, font: :bars
    else
      draw_text "AAAAAAAAAA", 0, 8, font: :bars
      draw_text "B", 0, 8, font: :bars
    end
  end
end

class TestWordsInWideSpritesOnTheGenesis < Minitest::Test
  Verifier = VBlank::Diagnostics::Verifier
  WHITE = { r: 255, g: 255, b: 255 }.freeze

  def teardown
    @reader&.close
  end

  def test_twenty_four_letters_on_a_row_show_whole_in_five_sprites
    built = cartridge do
      screen :tiled
      draw_text LettersOfTheAlphabet, 8, 8, :white
      game_loop {}
    end
    reader = read(built)

    assert_equal 5, reader.sprites.size
    assert_words reader, built, LettersOfTheAlphabet, 8, 8
    assert_equal interpreter(built).sprites, reader.sprites
  end

  def test_a_full_row_of_words_shows_whole
    words = ("THE QUICK BROWN FOX JUMPS OVER THE LAZY DOG AND RUNS")
    built = cartridge do
      screen :tiled
      draw_text "THE QUICK BROWN FOX JUMPS OVER THE LAZY DOG AND RUNS", 4, 16, :white
      game_loop {}
    end
    reader = read(built)

    assert_operator reader.sprites.size, :<=, 10
    assert_words reader, built, words, 4, 16
  end

  # Five rows of 60 letters: far more letters than the console has sprites, and each row longer
  # than the screen, whose edge cuts it.
  def test_rows_longer_than_the_screen_build_and_show_up_to_its_edge
    words = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFGHIJKLMNOPQRSTUVWX"
    built = cartridge do
      screen :tiled
      5.times { |row| draw_text "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFGHIJKLMNOPQRSTUVWX", 4, 16 + (row * 16), :white }
      game_loop {}
    end
    reader = read(built)

    5.times { |row| assert_words reader, built, words, 4, 16 + (row * 16) }
    assert_equal interpreter(built).sprites, reader.sprites
  end

  def test_words_beside_a_live_number_are_joined_and_the_number_keeps_a_sprite_for_each_digit
    built = cartridge do
      screen :tiled
      health = 42
      draw_text "HIT POINTS LEFT #{health}", 8, 8, :white, digits: 3
      game_loop { health += 0 }
    end
    reader = read(built)

    # "HIT POINTS LEFT " is 96 pixels, three sprites of 32; the number keeps its three.
    assert_equal 3 + 3, reader.sprites.size
    assert_words reader, built, "HIT POINTS LEFT", 8, 8
    assert_words reader, built, "42", 8 + (16 * 6) + 6, 8
    assert_equal interpreter(built).sprites, reader.sprites
  end

  def test_two_colors_change_together_in_every_sprite_of_the_line
    built = cartridge do
      screen :tiled
      lit = 0
      draw_text "PRESS START TO GO", 8, 8, [:red, :white], showing: lit == 1
      game_loop { lit = 1 }
    end
    reader = read(built)

    assert_words reader, built, "PRESS START TO GO", 8, 8, color: WHITE
    assert_equal interpreter(built).sprites, reader.sprites
  end

  def test_a_proportional_font_keeps_its_places
    built = cartridge do
      screen :tiled
      font :thin, glyphs: { "I" => [[1], [1], [1], [1], [1]], "M" => Array.new(5) { [1, 0, 1, 0, 1, 0, 1] } }
      draw_text "IMIMIMIMIMIMIMIM", 8, 8, :white, font: :thin
      game_loop {}
    end

    assert_words read(built), built, "IMIMIMIMIMIMIMIM", 8, 8, font: :thin
  end

  # A background of 1,400 tiles leaves too few for the pictures of all six lines, so the first
  # lines declared are drawn a letter at a time, and the build says so.
  def test_a_line_of_words_past_the_room_for_tiles_stays_a_letter_for_each_sprite
    errors = StringIO.new
    built = VBlank.build("WORDS", console: :genesis, out: StringIO.new, err: errors) do
      screen :tiled
      # Fifty tiles across, so the map fits in a plane.
      map = ManyTiles.declare(self, :field, 1400, :blue).flatten.compact.each_slice(50).to_a
      background :field, tiles: :field, map: map
      ManyLines.each_with_index { |words, at| draw_text words, 8, 8 + (at * 16), :white }
      game_loop {}
    end
    reader = read(built)

    assert_operator built.built.video_tiles.most, :<=, built.built.video_tiles.room
    ManyLines.each_with_index { |words, at| assert_words reader, built, words, 8, 8 + (at * 16), color: WHITE }
    assert_equal interpreter(built).sprites, reader.sprites
    assert_operator reader.sprites.size, :>, 6 * 4, "some line is drawn a letter at a time"
    assert_includes errors.string.gsub(/\s+/, " "), "one sprite for each letter"
  end

  # What follows holds a line drawn a letter at a time to what the same line does in wide sprites,
  # told by what shows: the interpreter playing the build's own program would have the same fault.
  def test_a_line_drawn_by_the_letter_still_shows_only_when_its_test_is_true
    built = by_the_letter do
      screen :tiled
      FieldOfTiles.background(self, 1460)
      one_line = scene OneOfTwoLines
      game_loop { one_line.update }
    end
    reader = read(built)

    assert_words reader, built, JumbledLetters, 8, 40, color: WHITE
    assert_empty (8...168).to_a.product((8...16).to_a).select { |x, y| reader.pixel(x, y).to_h == WHITE }
  end

  def test_a_line_drawn_by_the_letter_still_changes_to_its_second_color
    built = by_the_letter do
      screen :tiled
      FieldOfTiles.background(self, 1460)
      lit = 0
      draw_text JumbledLetters, 8, 8, [:red, :white], showing: lit == 1
      game_loop { lit = 1 }
    end

    assert_words read(built), built, JumbledLetters, 8, 8, color: WHITE
  end

  # A line declared later is in front of one declared before. The short line is the one drawn by
  # the letter, and the long red line written over it stays in front of its letters.
  def test_a_line_drawn_by_the_letter_stays_behind_a_line_declared_after_it
    built = by_the_letter do
      screen :tiled
      FieldOfTiles.background(self, 1448)
      draw_text "ABBACDCABD", 8, 8, :white
      draw_text "EFGHIJKLMNOPQRSTUVWXYZ", 8, 8, :red
      game_loop {}
    end
    reader = read(built)

    face = VBlank::IR::FontTable.of(built.source_program).get(:default)
    behind = []
    face.each_pixel("EFGHIJKLMNOPQRSTUVWXYZ") do |x, y|
      behind << [x, y] if reader.pixel(8 + x, 8 + y).to_h == WHITE
    end
    assert_empty behind, "white letters in front of the red ones"
    assert_operator reader.sprites.size, :>, 10, "the white line is drawn a letter at a time"
  end

  # Twenty letters and eight more on the same row, all in one scene, are past the console's twenty
  # sprites once the line is a sprite a letter.
  def test_a_line_drawn_by_the_letter_is_counted_with_the_rest_of_its_scene
    errors = StringIO.new
    VBlank.build("ROW", console: :genesis, out: StringIO.new, err: errors) do
      screen :tiled
      FieldOfTiles.background(self, 1460)
      mode = 0
      scene(:one) do
        draw_text JumbledLetters, 8, 80, :white
        8.times { |at| draw_text "A", 180 + (at * 12), 80, :white }
      end
      scene(:two) { draw_text "B", 8, 100, :white }
      game_loop do
        mode += 0
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end

    assert_includes errors.string.gsub(/\s+/, " "), "Row 80 of the screen can hold 28 sprite pieces"
  end

  # One scene's own letters crowd a row, and so do the lines another scene has drawn by the letter,
  # on the same row of the screen. A fade can change what shows, so the build warns of the first
  # crowd rather than stop, and goes on to draw the lines.
  def test_each_row_the_letters_crowd_is_warned_of_beside_one_crowded_already
    errors = StringIO.new
    VBlank.build("ROWS", console: :genesis, out: StringIO.new, err: errors) do
      screen :tiled
      FieldOfTiles.background(self, 1437)
      mode = 0
      scene(:one) { 21.times { |at| draw_text "A", at * 12, 80, :white } }
      scene(:two) do
        draw_text ManyLines[0][0, 12] + ManyLines[1][0, 12], 8, 80, :white
        draw_text ManyLines[2][0, 12] + ManyLines[3][0, 12], 8, 90, :white
      end
      game_loop do
        fade :black, 0
        mode += 0
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    said = errors.string.gsub(/\s+/, " ")

    assert_includes said, "Row 80 of the screen can hold 21 sprite pieces."
    assert_includes said, "Row 80 of the screen can hold 24 sprite pieces."
  end

  def test_letters_past_the_sprites_a_game_keeps_are_refused_as_such
    error = assert_raises(VBlank::BuildError) do
      cartridge do
        screen :tiled
        FieldOfTiles.background(self, 1440)
        ManyLines.each_with_index { |words, at| draw_text words, 8, 8 + (at * 16), :white }
        game_loop {}
      end
    end

    assert_match(/one sprite for each letter, and then there are too many sprites/, error.message)
  end

  # The room is a few tiles short: the short line's letters take far fewer than its wide sprites,
  # and the long one, whose letters are all different, stays in four.
  def test_the_shortest_lines_are_drawn_by_the_letter_first
    built = by_the_letter do
      screen :tiled
      FieldOfTiles.background(self, 1451)
      draw_text "ABCDEFGHIJKLMNOPQRST", 8, 8, :white
      draw_text "ABABBAABBABA", 8, 24, :white
      game_loop {}
    end
    reader = read(built)

    assert_equal 4 + 12, reader.sprites.size
    assert_words reader, built, "ABCDEFGHIJKLMNOPQRST", 8, 8, color: WHITE
    assert_words reader, built, "ABABBAABBABA", 8, 24, color: WHITE
  end

  # Scenes that take turns with their tiles go black as one takes over. Drawing some lines a letter
  # at a time fits this game without that.
  def test_scenes_do_not_take_turns_for_words_that_fit_by_the_letter
    built = by_the_letter do
      screen :tiled
      FieldOfTiles.background(self, 1440)
      mode = 0
      passes = 0
      scene(:one) do
        draw_text ManyLines[0][0, 12], 8, 80, :white
        draw_text ManyLines[4][0, 12], 8, 100, :white
      end
      scene(:two) do
        draw_text ManyLines[2][0, 12], 8, 80, :white
        draw_text ManyLines[3][0, 12], 8, 120, :white
      end
      game_loop do
        passes += 1
        mode = passes / 12 % 2
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    reader = read(built)
    black = VBlank::Graphics::Color.resolve(:black)

    40.times do |frame|
      reader.step(1)
      refute_equal black, reader.only_color, "frame #{frame} is black"
    end
  end

  # Each scene has a background of its own that nearly fills video memory, so the scenes must
  # take turns whatever the words do.
  def test_scenes_take_turns_where_words_by_the_letter_are_not_enough
    built = cartridge do
      screen :tiled
      first = FieldOfTiles.map(self, 1420, name: :first)
      second = FieldOfTiles.map(self, 1420, name: :second, from: 2000)
      mode = 0
      passes = 0
      scene(:one) do
        background :first, tiles: :first, map: first
        5.times { |at| draw_text ManyLines[at][0, 12], 8, 40 + (at * 10), :white }
      end
      scene(:two) do
        background :second, tiles: :second, map: second
        5.times { |at| draw_text ManyLines[5 - at][0, 12], 8, 40 + (at * 10), :white }
      end
      game_loop do
        passes += 1
        mode = passes / 20 % 2
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    reader = read(built)

    reader.step(5)
    assert_words reader, built, ManyLines[0][0, 12], 8, 40, color: WHITE
    reader.step(20)
    assert_words reader, built, ManyLines[5][0, 12], 8, 40, color: WHITE
  end

  # A sprite's whole width counts against the row, blank columns too. Nine sprites of 32 pixels
  # and three digits a letter each are 312 pixels of the 320.
  def test_a_line_with_gaps_costs_its_row_no_more_than_its_letters
    errors = StringIO.new
    built = VBlank.build("GAPS", console: :genesis, out: StringIO.new, err: errors) do
      screen :tiled
      image(:bar, "#" => :red) { (["#" * 32] * 8).join("\n") }
      9.times { |at| sprite(:bar, at: [at * 32, 40]) }
      draw_text "1   2   3", 100, 40, :white
      game_loop {}
    end

    assert_equal 9 + 3, read(built).sprites.size
    refute_match(/of the screen (can )?hold/, errors.string.gsub(/\s+/, " "))
  end

  def test_a_gap_a_wide_sprite_would_pay_for_ends_the_sprite_before_it
    built = cartridge do
      screen :tiled
      draw_text "A  BCDE", 8, 8, :white
      game_loop {}
    end
    reader = read(built)

    assert_equal 2, reader.sprites.size
    assert_words reader, built, "A  BCDE", 8, 8
  end

  def test_live_numbers_count_toward_their_row
    said = build_messages do
      screen :tiled
      score = 111_111
      4.times { |at| draw_number score, 8 + (at * 50), 8, :white, digits: 6 }
      game_loop { score += 0 }
    end

    assert_includes said, "Row 8 of the screen can hold 24 sprite pieces."
    assert_includes said, "only if every number fills all its places"
    assert_includes said, "A smaller `digits:` on each number stops it."
  end

  # Six numbers of one digit each, in four places: six sprites show and the row loses nothing
  # until the numbers grow.
  def test_a_row_only_full_numbers_would_overfill_is_told_so
    said = build_messages do
      screen :tiled
      lives = 5
      6.times { |at| draw_number lives, at * 40, 8, :white, digits: 4 }
      game_loop { lives += 0 }
    end

    assert_includes said, "only if every number fills all its places"
  end

  def test_places_filled_with_zeros_are_always_on_their_row
    said = build_messages do
      screen :tiled
      clock = 5
      4.times { |at| draw_number clock, at * 50, 8, :white, digits: 6, leading_zeros: true }
      game_loop { clock += 0 }
    end

    assert_includes said, "Row 8 of the screen can hold 24 sprite pieces."
    refute_includes said, "only if every number"
  end

  # A number shows its last place whatever it is, so 21 numbers of one place always overfill.
  def test_the_last_place_of_a_number_is_always_on_its_row
    said = build_messages do
      screen :tiled
      lives = 5
      21.times { |at| draw_number lives, at * 12, 8, :white, digits: 1 }
      game_loop { lives += 0 }
    end

    assert_includes said, "Row 8 of the screen can hold 21 sprite pieces."
    refute_includes said, "only if every number"
  end

  # A space with nothing in it takes no sprite until the number reaches its place.
  def test_a_space_that_shows_nothing_is_not_on_its_row
    said = build_messages do
      screen :tiled
      image(:numeral, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:nothing, "#" => :red, "." => :transparent) { (["." * 8] * 8).join("\n") }
      font :numerals, pictures: (0..9).to_h { |digit| [digit.to_s, :numeral] }.merge(" " => :nothing)
      lives = 5
      6.times { |at| draw_number lives, at * 40, 8, font: :numerals, digits: 4 }
      game_loop { lives += 0 }
    end

    assert_includes said, "only if every number fills all its places"
  end

  # Numerals that are pictures with no space leave a place out altogether until it is reached.
  def test_numerals_of_pictures_with_no_space_are_told_of_full_numbers_too
    said = build_messages do
      screen :tiled
      image(:numeral, "#" => :red) { (["#" * 8] * 8).join("\n") }
      font :numerals, pictures: (0..9).to_h { |digit| [digit.to_s, :numeral] }
      lives = 5
      6.times { |at| draw_number lives, at * 40, 8, font: :numerals, digits: 4 }
      game_loop { lives += 0 }
    end

    assert_includes said, "only if every number fills all its places"
  end

  # A space that is a dot is a sprite in every place the number has not reached.
  def test_a_space_that_shows_something_is_on_its_row_from_the_start
    said = build_messages do
      screen :tiled
      image(:numeral, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:dot, "#" => :red, "." => :transparent) { (["#" + ("." * 7)] * 8).join("\n") }
      font :numerals, pictures: (0..9).to_h { |digit| [digit.to_s, :numeral] }.merge(" " => :dot)
      lives = 5
      6.times { |at| draw_number lives, at * 40, 8, font: :numerals, digits: 4 }
      game_loop { lives += 0 }
    end

    assert_includes said, "Row 8 of the screen can hold 24 sprite pieces."
    refute_includes said, "only if every number"
  end

  # The nought is 8 pixels wide and the other numerals 24. The row is counted at the widest.
  def test_a_digit_counts_the_pixels_of_its_widest_numeral
    said = build_messages do
      screen :tiled
      image(:nought, "#" => :red, "." => :transparent) { (["#" * 8 + "." * 16] * 8).join("\n") }
      image(:other, "#" => :red) { (["#" * 24] * 8).join("\n") }
      font :numerals, pictures: (1..9).to_h { |digit| [digit.to_s, :other] }.merge("0" => :nought)
      clock = 8
      2.times { |at| draw_number clock, at * 152, 8, font: :numerals, digits: 7, leading_zeros: true }
      game_loop { clock += 0 }
    end

    assert_includes said, "can hold 336 pixels"
  end

  # Row 8 is over only with every place full, and row 40 whatever the numbers are.
  def test_the_row_that_loses_sprites_for_sure_is_the_one_named
    said = build_messages do
      screen :tiled
      lives = 5
      6.times { |at| draw_number lives, at * 40, 8, :white, digits: 4 }
      21.times { |at| draw_text "A", at * 12, 40, :white }
      game_loop { lives += 0 }
    end

    assert_includes said, "Row 40 of the screen holds 21 sprite pieces."
    refute_includes said, "only if every number"
  end

  # Before the line is drawn a letter at a time its row is over only with every place full. After,
  # it is over whatever the numbers are, and the build says so too.
  def test_a_row_drawing_by_the_letter_overfills_for_sure_is_warned_of_again
    said = build_messages do
      screen :tiled
      FieldOfTiles.background(self, 1450)
      lives = 5
      draw_text JumbledLetters, 8, 8, :white
      4.times { |at| draw_number lives, 140 + (at * 40), 8, :white, digits: 6 }
      game_loop { lives += 0 }
    end

    assert_includes said, "only if every number fills all its places"
    assert_includes said, "Row 8 of the screen can hold 44 sprite pieces."
  end

  # A letter in one of two colours picks its picture as the game plays. The letters of a line
  # drawn one at a time are still on their row, whichever they show.
  def test_letters_in_two_colors_drawn_one_at_a_time_count_toward_their_row
    said = build_messages do
      screen :tiled
      FieldOfTiles.background(self, 1460)
      lit = 0
      draw_text JumbledLetters, 8, 8, [:red, :white], showing: lit == 1
      draw_text "A", 200, 8, [:red, :white], showing: lit == 1
      game_loop { lit = 1 }
    end

    assert_includes said, "Row 8 of the screen can hold 21 sprite pieces."
  end

  # Ten letters of 32 pixels fill the row, and one more stands at each side of the screen: a
  # pixel on it is counted, and wholly off it is not.
  def test_a_sprite_with_one_pixel_on_the_screen_counts_toward_its_row
    assert_includes warnings_with_one_more_at(-31), "Row 8 of the screen holds 352 pixels"
    assert_includes warnings_with_one_more_at(319), "Row 8 of the screen holds 352 pixels"
    refute_match(/of the screen (can )?hold/, warnings_with_one_more_at(-32))
    refute_match(/of the screen (can )?hold/, warnings_with_one_more_at(320))
  end

  # "A  B" in one wide sprite is 24 pixels of the row, and its two letters are 16.
  def test_a_line_one_tile_dearer_in_a_wide_sprite_stays_a_sprite_a_letter
    built = cartridge do
      screen :tiled
      draw_text "A  B", 8, 8, :white
      game_loop {}
    end
    reader = read(built)

    assert_equal 2, reader.sprites.size
    assert_words reader, built, "A  B", 8, 8
  end

  def test_letters_off_the_sides_of_the_screen_are_not_counted
    errors = StringIO.new
    VBlank.build("SIDES", console: :genesis, out: StringIO.new, err: errors) do
      screen :tiled
      20.times { |at| draw_text "A", at * 12, 8, :white }
      5.times { |at| draw_text "A", 330 + (at * 12), 8, :white }
      5.times { |at| draw_text "A", -10 - (at * 12), 8, :white }
      game_loop {}
    end

    refute_match(/of the screen (can )?hold/, errors.string.gsub(/\s+/, " "))
  end

  # Two halves of a row that never show together: the one with the most sprites fits, and the one
  # with the most pixels does not.
  def test_a_row_is_counted_by_pixels_among_what_never_shows_together
    errors = StringIO.new
    VBlank.build("HALVES", console: :genesis, out: StringIO.new, err: errors) do
      screen :tiled
      image(:wide, "#" => :red) { (["#" * 32] * 8).join("\n") }
      image(:thin, "#" => :red) { (["#" * 8] * 8).join("\n") }
      font :bars, pictures: { "A" => :wide, "B" => :thin }
      halves = scene TwoHalvesOfARow
      game_loop { halves.update }
    end

    assert_includes errors.string.gsub(/\s+/, " "), "can hold 328 pixels"
  end

  # The console's two limits on a row, each at its edge: 20 sprites, and 320 pixels across, which
  # ten sprites of 32 pixels fill.
  def test_a_row_is_warned_of_one_sprite_past_either_limit_and_not_at_it
    refute_match(/of the screen (can )?hold/, warnings_for_row_of(middle: 20))
    assert_includes warnings_for_row_of(thin: 21), "Row 8 of the screen holds 21 sprite pieces"
    refute_match(/of the screen (can )?hold/, warnings_for_row_of(wide: 10))
    assert_includes warnings_for_row_of(wide: 11), "holds 352 pixels"
    assert_includes warnings_for_row_of(wide: 10, thin: 1), "holds 328 pixels"
  end

  def test_a_row_past_the_consoles_sprites_is_told_with_its_line
    said = build_messages do
      screen :tiled
      21.times { |at| draw_text "A", at * 12, 8, :white }
      game_loop {}
    end

    assert_includes said, "A Sega Genesis draws 20 sprite pieces on one row."
    assert_includes said, "test_words_in_wide_sprites_on_the_genesis.rb"
  end

  private

  # What a build says of letters of pictures on row 8, +thin+ of them 8 pixels wide, +middle+ 16
  # and +wide+ 32, each a sprite, the thin ones in front. Each width starts at the left edge and
  # goes on to the right. The eleventh of 32 stands one pixel right of the first, so that all are on
  # the screen and a pixel of the first shows where it is left out.
  def warnings_for_row_of(thin: 0, middle: 0, wide: 0)
    build_messages do
      screen :tiled
      image(:bar8, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:bar16, "#" => :red) { (["#" * 16] * 8).join("\n") }
      image(:bar32, "#" => :red) { (["#" * 32] * 8).join("\n") }
      font :bars, pictures: { "A" => :bar8, "B" => :bar16, "C" => :bar32 }
      middle.times { |at| draw_text "B", at * 16, 8, font: :bars }
      wide.times { |at| draw_text "C", ((at % 10) * 32) + (at / 10), 8, font: :bars }
      thin.times { |at| draw_text "A", at * 8, 8, font: :bars }
      game_loop {}
    end
  end

  # What the build tells of the game: its warnings, or what it refused it for.
  def build_messages(&)
    errors = StringIO.new
    begin
      VBlank.build("ROW", console: :genesis, out: StringIO.new, err: errors, &)
    rescue VBlank::BuildError
      # A row that always loses pieces stops the build, and is told in the same place.
    end
    errors.string.gsub(/\s+/, " ")
  end

  def warnings_with_one_more_at(column)
    build_messages do
      screen :tiled
      image(:bar32, "#" => :red) { (["#" * 32] * 8).join("\n") }
      font :bars, pictures: { "C" => :bar32 }
      10.times { |at| draw_text "C", at * 32, 8, font: :bars }
      draw_text "C", column, 8, font: :bars
      game_loop {}
    end
  end

  # A cartridge of a game some of whose words had to be drawn a letter at a time.
  def by_the_letter(&)
    errors = StringIO.new
    built = VBlank.build("WORDS", console: :genesis, out: StringIO.new, err: errors, &)
    assert_includes errors.string.gsub(/\s+/, " "), "one sprite for each letter"
    built
  end

  def cartridge(&) = VBlank.build("WORDS", console: :genesis, out: StringIO.new, err: StringIO.new, &)

  def read(built)
    @reader = Verifier.new(built, frames: 0)
    @reader.step(2) until @reader.passes >= 4
    @reader
  end

  def interpreter(built)
    VBlank::IR::Backends::Reference.new.tap { |run| run.run(built.source_program, frames: @reader.passes) }
  end

  # Every pixel of the row of +words+, written at (+x+, +y+) in +font+: lit where the font lights
  # it, and the backdrop everywhere else on those eight rows. With +color+, a pixel is lit where
  # it shows that color, for words over a background.
  def assert_words(reader, built, words, x, y, font: :default, color: nil)
    face = VBlank::IR::FontTable.of(built.source_program).get(font)
    lit = {}
    face.each_pixel(words) { |dx, dy| lit[[x + dx, y + dy]] = true }
    wrong = []
    (x...(x + face.text_width(words))).each do |at_x|
      (y...(y + 8)).each do |at_y|
        next if at_x >= VBlank::Console::GENESIS.screen_width

        pixel = reader.pixel(at_x, at_y)
        shown = color ? pixel.to_h == color : pixel != reader.pixel(319, 200)
        wrong << [at_x, at_y] unless shown == lit.key?([at_x, at_y])
      end
    end
    assert_empty wrong, "pixels of #{words.inspect} not as the font writes them"
  end
end
