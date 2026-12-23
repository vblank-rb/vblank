# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "all/vblank/builder/test_save_data"

# A sheet of walls the game never changes, on a part that the game does change.
class MemoSheet
  attr_reader :walls, :hits

  def initialize
    @walls = [0, 1, 2]
    @hits = 0
  end

  def hit = @hits += 1
end

# A part that works a number out the first time it is asked: one from the walls, which are known
# while the game is built, and one from its moves, which only the game knows.
class MemoTally
  def initialize(sheet)
    @sheet = sheet
    @moves = 0
  end

  def step = @moves += 1
  def first_wall = @first_wall ||= @sheet.walls.index(2)
  def doubled = @doubled ||= @moves * 2
end

# What a memo or a once makes as the game plays: a number, an object in an object, and an Array.
class MemoCrate
  attr_reader :n

  def initialize(n)
    @n = n
  end
end

class MemoNest
  attr_reader :crate

  def initialize(n)
    @crate = MemoCrate.new(n)
  end
end

class MemoShelf
  attr_reader :counts

  def initialize(n)
    @counts = [n, n]
  end
end

# A part that keeps each the first time it is asked.
class MemoKeeper
  def initialize
    @moves = 0
  end

  def step = @moves += 1
  def moves = @moves
  def box = @box ||= MemoCrate.new(@moves)
  def lid = @lid ||= MemoCrate.new(@moves)
  def rim = @rim ||= MemoCrate.new(@moves)
  def nest = @nest ||= MemoNest.new(@moves)
  def shelf = @shelf ||= MemoShelf.new(@moves)
end

# A part with a method only the part may call, which stops the game where another line calls it.
class MemoBox
  private def hidden = 1
end

# A once that needs no flag answers as Ruby does, and one that needs it keeps it.
class TestMemosAnswerAsRuby < Minitest::Test
  include RubyAnswers

  def test_a_once_that_sets_a_local_of_the_pass_runs_once
    agrees("a once that sets a local", reads: %i[shown], passes: 3) do
      shown = 0
      game_loop do
        n = 1
        once { n = 2 }
        shown = n
      end
    end
  end

  def test_a_memo_whose_answer_is_known_answers_as_ruby_does
    agrees("a known memo", reads: %i[m hits], passes: 3) do
      sheet = MemoSheet.new
      tally = MemoTally.new(sheet)
      m = hits = 0
      game_loop do
        sheet.hit
        hits = sheet.hits
        m = tally.first_wall
      end
    end
  end

  def test_a_known_memo_reached_from_two_lines_answers_as_ruby_does
    agrees("a known memo, two lines", reads: %i[a b], passes: 3) do
      sheet = MemoSheet.new
      tally = MemoTally.new(sheet)
      a = b = passes = 0
      game_loop do
        sheet.hit
        passes += 1
        a = tally.first_wall if passes == 1
        b = tally.first_wall if passes > 1
      end
    end
  end

  def test_a_once_that_stops_the_game_does_not_stop_it_before_the_once_is_reached
    agrees("before the once is reached", reads: %i[m], passes: 1) do
      box = MemoBox.new
      m = 0
      game_loop do
        m += 1
        once { box.hidden } if m > 1
      end
    end
  end

  def test_a_once_that_stops_the_game_stops_it_on_the_pass_that_reaches_it
    stops("a once that calls a private method", /private method/, passes: 3) do
      box = MemoBox.new
      m = 0
      game_loop do
        m += 1
        once { box.hidden } if m > 1
      end
    end
  end

  # The onces that need a flag are found together, so a game with three is built no more often
  # than the three finds that each once runs as the game plays take, plus none for their flags.
  def test_the_flags_the_onces_need_are_found_together
    assert_equal builds_of(onces: 1) + 2, builds_of(onces: 3), "a build for each once that is found, and none more"
  end

  # The same for `||=`, here with memos that keep an object.
  def test_the_flags_the_memos_need_are_found_together
    assert_equal builds_of_memos(memos: 1) + 2, builds_of_memos(memos: 3), "a build for each memo that is found, and none more"
  end

  # How many times a game is built that has +memos+ memos that need a flag.
  private def builds_of_memos(memos:)
    builds = RubyAnswers::Builds.new
    built_program(:compiled) do
      builds << :built
      tally = MemoKeeper.new
      wanted = memos
      m = 0
      game_loop do
        tally.step
        m += tally.box.n
        m += tally.lid.n if wanted > 1
        m += tally.rim.n if wanted > 2
      end
    end
    builds.count
  end

  # How many times a game is built that has +onces+ onces that need a flag.
  private def builds_of(onces:)
    builds = RubyAnswers::Builds.new
    built_program(:compiled) do
      builds << :built
      sheet = MemoSheet.new
      wanted = onces
      m = 0
      game_loop do
        once { sheet.hit }
        once { sheet.hit } if wanted > 1
        once { sheet.hit } if wanted > 2
        m += 1
      end
    end
    builds.count
  end
