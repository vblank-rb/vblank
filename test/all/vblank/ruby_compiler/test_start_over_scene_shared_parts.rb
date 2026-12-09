# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A tally two parts of one scene both keep.
class SharedTally
  attr_accessor :n

  def initialize = @n = 0
end

# A part that keeps the tally it is handed and adds to it.
class TallyAdder
  def initialize(tally, by)
    @tally = tally
    @by = by
  end

  def step = @tally.n += @by
end

# A part that is handed another part, as a boss is handed the ship, and reads the tally through it.
class TallyReader
  def initialize(adder, tally)
    @adder = adder
    @tally = tally
  end

  def step
    @adder.step
    @tally.n += 100
  end
end

# A part that declares a routine of its own: the routine's block runs with the part as `self`, and changes its
# fields and the tally it was handed, as a boss does with the ship and the score.
class TallyRoutinePart
  def initialize(game, tally)
    @game = game
    @tally = tally
    @laps = 0
    game.func(:lap) do
      @laps += 1
      @tally.n += @laps
    end
  end

  attr_reader :laps

  def step = @game.call(:lap)
end

# A scene that hands the tally to a part that declares a routine, and to a second part.
class SceneWithRoutinePart < VBlank::Scene
  attr_reader :tally, :routine_part

  def initialize
    @tally = SharedTally.new
    @routine_part = TallyRoutinePart.new(self, @tally)
    @adder = TallyAdder.new(@tally, 10)
  end

  def update
    @routine_part.step
    @adder.step
  end
end

# A scene that makes a tally and hands it to two of its parts, and one part to a third.
class SceneSharingParts < VBlank::Scene
  attr_reader :tally

  def initialize
    @tally = SharedTally.new
    @first = TallyAdder.new(@tally, 1)
    @second = TallyAdder.new(@tally, 10)
    @third = TallyReader.new(@first, @tally)
  end

  def update
    @first.step
    @second.step
    @third.step
  end
end

# Two parts of one scene reaching the same object is the scene's own business: the object is made in the scene's
# `initialize`, so `start_over` on the scene puts it back as `initialize` left it. Only an object the game handed in,
# or one a holder outside the scene reaches, is refused.
class TestStartOverSceneSharedParts < Minitest::Test
  include RubyAnswers

  def test_start_over_a_scene_puts_back_an_object_two_of_its_parts_hold
    agrees("shared tally", reads: %i[m k], passes: 8, on: COMPILER) do
      k = m = 0
      sharing = scene SceneSharingParts
      game_loop do
        k += 1
        sharing.update
        start_over sharing if k == 4
        m = sharing.tally.n
      end
    end
  end

  def test_start_over_a_part_puts_back_an_object_two_parts_of_its_scene_hold
    agrees("shared tally in a part", reads: %i[m k], passes: 8, on: COMPILER) do
      k = m = 0
      part :play
      sharing = scene SceneSharingParts
      game_loop do
        k += 1
        sharing.update
        start_over :play if k == 4
        m = sharing.tally.n
      end
    end
  end

  # The part is the `self` of a block the build keeps (its routine), and the scene alone reaches it.
  def test_start_over_a_scene_puts_back_a_part_that_declares_a_routine_and_shares_the_tally
    agrees("routine part", reads: %i[m k], passes: 8, on: COMPILER) do
      k = m = 0
      owner = scene SceneWithRoutinePart
      game_loop do
        k += 1
        owner.update
        start_over owner if k == 4
        m = owner.tally.n + owner.routine_part.laps
      end
    end
  end

  def test_an_object_a_part_of_the_scene_and_the_game_both_hold_is_still_refused
    refused("shared with the game", /`start_over` or `keep part:` in a game where setup makes a field the game changes \(`@n`\)/, on: :compiled) do
      k = 0
      sharing = scene SceneSharingParts
      keeper = TallyAdder.new(sharing.tally, 5)
      game_loop do
        k += 1
        sharing.update
        keeper.step
        start_over sharing if k == 3
      end
    end
  end
  # A local of the game block that holds the part is another holder: the part's field is not the scene's alone.
  def test_a_part_that_declares_a_routine_and_a_local_of_the_game_also_holds_is_still_refused
    refused("routine part held by a local", /`start_over` or `keep part:` in a game where setup makes a field the game changes, of the object in `held`.*\(`@n`\)/m, on: :compiled) do
      k = 0
      owner = scene SceneWithRoutinePart
      held = owner.routine_part
      game_loop do
        k += 1
        owner.update
        held.step
        start_over owner if k == 3
      end
    end
  end
end
