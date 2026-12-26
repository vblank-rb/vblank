# frozen_string_literal: true

require "test_helper"
require "compiled_program"
require "stringio"
require "vblank/live"

# The things of the two crowds, each drawn as the picture :man.
CrowdedWalker = Struct.new(:x, :y) do
  drawn_as :man
end
CrowdedGhost = Struct.new(:x, :y) do
  drawn_as :man
end
# Things 24 pixels square, more of them than the sprite table holds.
CrowdedSquare = Struct.new(:x, :y) do
  drawn_as :square
end

# A game played live says, once, that a row of the screen has more sprites on it than its console
# draws: the row, the count and the limit, what stands there, what loses pieces and what to do.
class TestCrowdedRowsInARun < Minitest::Test
  include CompiledProgram

  def test_a_row_past_the_colors_limit_is_said_once
    game = men_game(:gbc, rows: { 40 => 11 })
    said = played(game, frames: 20)

    assert_equal 1, said.lines.size, said
    assert_match(/Row 40 of the screen holds 11 sprite pieces\. A Game Boy Color draws 10 /, said)
    assert_match(/:man\d+/, said)
    assert_match(/:man0 to :man10, 1 sprite piece each/, said)
    assert_match(/pieces there\. To fix this/, said)
    refute_match(/narrower/, said)
    assert_match(/`allow_crowded_rows: true` to `screen :tiled`\. This does not fix the row: the pieces stay missing\.$/, said)
  end

  # A play asks the interpreter for the same words (Reference#crowded_row_messages).
  def test_the_interpreter_says_the_words_of_the_run
    game = men_game(:snes, rows: { 40 => 18 }, wide: 16, tall: 16, apart: 13)
    asked = VBlank::IR::Backends::Reference.new.run(game, frames: 3).crowded_row_messages

    assert_equal 1, asked.size
    assert_includes played(game, frames: 10), asked.first
  end

  def test_a_row_at_the_limit_says_nothing
    assert_empty played(men_game(:gbc, rows: { 40 => 10 }), frames: 10)
  end

  # A game that accepts its crowded rows is told nothing as it plays either.
  def test_a_game_that_allows_crowded_rows_says_nothing
    assert_empty played(men_game(:gbc, rows: { 40 => 11 }, allowed: true), frames: 10)
  end

  def test_the_super_nintendo_counts_its_strips
    said = played(men_game(:snes, rows: { 40 => 18 }, wide: 16, tall: 16, apart: 13), frames: 10)

    assert_equal 1, said.lines.size, said
    assert_match(/holds 36 strips of sprites\..*A Super Nintendo draws 34 strips on one row\./, said)
    assert_match(/Make 2 of the wide sprites on this row narrower/, said)
    refute_match(/two sprites/, said)
  end

  def test_the_genesis_counts_its_pieces
    said = played(men_game(:genesis, rows: { 40 => 21 }), frames: 10)

    assert_equal 1, said.lines.size, said
    assert_match(/holds 21 sprite pieces\. A Sega Genesis draws 20 /, said)
  end

  def test_the_advance_says_nothing
    assert_empty played(men_game(:gba, rows: { 40 => 40 }), frames: 10)
  end

  # A picture see-through in its middle keeps its squares where the sprite table can be full, and
  # the warning names what to draw instead.
  def test_a_square_kept_for_the_sprite_table_is_told_with_what_to_draw
    said = played(marks_game, frames: 10)

    assert_match(/holds 36 strips of sprites\./, said)
    assert_match(/sprite table/, said)
    assert_match(/kept each square of :mark whole, with its see-through half/, said)
    refute_match(/two sprites/, said) # the sprite table has no room for them
  end

  # Two crowds of different things, the second one later in the play.
  def test_each_crowd_of_other_things_is_said
    game = two_crowds_game
    said = played(game, frames: 100)

    assert_equal 2, said.lines.size, said
    assert_match(/Row 40 .*the Array `walkers`/, said.lines[0])
    assert_match(/Row 100 .*the Array `ghosts`/, said.lines[1])
  end

  # A crowd that stays is looked at once, not on each pass.
  def test_a_crowd_that_stays_costs_one_look
    live = VBlank::IR::Backends::Ruby.new.live_game(men_game(:gbc, rows: { 40 => 11 })).count_calls(:rg_tell_new_crowds)
    VBlank::Live::Session.new(game: live, uncapped: true, err: StringIO.new).play(headless(60))

    assert_equal 1, live.call_counts.fetch(:rg_tell_new_crowds)
  end

  # Nothing a player sees is missing: sprites one over another, and sprites of the colour behind.
  def test_a_row_where_nothing_is_seen_to_be_missing_says_nothing
    assert_empty played(men_game(:gbc, rows: { 40 => 11 }, apart: 0), frames: 10)
    assert_empty played(men_game(:gbc, rows: { 40 => 11 }, backdrop: :red, other: :red), frames: 10)
  end

  # Past five crowds the run says once that there are more.
  def test_past_five_crowds_the_run_says_that_more_rows_are_crowded
    said = played(men_game(:snes, rows: (0..5).to_h { |i| [10 + (i * 30), 18] }, wide: 16, tall: 16, apart: 13), frames: 100)

    assert_equal 6, said.lines.size, said
    assert_match(/More rows of this game have too many sprites\. The run tells only 5\./, said.lines.last)
  end

  # A full sprite table is said as a row is.
  def test_an_array_past_the_sprite_table_is_said
    said = played(table_game, frames: 10)

    assert_match(/take \d+ places in the sprite table\. A Super Nintendo holds 128\./, said)
    assert_match(/the Array `squares`/, said)
  end

  # The run and a play answer alike with a background before the sprites, over all of the screen or
  # part of it, or behind them: the run builds each picture it compares apart from the one shown.
  # A screen faded or tinted all the way shows one colour, so neither says anything of it.
  def test_the_run_says_what_a_play_says_of_sprites_among_backgrounds
    hows = %i[behind_wall late_behind_wall left_wall right_wall before_wall faded tinted]
    %i[gbc snes genesis].product(hows).each do |console, how|
      game = walled_game(console, how)
      asked = VBlank::IR::Backends::Reference.new.run(game, frames: 45).crowded_row_messages
      said = played(game, frames: 45).lines.map { |line| line.chomp.delete_prefix("warning: ") }

      assert_equal asked, said, "#{console} #{how}"
    end
  end

  private def played(game, frames:)
    err = StringIO.new
    VBlank::Live::Session.new(game, uncapped: true, err: err).play(headless(frames))
    err.string
  end

  private def headless(frames) = VBlank::Live::Headless.new(frames: frames)

  # +rows+ sprites of +wide+ by +tall+ pixels, by the row they stand on, red and +other+ by turns so
  # that one over another shows.
  private def men_game(console, rows:, wide: 8, tall: 8, allowed: false, apart: wide, backdrop: :black, other: :blue)
    art = Array.new(tall) { "#" * wide }.join("\n")
    compiled_program(options: VBlank::Cartridge::Options.new(console: console)) do
      screen :tiled, allow_crowded_rows: allowed, backdrop: backdrop
      image(:man, "#" => :red) { art }
      image(:other, "#" => other) { art }
      number = 0
      rows.each do |row, count|
        count.times do |i|
          sprite :"man#{number}", image: i.even? ? :man : :other, at: [(i * apart) % 240, row]
          number += 1
        end
      end
      game_loop {}
    end
  end

  # Sprites in the layer :things with a background of green squares in the layer before them (or,
  # for :before_wall and a fade or tint, behind them), over all of it, its left 40 pixels or the
  # rest; :late_behind_wall shows the last sprite of the row only from pass 30.
  private def walled_game(console, how)
    number = { gbc: 11, snes: 35, genesis: 21 }.fetch(console)
    layers_back_to_front = %i[before_wall faded tinted].include?(how) ? %i[fore things] : %i[things fore]
    row = { left_wall: ("g" * 5) + (" " * 27), right_wall: (" " * 5) + ("g" * 27) }.fetch(how, "g" * 32)
    late = how == :late_behind_wall ? 30 : 0
    compiled_program(options: VBlank::Cartridge::Options.new(console: console)) do
      screen :tiled
      layers(*layers_back_to_front)
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      image(:wall, "g" => :green) { Array.new(8) { "gggggggg" }.join("\n") }
      image(:gap, "g" => :green, "." => :transparent) { Array.new(8) { "........" }.join("\n") }
      tiles :walls, "g" => :wall, " " => :gap
      last = nil
      layer(:things) do
        number.times { |i| last = sprite :"man#{i}", image: :man, at: [i * 9 % 240, 40] }
      end
      layer(:fore) { background :front, tiles: :walls, map: [row] * 20 }
      passes = 0
      game_loop do
        passes += 1
        last.hide if passes < late
        last.show if passes >= late
        fade :black, 100 if how == :faded
        tint :green, 100 if how == :tinted
      end
    end
  end

  # Sixty squares of 24 pixels, ten to a row, in an Array.
  private def table_game
    compiled_program(options: VBlank::Cartridge::Options.new(console: :snes)) do
      screen :tiled
      image(:square, "#" => :red) { Array.new(24) { "#" * 24 }.join("\n") }
      squares = Array.new(capacity: 60)
      60.times { |i| squares << CrowdedSquare.new((i % 10) * 24, (i / 10) * 32) }
      game_loop {}
    end
  end

  # Forty-five marks 32 wide, nine to a row, each drawing six pixels at each of its ends: more
  # pieces of 8×8 than the 128 rows of the sprite table.
  private def marks_game
    art = Array.new(16) { "#" * 6 + "." * 20 + "#" * 6 }.join("\n")
    compiled_program(options: VBlank::Cartridge::Options.new(console: :snes)) do
      screen :tiled
      image(:mark, "#" => :red, "." => :transparent) { art }
      45.times { |i| sprite :mark, at: [(i % 9) * 26, 8 + ((i / 9) * 24)] }
      game_loop {}
    end
  end

  # Walkers crowd row 40 from the start; ghosts come onto row 100 after sixty passes.
  private def two_crowds_game
    compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:man, "#" => :red) { Array.new(8) { "########" }.join("\n") }
      walkers = Array.new(capacity: 11)
      ghosts = Array.new(capacity: 11)
      11.times do |i|
        walkers << CrowdedWalker.new(i * 8, 40)
        ghosts << CrowdedGhost.new(i * 8, 200)
      end
      passes = 0
      game_loop do
        passes += 1
        ghosts.each { |one| one.y = 100 } if passes == 60
      end
    end
  end
end