end

# `saves_keep_everything` and a number kept by `||=` or `once`.
class TestSavesKeepEverythingAndMemos < Minitest::Test
  include SaveDataGames

  private def game_of(&game) = VBlank.game("MEMOS", consoles: [game_console], &game).program(console: game_console)

  # The answer is the same on every pass that asks for it, so there is nothing to keep, not even
  # that it ran.
  def test_a_memo_whose_answer_is_known_keeps_nothing
    program = game_of do
      sheet = MemoSheet.new
      tally = MemoTally.new(sheet)
      m = hits = 0
      save_data(:game) { keep m, hits }
      saves_keep_everything except: %i[sheet_hits]
      game_loop do
        sheet.hit
        hits = sheet.hits
        m = tally.first_wall
      end
    end

    assert program
  end

  def test_a_memo_of_a_number_the_game_works_out_is_asked_for_by_its_name_and_line
    error = assert_raises(ArgumentError) do
      game_of do
        tally = MemoTally.new(MemoSheet.new)
        m = 0
        save_data(:game) { keep m }
        saves_keep_everything
        game_loop do
          tally.step
          m = tally.doubled
        end
      end
    end

    assert_match(/:tally_doubled \(kept by `@doubled \|\|=` at [^)]*test_saves_keep_everything_and_memos\.rb:\d+/, error.message)
  end

  # Once, the value a `once` keeps counted as a local of the pass, so the check never asked for it,
  # and a load could put back that the line ran and leave what it gave at nought.
  def test_the_value_a_once_keeps_is_asked_for
    error = assert_raises(ArgumentError) do
      game_of do
        level = 3
        m = 0
        save_data(:game) { keep level, m }
        saves_keep_everything except: %i[once_ran]
        game_loop do
          level += 1
          m += once { level * 10 }
        end
      end
    end

    assert_match(/:once_answer \(kept by the `once` at /, error.message)
  end

  # The answer may be nil, which a variable beside it says, and that one is asked for too.
  def test_whether_the_value_a_once_keeps_is_nil_is_asked_for
    error = assert_raises(ArgumentError) do
      game_of do
        level = 3
        m = 0
        save_data(:game) { keep level, m }
        saves_keep_everything except: %i[once_ran]
        game_loop do
          level += 1
          given = once { level > 2 ? nil : level }
          m = given || 0
        end
      end
    end

    assert_match(/:once_answer_is_nil \(kept by the `once` at /, error.message)
    assert_match(/nil or false/, error.message)
    refute_match(/write `@name \|\|=/, error.message)
  end

  def test_the_fields_of_an_object_a_memo_keeps_are_asked_for
    error = assert_raises(ArgumentError) do
      game_of do
        tally = MemoKeeper.new
        m = 0
        save_data(:game) { keep m }
        saves_keep_everything
        game_loop do
          tally.step
          m += tally.box.n
        end
      end
    end

    assert_match(/:tally_box_n \(kept by `@box \|\|=` at /, error.message)
  end

  def test_the_fields_of_an_object_in_an_object_a_memo_keeps_are_asked_for
    error = assert_raises(ArgumentError) do
      game_of do
        tally = MemoKeeper.new
        m = 0
        save_data(:game) { keep m }
        saves_keep_everything
        game_loop do
          tally.step
          m += tally.nest.crate.n
        end
      end
    end

    assert_match(/:tally_nest_crate_n \(/, error.message)
  end

  def test_the_array_in_an_object_a_memo_keeps_is_asked_for
    error = assert_raises(ArgumentError) do
      game_of do
        tally = MemoKeeper.new
        m = 0
        save_data(:game) { keep m }
        saves_keep_everything
        game_loop do
          tally.step
          m += tally.shelf.counts[0]
        end
      end
    end

    assert_match(/:tally_shelf_counts_0 \(/, error.message)
  end

  def test_the_fields_of_an_object_a_once_keeps_are_asked_for
    error = assert_raises(ArgumentError) do
      game_of do
        moves = m = 0
        save_data(:game) { keep moves, m }
        saves_keep_everything
        game_loop do
          moves += 1
          got = once { MemoCrate.new(moves) }
          m += got.n
        end
      end
    end

    assert_match(/:once_n \(kept by the `once` at /, error.message)
  end

  def test_the_fields_of_a_kept_object_can_be_left_out
    program = game_of do
      tally = MemoKeeper.new
      m = 0
      save_data(:game) { keep m }
      saves_keep_everything except: %i[tally_moves tally_box_n tally_box_ran]
      game_loop do
        tally.step
        m += tally.box.n
      end
    end

    assert program
  end

  private def boxing
    compiled_program do
      screen :tiled, backdrop: :black
      shown = booted = 0
      part :help
      tally = MemoKeeper.new
      files = save_data(:game) { keep part: :help }
      saves_keep_everything except: %i[shown booted]
      game_loop do
        if booted == 0
          files[0].load
          booted = 1
        end
        tally.step
        shown = tally.box.n if pressed(:a) || pressed(:b)
        files[0].save if pressed(:a)
      end
    end
  end

  def test_an_object_a_memo_keeps_comes_back_from_a_save_after_the_power_goes_off
    store = SaveImage.new
    saved = play(boxing, store, pressing: { 3 => :a })[:shown]
    back = play(boxing, store, pressing: { 5 => :b })

    assert_operator saved, :>, 0
    assert_equal saved, back[:shown]
  end

  private def shelving
    compiled_program do
      screen :tiled, backdrop: :black
      shown = booted = 0
      part :help
      tally = MemoKeeper.new
      files = save_data(:game) { keep part: :help }
      saves_keep_everything except: %i[shown booted]
      game_loop do
        if booted == 0
          files[0].load
          booted = 1
        end
        tally.step
        shown = tally.shelf.counts[1] if pressed(:a) || pressed(:b)
        files[0].save if pressed(:a)
      end
    end
  end

  def test_an_array_in_an_object_a_memo_keeps_comes_back_from_a_save
    store = SaveImage.new
    saved = play(shelving, store, pressing: { 3 => :a })[:shown]
    back = play(shelving, store, pressing: { 5 => :b })

    assert_operator saved, :>, 0
    assert_equal saved, back[:shown]
  end

  private def crating
    compiled_program do
      screen :tiled, backdrop: :black
      shown = booted = 0
      part :help
      moves = 0
      files = save_data(:game) { keep part: :help }
      saves_keep_everything except: %i[shown booted]
      game_loop do
        if booted == 0
          files[0].load
          booted = 1
        end
        moves += 1
        shown = once { MemoCrate.new(moves) }.n if pressed(:a) || pressed(:b)
        files[0].save if pressed(:a)
      end
    end
  end

  def test_an_object_a_once_keeps_comes_back_from_a_save_after_the_power_goes_off
    store = SaveImage.new
    saved = play(crating, store, pressing: { 3 => :a })[:shown]
    back = play(crating, store, pressing: { 5 => :b })

    assert_operator saved, :>, 0
    assert_equal saved, back[:shown]
  end

  private def doubling
    compiled_program do
      screen :tiled, backdrop: :black
      shown = booted = 0
      part :help
      tally = MemoTally.new(MemoSheet.new)
      files = save_data(:game) { keep part: :help }
      saves_keep_everything except: %i[shown booted]
      game_loop do
        if booted == 0
          files[0].load
          booted = 1
        end
        tally.step
        shown = tally.doubled if pressed(:a) || pressed(:b)
        files[0].save if pressed(:a)
      end
    end
  end

  # The moves go on after the save, and the number kept from them does not.
  def test_a_memo_of_a_number_comes_back_from_a_save_after_the_power_goes_off
    store = SaveImage.new
    saved = play(doubling, store, pressing: { 3 => :a })[:shown]
    back = play(doubling, store, pressing: { 5 => :b })

    assert_operator saved, :>, 0
    assert_equal saved, back[:shown]
  end
end
