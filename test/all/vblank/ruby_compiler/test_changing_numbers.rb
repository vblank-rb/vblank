# frozen_string_literal: true

require "test_helper"
require "stringio"

# A menu whose choice the game changes as it plays. `selection` is a reader `attr_reader` made.
class ChangingMenu
  attr_reader :selection

  def initialize = @selection = 2
  def move(by) = @selection += by
end

# A menu whose choice is read through a method with a body, under another name.
class ChangingBodyMenu
  def initialize = @index = 3
  def move(by) = @index += by

  def choice
    @index
  end
end

# A menu whose choice never changes.
class ChangingFixedMenu
  attr_reader :selection

  def initialize = @selection = 5
end

# A part made from a number.
class ChangingBall
  attr_reader :selection

  def initialize(selection:) = @selection = selection
end

# A part that keeps a number it is handed, by position.
class ChangingCounter
  attr_reader :start

  def initialize(start) = @start = start
end

# A part whose `initialize` calls a method that hands a menu's choice on.
class ChangingTracker
  def initialize(menu)
    @menu = menu
    declare
  end

  attr_reader :start

  def declare = @start = ChangingCounter.new(@menu.selection)
end

# A scene made from a menu's choice in its `initialize`.
class ChangingPickScene < VBlank::Scene
  def initialize(menu)
    @menu = menu
    @pick = ChangingCounter.new(@menu.selection)
  end

  def update
    @menu.move(1)
    fill_rect 0, 0, 4, 4, :white if @pick.start > 1
  end
end

# A scene that shows a number its `scene` line hands it.
class ChangingShownScene < VBlank::Scene
  def initialize(score, lives: 3)
    draw_number score, 8, 8, :white
    @lives = lives
    draw_number @lives, 8, 24, :white
  end

  def update = nil
end

# A scene that shows a number its `scene` line hands it by name.
class ChangingKeywordScene < VBlank::Scene
  def initialize(tick:)
    draw_number tick, 8, 8, :white
  end

  def update = nil
end

# A scene handed a number it keeps and never shows.
class ChangingKeptScene < VBlank::Scene
  def initialize(score) = @start = score

  def update = nil
end

