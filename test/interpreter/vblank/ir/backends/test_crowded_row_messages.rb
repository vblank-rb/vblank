# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A thing 24 pixels square of an Array.
CrowdedSquare = Struct.new(:x, :y) do
  drawn_as :square
end

# A man, drawn as a sprite of its own for each thing of an Array.
CrowdedRecruit = Struct.new(:x, :y) do
  drawn_as :man
end

# What a play asks the interpreter after any frame: the words `vblank run` says of each row of the
# picture shown that has more sprites than the console draws and loses some.
class TestCrowdedRowMessages < Minitest::Test
  include CompiledProgram

  def test_a_row_past_the_limit_is_told_in_the_words_of_the_run
    messages = messages_of(men_game(:gbc, 11))

    assert_equal 1, messages.size, messages.join("\n")
    assert_match(/Row 40 of the screen holds 11 sprite pieces\. A Game Boy Color draws 10 /, messages.first)
    assert_match(/So :man\d+ loses pieces there\./, messages.first)
  end

  def test_each_console_that_counts_a_row_tells_of_its_own
    assert_match(/36 strips of sprites\..*Super Nintendo/, messages_of(men_game(:snes, 18, wide: 16, apart: 13)).first)
    assert_match(/21 sprite pieces\..*Sega Genesis/, messages_of(men_game(:genesis, 21)).first)
  end

  def test_a_row_at_the_limit_is_told_nothing
    assert_empty messages_of(men_game(:gbc, 10))
  end

  def test_a_game_that_allows_crowded_rows_is_told_nothing
    assert_empty messages_of(men_game(:gbc, 11, allowed: true))
  end

  def test_the_advance_counts_no_row
    assert_empty messages_of(men_game(:gba, 40))
  end

  # What one crowd of things says stands for all the rows it covers.
  def test_one_crowd_is_told_once
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      recruits = Array.new(capacity: 11)
      11.times { |i| recruits << CrowdedRecruit.new(i * 8, 40) }
      game_loop {}
    end

    messages = messages_of(game)

    assert_equal 1, messages.size, messages.join("\n")
    assert_match(/the Array `recruits`/, messages.first)
  end

  # Before anything is drawn there is nothing on a row.
  def test_an_interpreter_that_has_played_nothing_is_told_nothing
    assert_empty Reference.new.crowded_row_messages
  end

  # A row past the limit where a player sees nothing missing is told nothing: sprites one over
  # another, a picture over its own shadow, and a sprite of the colour behind it.
  def test_sprites_one_over_another_are_told_nothing
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      11.times { |i| sprite :"man#{i}", image: :man, at: [40, 40] }
      game_loop {}
    end

    assert_nothing_lost game
  end

  def test_pictures_over_their_own_shadows_are_told_nothing
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:ball, "#" => :red) { Array.new(16) { "################" }.join("\n") }
      image(:shade, "#" => :gray) { Array.new(16) { "################" }.join("\n") }
      3.times do |i|
        sprite :"shade#{i}", image: :shade, at: [i * 24, 40]
        sprite :"ball#{i}", image: :ball, at: [i * 24, 40]
      end
      game_loop {}
    end

    assert_nothing_lost game
  end

  def test_a_sprite_of_the_colour_behind_it_is_told_nothing
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled, backdrop: :red
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      11.times { |i| sprite :"man#{i}", image: :man, at: [i * 8, 40] }
      game_loop {}
    end

    assert_nothing_lost game
  end

  # The same sprites over a background: red over red is not seen, red over blue is.
  def test_a_background_behind_the_row_decides_what_is_seen
    assert_nothing_lost over_background(:red)
    assert_equal 1, messages_of(over_background(:blue)).size
  end

  # A screen faded or tinted all the way shows one colour, so nothing is seen to be missing.
  def test_a_row_under_a_full_fade_or_tint_is_told_nothing
    %i[gbc snes genesis].product(%i[faded tinted faded_out]).each do |console, how|
      assert_empty Reference.new.run(covered_game(console, how), frames: 10).crowded_row_messages, "#{console} #{how}"
    end
  end

  # The words are told when the fade lifts, and not while it covers the screen.
  def test_a_row_is_told_again_when_a_full_fade_lifts
    run = Reference.new
    told = []
    run.input_each_frame do
      told << run.crowded_row_messages.size
      []
    end
    run.run(covered_game(:gbc, :fades_and_lifts), frames: 12)

    assert_equal [0, 1], told.uniq.last(2), told.inspect
  end

  private def covered_game(console, how)
    art = Array.new(8) { "#" * 8 }.join("\n")
    count = console == :snes ? 40 : 30
    compiled_program(options: VBlank::Cartridge::Options.new(console: console)) do
      screen :tiled
      image(:man, "#" => :red) { art }
      image(:other, "#" => :blue) { art }
      count.times { |i| sprite :"man#{i}", image: i.even? ? :man : :other, at: [i * 6, 40] }
      passes = 0
      game_loop do
        passes += 1
        fade :black, 100 if how == :faded
        tint :green, 100 if how == :tinted
        fade_out :black, frames: 4 if how == :faded_out && passes == 1
        if how == :fades_and_lifts
          fade :black, 100 if passes < 5
          fade :black, 0 if passes >= 5
        end
      end
    end
  end

  private def assert_nothing_lost(game)
    run = Reference.new.run(game, frames: 3)
    assert_empty run.crowded_row_messages
    assert_empty run.crowded_rows.flat_map(&:losing)
  end

  private def over_background(color)
    compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      image(:floor, "g" => color) { Array.new(8) { "gggggggg" }.join("\n") }
      tiles :ground, "g" => :floor
      background :floor_map, tiles: :ground, map: ["g" * 32] * 18
      11.times { |i| sprite :"man#{i}", image: :man, at: [i * 8, 40] }
      game_loop {}
    end
  end

  # A change is offered only where it makes the row whole, with how many sprites it takes.
  def test_narrower_pictures_are_offered_only_where_the_count_can_drop
    assert_match(/Make 2 of the wide sprites on this row narrower, each with a picture 8 pixels wide\. /,
                 messages_of(men_game(:snes, 18, wide: 16, apart: 13)).first)
    assert_match(/Make 2 of the wide sprites on this row narrower, .*A wide picture can use more than one piece/,
                 messages_of(men_game(:gbc, 6, wide: 16, apart: 20)).first)
    assert_match(/Make 8 of the wide sprites on this row narrower/, messages_of(men_game(:gbc, 9, wide: 16, apart: 17)).first)
    [men_game(:gbc, 11), men_game(:genesis, 21)].each do |eight_wide|
      refute_match(/narrower/, messages_of(eight_wide).first)
    end
  end

  # Where the wide pictures differ, or all of them must change, the sprites to change are named.
  def test_the_sprites_to_make_narrower_are_named_where_any_will_not_do
    assert_match(/Make :big narrower, with a picture 8 pixels wide\./, messages_of(wide_and_narrow_game(narrow: 8)).first)
    assert_match(/Make :big and :mid narrower, each with a picture 8 pixels wide\./,
                 messages_of(wide_and_narrow_game(narrow: 8, mid: true)).first)
  end

  # On a Game Boy Color, :big 32 pixels wide, +mid+ one 16 wide and +narrow+ sprites 8 wide, side
  # by side on row 40.
  private def wide_and_narrow_game(narrow:, mid: false)
    compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:big, "#" => :red) { Array.new(8) { "#" * 32 }.join("\n") }
      image(:mid, "#" => :blue) { Array.new(8) { "#" * 16 }.join("\n") }
      image(:man, "#" => :green) { Array.new(8) { "#" * 8 }.join("\n") }
      sprite :big, at: [0, 40]
      sprite :mid, at: [34, 40] if mid
      narrow.times { |i| sprite :"man#{i}", image: :man, at: [52 + (i * 9), 40] }
      game_loop {}
    end
  end

  # Eighteen outlines 16 wide on a Super Nintendo: two sprites 8 wide each would be the same
  # strips and twice the pieces.
  def test_two_sprites_for_one_are_offered_only_where_they_save_enough
    refute_match(/two sprites/, messages_of(outlines_game(:snes, 18, wide: 16)).first)
    refute_match(/two sprites/, messages_of(outlines_game(:genesis, 22, wide: 8)).first)

    message = messages_of(rings_and_blocks_game).first
    assert_match(/For :ring0 to :ring4, which draw only near the two sides, use two sprites, each 8 pixels wide/, message)
  end

  # On a Sega Genesis, five pictures 32 wide that draw two columns at each side, and six lit all
  # over: 352 pixels on a row that takes 320.
  private def rings_and_blocks_game
    compiled_program(options: VBlank::Cartridge::Options.new(console: :genesis)) do
      screen :tiled
      image(:ring, "#" => :red, "." => :transparent) { Array.new(16) { "##" + "." * 28 + "##" }.join("\n") }
      image(:block, "#" => :blue) { Array.new(16) { "#" * 32 }.join("\n") }
      5.times { |i| sprite :"ring#{i}", image: :ring, at: [i * 29, 40] }
      6.times { |i| sprite :"block#{i}", image: :block, at: [150 + (i * 27), 40] }
      game_loop {}
    end
  end

  # A background holds what never moves and stands on its 8-pixel grid.
  def test_the_background_is_offered_for_what_stays_put_on_the_grid
    assert_match(/into the tiles of a background/, messages_of(men_game(:gbc, 11)).first)
    refute_match(/background/, messages_of(men_game(:gbc, 11, row: 44)).first)
  end

  def test_a_row_of_words_is_told_how_to_keep_them_on_one_row
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      game_loop { draw_text "PRESS START TO PLAY", 4, 40, :white }
    end

    message = messages_of(game).first
    assert_match(/draw the words into a `canvas` and show it as a `background`\. Or put at most 10 letters on this row/, message)
    refute_match(/two sprites|narrower/, message)
  end

  # Many sprites of one count are said together, and a long list of names is cut.
  def test_names_that_count_up_are_said_together
    message = messages_of(men_game(:snes, 18, wide: 16, apart: 13)).first

    assert_match(/On this row: :man0 to :man17, 2 strips each\./, message)
  end

  def test_a_long_list_of_names_says_how_many_more_there_are
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :genesis)) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      %w[ant bee cat doe eel fox gnu hen ibis jay kite lark mole newt owl pig quail rat seal toad urchin vole wren yak zebu].each_with_index do |name, i|
        sprite :"a_rather_long_name_for_the_#{name}_that_stands_here", image: :man, at: [(i * 12) % 300, 40]
      end
      game_loop {}
    end

    message = messages_of(game).first
    assert_match(/ and \d+ more, 1 sprite piece each\./, message)
    assert_operator message[/On this row: .*?\. So/].size, :<, 480
  end

  # Sixty squares in an Array are more pieces than the sprite table holds.
  def test_a_full_sprite_table_is_told
    game = compiled_program(options: VBlank::Cartridge::Options.new(console: :snes)) do
      screen :tiled
      image(:square, "#" => :red) { Array.new(24) { "#" * 24 }.join("\n") }
      squares = Array.new(capacity: 60)
      60.times { |i| squares << CrowdedSquare.new((i % 10) * 24, (i / 10) * 32) }
      game_loop {}
    end

    message = messages_of(game).first
    assert_match(/take \d+ places in the sprite table\. A Super Nintendo holds 128\. A piece with no place is not drawn\./, message)
    assert_match(/So the Array `squares` loses pieces\./, message)
  end

  private def outlines_game(console, count, wide:)
    tall = 8
    art = Array.new(tall) { |row| [0, tall - 1].include?(row) && wide <= 16 ? "#" * wide : "##" + "." * [wide - 4, 0].max + "##" }.join("\n")
    compiled_program(options: VBlank::Cartridge::Options.new(console: console)) do
      screen :tiled
      image(:ring, "#" => :red, "." => :transparent) { art }
      count.times { |i| sprite :"ring#{i}", image: :ring, at: [(i * 43) % 256, 40] }
      game_loop {}
    end
  end

  private def messages_of(game) = Reference.new.run(game, frames: 3).crowded_row_messages

  # +count+ sprites +wide+ by +wide+ pixels, +apart+ pixels from one to the next on row 40, red and
  # blue by turns so that one over another shows.
  private def men_game(console, count, wide: 8, allowed: false, apart: wide, row: 40)
    art = Array.new(wide) { "#" * wide }.join("\n")
    compiled_program(options: VBlank::Cartridge::Options.new(console: console)) do
      screen :tiled, allow_crowded_rows: allowed
      image(:man, "#" => :red) { art }
      image(:other, "#" => :blue) { art }
      count.times { |i| sprite :"man#{i}", image: i.even? ? :man : :other, at: [(i * apart) % 240, row] }
      game_loop {}
    end
  end
end
