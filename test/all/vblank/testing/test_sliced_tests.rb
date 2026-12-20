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
      var :floor, setting(:floor, 1)
      var :opening, 1 if feature?(:opening)
      var :red, 1 if feature?(:red_field)
      var :blue, 1 if feature?(:blue_field)
      game_loop { wait_vblank }
    end
  end

  # A test class of a game whose helper said `sliced_from { game }`.
  private def test_class(&body)
    base = Class.new { include VBlank::Testing }
    base.sliced_from { TestSlicedTests.game }
    Class.new(base, &body)
  end

  # +code+ evaluated as the file +path+ writes it, with +klass+ the class it declares in.
  private def written_in(path, klass, code) = klass.class_eval(code, path, 1)

  private def source_of(handle) = VBlank::IR::Dump.source(handle.program(console: :gba))

  def test_a_slice_test_plays_the_slice_it_names
    klass = test_class
    written_in(SLICE_FILE, klass, "slice :red_board")

    assert_equal source_of(self.class.game.slice(:red_board)), source_of(klass.new.sliced_game)
  end

  def test_a_slice_test_plays_the_features_it_names
    klass = test_class
    written_in(SLICE_FILE, klass, "slice features: %i[opening blue_field]")

    assert_equal source_of(self.class.game.with_features(:opening, :blue_field)), source_of(klass.new.sliced_game)
  end

  def test_slices_named_together_are_built_together
    klass = test_class
    written_in(SLICE_FILE, klass, "slice :red_board, :floor_two")

    assert_equal source_of(self.class.game.slice(:red_board, :floor_two)), source_of(klass.new.sliced_game)
  end

  def test_the_slice_is_built_once_for_every_test_of_the_class
    klass = test_class
    written_in(SLICE_FILE, klass, "slice :red_board")

    assert_same klass.new.sliced_game, klass.new.sliced_game
  end

  def test_a_class_takes_the_slice_of_its_parent_unless_it_names_its_own
    parent = test_class
    written_in(SLICE_FILE, parent, "slice :red_board")
    child = Class.new(parent)
    other = Class.new(parent)
    written_in(SLICE_FILE, other, "slice :blue_board")

    assert_equal source_of(self.class.game.slice(:red_board)), source_of(child.new.sliced_game)
    assert_equal source_of(self.class.game.slice(:blue_board)), source_of(other.new.sliced_game)
  end

  def test_the_slice_plays_on_the_runs_lowering
    klass = test_class
    written_in(SLICE_FILE, klass, "slice :red_board")
    program = klass.new.sliced_game.program(console: game_console)

    assert_equal 1, game_player.run(program, frames: 2)[:red]
  end

  def test_a_whole_game_test_plays_the_whole_game
    klass = test_class
    written_in(WHOLE_FILE, klass, "whole_game")

    assert_equal source_of(self.class.game), source_of(klass.new.whole_game)
    refute_predicate klass.new.whole_game, :cut?
  end

  def test_whole_game_is_refused_outside_test_whole
    klass = test_class
    error = assert_raises(ArgumentError) { written_in(SLICE_FILE, klass, "whole_game") }

    assert_match(/test\/whole/, error.message)
  end

  def test_slice_is_refused_in_test_whole
    klass = test_class
    error = assert_raises(ArgumentError) { written_in(WHOLE_FILE, klass, "slice :red_board") }

    assert_match(/test\/whole/, error.message)
    assert_match(/slice/, error.message)
  end

  def test_a_class_cannot_be_both
    sliced = test_class
    written_in(SLICE_FILE, sliced, "slice :red_board")
    whole = test_class
    written_in(WHOLE_FILE, whole, "whole_game")

    assert_raises(ArgumentError) { written_in(WHOLE_FILE, sliced, "whole_game") }
    assert_raises(ArgumentError) { written_in(SLICE_FILE, whole, "slice :red_board") }
  end

  def test_the_whole_game_is_refused_from_a_slice_test
    klass = test_class
    written_in(SLICE_FILE, klass, "slice :red_board")

    error = assert_raises(ArgumentError) { klass.new.whole_game }

    assert_match(/test\/whole/, error.message)
  end

  def test_the_whole_game_is_refused_from_a_test_that_names_neither
    error = assert_raises(ArgumentError) { test_class.new.whole_game }

    assert_match(/test\/whole/, error.message)
  end

  def test_a_slice_is_refused_from_a_whole_game_test
    klass = test_class
    written_in(WHOLE_FILE, klass, "whole_game")

    assert_raises(ArgumentError) { klass.new.sliced_game }
  end

  def test_a_test_that_names_no_slice_is_told_to_name_one
    error = assert_raises(ArgumentError) { test_class.new.sliced_game }

    assert_match(/slice :/, error.message)
  end

  def test_slices_that_come_to_the_whole_game_are_refused
    klass = test_class
    written_in(SLICE_FILE, klass, "slice features: %i[opening red_field blue_field]")

    error = assert_raises(ArgumentError) { klass.new.sliced_game }

    assert_match(/whole game/, error.message)
    assert_match(/test\/whole/, error.message)
  end

  def test_a_slice_the_game_does_not_name_is_refused_with_the_ones_it_does
    klass = test_class
    written_in(SLICE_FILE, klass, "slice :dungeon")

    error = assert_raises(ArgumentError) { klass.new.sliced_game }

    assert_match(/red_board/, error.message)
  end

  def test_a_game_with_no_sliced_from_is_told_where_to_say_it
    klass = Class.new { include VBlank::Testing }
    written_in(SLICE_FILE, klass, "slice :red_board")

    error = assert_raises(ArgumentError) { klass.new.sliced_game }

    assert_match(/sliced_from/, error.message)
  end

  def test_slice_takes_names_or_features_and_not_both
    klass = test_class

    assert_raises(ArgumentError) { written_in(SLICE_FILE, klass, "slice :red_board, features: %i[opening]") }
    assert_raises(ArgumentError) { written_in(SLICE_FILE, klass, "slice") }
  end
end