# A number a part is handed in setup is kept as Ruby keeps it. Where the game changes the place
# the number was read from, the build says which line and what the part kept.
class TestChangingNumbers < Minitest::Test
  private def build_warnings(&game)
    err = StringIO.new
    VBlank.build("CHANGING", console: :gba, out: StringIO.new, err: err, &game)
    err.string
  end

  def test_a_reader_handed_to_a_part_names_the_line_and_the_number
    said = build_warnings do
      screen :bitmap
      @menu = ChangingMenu.new
      @ball = ChangingBall.new(selection: @menu.selection)
      game_loop do
        @menu.move(1)
        fill_rect 0, 0, 4, 4, :white if @ball.selection > 2
      end
    end

    assert_match(/test_changing_numbers\.rb:\d+/, said)
    assert_match(/`@menu\.selection` is 2/, said)
    assert_match(/keeps 2/, said)
    assert_match(/`@menu\.selection\.dup`/, said)
  end

  def test_a_reader_assigned_to_a_field_is_said
    said = build_warnings do
      screen :bitmap
      @menu = ChangingMenu.new
      @floor = @menu.selection
      game_loop do
        @menu.move(1)
        fill_rect 0, 0, 4, 4, :white if @floor > 2
      end
    end

    assert_match(/`@menu\.selection` is 2/, said)
  end

  def test_a_scene_class_initialize_is_watched_too
    said = build_warnings do
      screen :bitmap
      @menu = ChangingMenu.new
      pick = scene ChangingPickScene, @menu
      game_loop { pick.update }
    end

    assert_match(/`@menu\.selection` is 2/, said)
  end

  def test_a_number_a_scene_is_handed_and_shows_that_the_game_changes_is_said
    said = build_warnings do
      screen :tiled
      score = 0
      lives = 3
      title = scene ChangingShownScene, score, lives: lives
      game_loop do
        score += 1
        lives -= 1
        title.update
      end
    end

    assert_match(/`score` is 0 here/, said)
    assert_match(/The scene made here keeps 0/, said)
    assert_match(/`lives` is 3 here/, said)
    assert_match(/the object that holds it/, said)
  end

  def test_a_number_a_scene_is_handed_by_its_name_alone_is_said
    said = build_warnings do
      screen :tiled
      tick = 0
      title = scene(ChangingKeywordScene, tick:)
      game_loop do
        tick += 1
        title.update
      end
    end

    assert_match(/`tick` is 0 here/, said)
  end

  def test_a_number_a_scene_is_handed_that_stays_or_is_not_shown_says_nothing
    said = build_warnings do
      screen :tiled
      score = 0
      kept = 0
      title = scene ChangingShownScene, score
      other = scene ChangingKeptScene, kept
      game_loop do
        kept += 1
        title.update
        other.update if kept > 100
      end
    end

    refute_match(/the game changes it/, said)
  end

  def test_a_part_whose_initialize_calls_a_method_that_hands_a_number_on_is_said
    said = build_warnings do
      screen :bitmap
      @menu = ChangingMenu.new
      @tracker = ChangingTracker.new(@menu)
      game_loop do
        @menu.move(1)
        fill_rect 0, 0, 4, 4, :white if @tracker.start.start > 2
      end
    end

    assert_match(/`@menu\.selection` is 2/, said)
  end

  def test_a_method_whose_body_reads_a_field_is_said
    said = build_warnings do
      screen :bitmap
      @menu = ChangingBodyMenu.new
      @ball = ChangingBall.new(selection: @menu.choice)
      game_loop do
        @menu.move(1)
        fill_rect 0, 0, 4, 4, :white if @ball.selection > 3
      end
    end

    assert_match(/`@menu\.choice` is 3/, said)
  end

  def test_writing_dup_says_the_start_value_is_meant
    said = build_warnings do
      screen :bitmap
      @menu = ChangingMenu.new
      @ball = ChangingBall.new(selection: @menu.selection.dup)
      game_loop do
        @menu.move(1)
        fill_rect 0, 0, 4, 4, :white if @ball.selection > 2
      end
    end

    refute_match(/is 2/, said)
  end

  def test_a_method_of_rubys_own_handed_on_builds_and_says_nothing
    said = build_warnings do
      screen :bitmap
      @steps = [4, 5]
      @ball = ChangingBall.new(selection: @steps.first)
      game_loop do
        @steps[0] += 1
        fill_rect 0, 0, 4, 4, :white if @ball.selection > 4
      end
    end

    refute_match(/`@steps\.first`/, said)
  end

  def test_a_hand_over_inside_a_block_of_per_frame_code_says_nothing
    said = build_warnings do
      screen :bitmap
      @menu = ChangingMenu.new
      @start = 0
      game_loop do
        @menu.move(1)
        @start = ChangingCounter.new(@menu.selection).start
        fill_rect 0, 0, 4, 4, :white if @start > 2
      end
    end

    refute_match(/`@menu\.selection`/, said)
  end

  def test_a_number_the_game_never_changes_says_nothing
    said = build_warnings do
      screen :bitmap
      @menu = ChangingFixedMenu.new
      @ball = ChangingBall.new(selection: @menu.selection)
      game_loop { fill_rect 0, 0, 4, 4, :white if @ball.selection > 2 }
    end

    refute_match(/`@menu\.selection`/, said)
  end

  def test_a_number_only_compared_in_setup_says_nothing
    said = build_warnings do
      screen :bitmap
      @menu = ChangingMenu.new
      @big = @menu.selection > 1
      @ball = ChangingBall.new(selection: @menu.selection + 1)
      game_loop do
        @menu.move(1)
        fill_rect 0, 0, 4, 4, :white if @big && @ball.selection > 2
      end
    end

    refute_match(/`@menu\.selection`/, said)
  end

  def test_a_number_read_in_per_frame_code_says_nothing
    said = build_warnings do
      screen :bitmap
      @menu = ChangingMenu.new
      game_loop do
        @menu.move(1)
        fill_rect 0, 0, 4, 4, :white if @menu.selection > 2
      end
    end

    refute_match(/`@menu\.selection`/, said)
  end
end
