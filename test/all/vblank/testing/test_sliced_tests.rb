# frozen_string_literal: true

require "test_helper"

# A game's tests build the smallest slice that holds what they ask about, and a few end-to-end tests
# in test/whole/ build the whole game (VBlank::Testing::SlicedTests). `sliced_from { game }` in the
# game's test helper says where the whole game comes from, `slice :name` in a test class names its
# slice, and `sliced_game` is that slice. The folder decides which kind a test is, and each
# declaration refuses the folder it does not belong in.
class TestSlicedTests < Minitest::Test
  # The test's file is the one a declaration reads its folder from. A path under test/whole/ is a
  # whole-game test's, and the code here is evaluated as if it were written there.
  WHOLE_FILE = "/game/test/whole/test_end_to_end.rb"
  SLICE_FILE = "/game/test/fields/test_red_field.rb"

  SLICES = {
    red_board: { features: %i[opening red_field] },
    blue_board: { features: %i[opening blue_field] },
    floor_two: { settings: { floor: 2 } }
  }.freeze

  # A game with an opening and two boards, a floor setting and nothing else to play.
  def self.game
    VBlank.game("BOARDS", consoles: %i[gba gbc snes genesis ps1 dos], slices: SLICES,
                          features: { opening: [], red_field: [], blue_field: [] }) do
      screen :bitmap
      floor = setting(:floor, 1)
      opening = 1 if feature?(:opening)
      red = 1 if feature?(:red_field)
      blue = 1 if feature?(:blue_field)
      game_loop do
        wait_vblank
        # Writes, so that each is a number the game keeps and a build says which of them it holds.
        floor += 1 if pressed(:a)
        if feature?(:opening)
          opening += 1 if pressed(:a)
        end
        if feature?(:red_field)
          red += 1 if pressed(:a)
        end
        if feature?(:blue_field)
          blue += 1 if pressed(:a)
        end
      end
    end
  end

  # Every call of the helper's maker, a line each, which the tests below count to see how often the
  # whole game was made.
  MAKER_CALLS = File.join(Dir.tmpdir, "vblank-test-sliced-maker-calls-84363").freeze

  # A test class of a game whose helper said `sliced_from { game }`. The helpers that write the
  # blocks are class methods, so a block's own `self` is this class, which a Ractor can share (a
  # game's helper writes its block in a class or a module, as it does).
  def self.made_test_class(&body)
    base = Class.new { include VBlank::Testing }
    base.sliced_from { TestSlicedTests.game }
    Class.new(base, &body)
  end

  # The same, for a helper whose maker adds a setting to every build of the game.
  def self.made_test_class_with_a_setting_always_given
    base = Class.new { include VBlank::Testing }
    base.sliced_from { TestSlicedTests.game.with_settings(floor: 3) }
    Class.new(base)
  end

  # The same, for a helper whose maker leaves a line in MAKER_CALLS each time it is run.
  def self.made_test_class_that_counts_its_maker
    base = Class.new { include VBlank::Testing }
    base.sliced_from { TestSlicedTests.counting_game }
    Class.new(base)
  end

  # A maker that reads a local variable, which a test in a Ractor could not read.
  def self.sliced_from_a_block_reading_a_local(klass)
    held = []
    klass.sliced_from { held }
  end

  private def new_test_class(&body) = self.class.made_test_class(&body)
  private def new_test_class_with_fixed_setting = self.class.made_test_class_with_a_setting_always_given

  def self.counting_game
    File.write(MAKER_CALLS, "made\n", mode: "a")
    game
  end

  # +code+ evaluated as the file +path+ writes it, with +klass+ the class it declares in.
  private def written_in(path, klass, code) = klass.class_eval(code, path, 1)

  private def source_of(handle) = VBlank::IR::Dump.source(handle.program(console: :gba))

  def test_a_slice_test_plays_the_slice_it_names
    klass = new_test_class
    written_in(SLICE_FILE, klass, "slice :red_board")

    assert_equal source_of(self.class.game.slice(:red_board)), source_of(klass.new.sliced_game)
  end

  def test_a_slice_test_plays_the_features_it_names
    klass = new_test_class
    written_in(SLICE_FILE, klass, "slice features: %i[opening blue_field]")

    assert_equal source_of(self.class.game.with_features(:opening, :blue_field)), source_of(klass.new.sliced_game)
  end

  def test_slices_named_together_are_built_together
    klass = new_test_class
    written_in(SLICE_FILE, klass, "slice :red_board, :floor_two")

    assert_equal source_of(self.class.game.slice(:red_board, :floor_two)), source_of(klass.new.sliced_game)
  end

  def test_the_slice_is_built_once_for_every_test_of_the_class
    klass = new_test_class
    written_in(SLICE_FILE, klass, "slice :red_board")

    assert_same klass.new.sliced_game, klass.new.sliced_game
  end

  def test_a_class_takes_the_slice_of_its_parent_unless_it_names_its_own
    parent = new_test_class
    written_in(SLICE_FILE, parent, "slice :red_board")
    child = Class.new(parent)
    other = Class.new(parent)
    written_in(SLICE_FILE, other, "slice :blue_board")

    assert_equal source_of(self.class.game.slice(:red_board)), source_of(child.new.sliced_game)
    assert_equal source_of(self.class.game.slice(:blue_board)), source_of(other.new.sliced_game)
  end

  def test_the_slice_plays_on_the_runs_lowering
    klass = new_test_class
    written_in(SLICE_FILE, klass, "slice :red_board")
    program = klass.new.sliced_game.program(console: game_console)

    assert_equal 1, game_player.run(program, frames: 2)[:red]
  end

  def test_a_whole_game_test_plays_the_whole_game
    klass = new_test_class
    written_in(WHOLE_FILE, klass, "whole_game")

    assert_equal source_of(self.class.game), source_of(klass.new.whole_game)
    refute_predicate klass.new.whole_game, :cut?
  end

  def test_whole_game_is_refused_outside_test_whole
    klass = new_test_class
    error = assert_raises(ArgumentError) { written_in(SLICE_FILE, klass, "whole_game") }

    assert_match(/test\/whole/, error.message)
  end

  def test_slice_is_refused_in_test_whole
    klass = new_test_class
    error = assert_raises(ArgumentError) { written_in(WHOLE_FILE, klass, "slice :red_board") }

    assert_match(/test\/whole/, error.message)
    assert_match(/slice/, error.message)
  end

  def test_a_class_cannot_be_both
    sliced = new_test_class
    written_in(SLICE_FILE, sliced, "slice :red_board")
    whole = new_test_class
    written_in(WHOLE_FILE, whole, "whole_game")

    assert_raises(ArgumentError) { written_in(WHOLE_FILE, sliced, "whole_game") }
    assert_raises(ArgumentError) { written_in(SLICE_FILE, whole, "slice :red_board") }
  end

  def test_the_whole_game_is_refused_from_a_slice_test
    klass = new_test_class
    written_in(SLICE_FILE, klass, "slice :red_board")

    error = assert_raises(ArgumentError) { klass.new.whole_game }

    assert_match(/test\/whole/, error.message)
  end

  def test_the_whole_game_is_refused_from_a_test_that_names_neither
    error = assert_raises(ArgumentError) { new_test_class.new.whole_game }

    assert_match(/test\/whole/, error.message)
  end

  def test_a_slice_is_refused_from_a_whole_game_test
    klass = new_test_class
    written_in(WHOLE_FILE, klass, "whole_game")

    assert_raises(ArgumentError) { klass.new.sliced_game }
  end

  def test_a_test_that_names_no_slice_is_told_to_name_one
    error = assert_raises(ArgumentError) { new_test_class.new.sliced_game }

    assert_match(/slice :/, error.message)
  end

  # The game is made when the class is written, so what cannot be built is refused there and not by
  # the first test.
  def test_slices_that_come_to_the_whole_game_are_refused
    klass = new_test_class
    error = assert_raises(ArgumentError) do
      written_in(SLICE_FILE, klass, "slice features: %i[opening red_field blue_field]")
    end

    assert_match(/whole game/, error.message)
    assert_match(/test\/whole/, error.message)
  end

  def test_a_slice_is_the_whole_game_when_it_builds_what_the_helpers_game_builds
    klass = new_test_class_with_fixed_setting
    assert_raises(ArgumentError) { written_in(SLICE_FILE, klass, "slice features: %i[opening red_field blue_field]") }
  end

  def test_a_helper_that_always_gives_a_setting_is_the_whole_game_with_that_setting
    klass = new_test_class_with_fixed_setting
    written_in(SLICE_FILE, klass, "slice :red_board")
    whole = Class.new(klass)
    written_in(WHOLE_FILE, whole, "whole_game")

    assert_equal source_of(self.class.game.with_settings(floor: 3).slice(:red_board)), source_of(klass.new.sliced_game)
    assert_equal source_of(self.class.game.with_settings(floor: 3)), source_of(whole.new.whole_game)
  end

  def test_only_the_whole_game_test_gets_the_handle_that_is_kept_as_the_whole_game
    sliced = new_test_class
    written_in(SLICE_FILE, sliced, "slice :red_board")
    whole = new_test_class
    written_in(WHOLE_FILE, whole, "whole_game")

    assert_predicate whole.new.whole_game, :marked_whole?
    refute_predicate sliced.new.sliced_game, :marked_whole?
  end

  def test_a_slice_the_game_does_not_name_is_refused_with_the_ones_it_does
    klass = new_test_class
    error = assert_raises(ArgumentError) { written_in(SLICE_FILE, klass, "slice :dungeon") }

    assert_match(/red_board/, error.message)
  end

  def test_a_game_with_no_sliced_from_is_told_where_to_write_it
    klass = Class.new { include VBlank::Testing }
    error = assert_raises(ArgumentError) { written_in(SLICE_FILE, klass, "slice :red_board") }

    assert_match(/sliced_from/, error.message)
  end

  # A maker a test in a Ractor cannot share is refused where it is written, in words that say what
  # to do, and not by Ruby's own error in the first test that runs in a Ractor.
  def test_a_maker_that_cannot_be_shared_is_refused_when_declared
    klass = Class.new { include VBlank::Testing }
    error = assert_raises(ArgumentError) { self.class.sliced_from_a_block_reading_a_local(klass) }

    assert_match(/constant/, error.message)
    assert_match(/method/, error.message)
  end

  # The whole game is made once, where the class is written, and every test in a Ractor reads that
  # one: the maker is a block that reads a file in a game's helper, and each Ractor would make the
  # game again.
  def test_the_whole_game_is_made_once_and_shared_with_the_tests_in_ractors
    File.delete(MAKER_CALLS) if File.exist?(MAKER_CALLS)
    klass = self.class.made_test_class_that_counts_its_maker
    written_in(SLICE_FILE, klass, "slice :red_board")
    here = klass.new.sliced_game

    seen = Array.new(3) { Ractor.new(klass) { |declared| declared.new.sliced_game.object_id } }.map(&:value)

    assert_equal [here.object_id] * 3, seen
    assert_equal ["made"], File.readlines(MAKER_CALLS, chomp: true)
  ensure
    File.delete(MAKER_CALLS) if File.exist?(MAKER_CALLS)
  end
  def test_slice_takes_names_or_features_and_not_both
    klass = new_test_class

    assert_raises(ArgumentError) { written_in(SLICE_FILE, klass, "slice :red_board, features: %i[opening]") }
    assert_raises(ArgumentError) { written_in(SLICE_FILE, klass, "slice") }
  end
end
