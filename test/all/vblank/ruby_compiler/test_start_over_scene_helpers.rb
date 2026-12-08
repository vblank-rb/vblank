# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A counter a scene makes for itself.
class SceneHelperCounter
  attr_accessor :n

  def initialize = @n = 0
end

# A helper that makes a helper of its own.
class SceneHelperOuter
  attr_reader :inner

  def initialize
    @inner = SceneHelperCounter.new
    @frames = 0
  end

  def step
    @frames += 1
    @inner.n += @frames
  end
end

# A scene whose initialize makes a helper and keeps it, and whose update changes the helper's field.
class SceneHelperOwner < VBlank::Scene
  attr_reader :helper

  def initialize(by)
    @by = by
    @helper = SceneHelperCounter.new
  end

  def update = @helper.n += @by
end

# A scene whose helper makes a helper.
class SceneHelperChain < VBlank::Scene
  attr_reader :outer

  def initialize = @outer = SceneHelperOuter.new

  def update = @outer.step
end

# A scene given a helper by the game, which changes it in a line of its own.
class SceneHelperGivenTwice < VBlank::Scene
  def initialize(helper) = @helper = helper

  def update = @helper.n += 2
end

# A scene given a helper by the game.
class SceneHelperGiven < VBlank::Scene
  def initialize(helper) = @helper = helper

  def update = @helper.n += 1
end

# An object a scene makes in its initialize and keeps in an instance variable alone is that scene's: `start_over`
# puts its fields back as initialize left them, as it does the scene's own instance variables. Where another
# holder can reach the object, or the game gave it to the scene, the build cannot tell whose it is and refuses.
class TestStartOverSceneHelpers < Minitest::Test
  include RubyAnswers

  def test_start_over_a_scene_puts_back_a_helper_it_made
    agrees("start_over owner", reads: %i[m k], passes: 8, on: COMPILER) do
      k = m = 0
      owner = scene SceneHelperOwner, 3
      game_loop do
        k += 1
        owner.update
        start_over owner if k == 4
        m = owner.helper.n
      end
    end
  end

  def test_start_over_a_part_puts_back_the_helpers_of_the_scenes_made_in_it
    agrees("part :play", reads: %i[kept again k], passes: 8, on: COMPILER) do
      k = kept = again = 0
      before = scene SceneHelperOwner, 5
      part :play
      play = scene SceneHelperOwner, 2
      game_loop do
        k += 1
        k.odd? ? before.update : play.update
        start_over :play if k == 4
        kept = before.helper.n
        again = play.helper.n
      end
    end
  end

  def test_start_over_puts_back_a_helper_of_a_helper
    agrees("start_over chain", reads: %i[m k], passes: 8, on: COMPILER) do
      k = m = 0
      chain = scene SceneHelperChain
      game_loop do
        k += 1
        chain.update
        start_over chain if k == 4
        m = chain.outer.inner.n
      end
    end
  end

  def test_a_helper_the_game_gave_the_scene_is_refused
    refused("given helper", /`start_over` or `keep part:` in a game where setup makes a field the game changes \(`@n`\)/, on: :compiled) do
      k = 0
      given = scene SceneHelperGiven, SceneHelperCounter.new
      game_loop do
        k += 1
        given.update
        start_over given if k == 3
      end
    end
  end

  # Each place the build cannot put back is named in the one refusal.
  def test_every_helper_that_cannot_be_put_back_is_named_at_once
    refused("two given helpers", /2 lines of game code cannot run.*`@n`.*`@n`/m, on: :compiled) do
      k = 0
      first = scene SceneHelperGiven, SceneHelperCounter.new
      second = scene SceneHelperOwner, 1
      third = scene SceneHelperGivenTwice, SceneHelperCounter.new
      game_loop do
        k += 1
        k.odd? ? first.update : second.update
        third.update
        start_over first if k == 3
      end
    end
  end

  def test_a_helper_two_scenes_reach_is_refused
    refused("shared helper", /`start_over` or `keep part:` in a game where setup makes a field the game changes \(`@n`\)/, on: :compiled) do
      k = 0
      owner = scene SceneHelperOwner, 1
      sharing = scene SceneHelperGiven, owner.helper
      game_loop do
        k += 1
        owner.update
        sharing.update
        start_over owner if k == 3
      end
    end
  end
end
