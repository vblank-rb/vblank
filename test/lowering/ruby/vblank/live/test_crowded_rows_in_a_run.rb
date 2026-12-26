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
    assert_match(/:man0 \(1 sprite piece\)/, said)
    assert_match(/pieces there\. To fix this/, said)
    assert_match(/Make a wide picture narrower/, said)
  end

  def test_a_row_at_the_limit_says_nothing
    assert_empty played(men_game(:gbc, rows: { 40 => 10 }), frames: 10)
  end

  # A game that accepts its crowded rows is told nothing as it plays either.
  def test_a_game_that_allows_crowded_rows_says_nothing
    assert_empty played(men_game(:gbc, rows: { 40 => 11 }, allowed: true), frames: 10)
  end

  def test_the_super_nintendo_counts_its_strips
    said = played(men_game(:snes, rows: { 40 => 18 }, wide: 16, tall: 16), frames: 10)

    assert_equal 1, said.lines.size, said
    assert_match(/holds 36 strips of sprites\..*A Super Nintendo draws 34 strips on one row\./, said)
    assert_match(/see-through pixels between them/, said)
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
    assert_match(/two sprites, each 8 pixels wide, one for each end of :mark/, said)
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

  private def played(game, frames:)
    err = StringIO.new
    VBlank::Live::Session.new(game, uncapped: true, err: err).play(headless(frames))
    err.string
  end

  private def headless(frames) = VBlank::Live::Headless.new(frames: frames)

  # +rows+ sprites of +wide+ by +tall+ pixels, by the row they stand on.
  private def men_game(console, rows:, wide: 8, tall: 8, allowed: false)
    art = Array.new(tall) { "#" * wide }.join("\n")
    compiled_program(options: VBlank::Cartridge::Options.new(console: console)) do
      screen :tiled, allow_crowded_rows: allowed
      image(:man, "#" => :red) { art }
      number = 0
      rows.each do |row, count|
        count.times do |i|
          sprite :"man#{number}", image: :man, at: [(i * wide) % 160, row]
          number += 1
        end
      end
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
