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

# A part of the game block that makes an Array and a helper in its initialize and changes both.
class SceneHelperPart
  attr_accessor :helper
  attr_reader :marks

  def initialize
    @helper = SceneHelperCounter.new
    @marks = [0, 0]
  end

  def step(by)
    @helper.n += by
    @marks[0] += by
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

# A part that holds the counter it is given and changes it from a routine.
class SceneHelperHolder
  def initialize(held) = @held = held

  def bump = @held.n += 100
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

# A part that is given a counter and reads it in a routine it declares, without keeping it in a field: the
# parameter only carried the counter in.
class SceneHelperReader
  def initialize(game, counter)
    @frames = 0
    game.func(:read_counter) { @frames = counter.n }
  end

  attr_reader :frames
end

# A part that is given a counter and keeps it in a field as well as reading it in a routine.
class SceneHelperKeeper
  def initialize(game, counter)
    @counter = counter
    game.func(:keep_counter) { @frames = counter.n }
  end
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

  # The objects a part of the game block makes in its initialize go back with the part, held by it alone.
  def test_start_over_a_part_puts_back_what_its_initialize_made
    agrees("part's helper and Array", reads: %i[kept n mark k], passes: 8, on: COMPILER) do
      k = kept = n = mark = 0
      before = SceneHelperPart.new
      part :play
      play = SceneHelperPart.new
      game_loop do
        k += 1
        before.step(1)
        play.step(2)
        start_over :play if k == 4
        kept = before.helper.n
        n = play.helper.n
        mark = play.marks[0]
      end
    end
  end

  def test_a_helper_two_parts_reach_is_refused
    refused("helper of two parts", /`start_over` or `keep part:` in a game where setup makes a field the game changes \(`@n`\)/, on: :compiled) do
      k = 0
      part :play
      one = SceneHelperPart.new
      other = SceneHelperPart.new
      other.helper = one.helper
      game_loop do
        k += 1
        one.step(1)
        other.step(1)
        start_over :play if k == 3
      end
    end
  end

  # Another holder that is not a scene or a local of the game block still reaches the helper: a Struct, a Hash, a Set, a
  # block of the game's own (an `each` block or a routine), or a part held in one of those.
  REFUSED_FIELD = /`start_over` or `keep part:` in a game where setup makes a field the game changes \(`@n`\)/

  def test_a_helper_a_struct_of_the_game_block_also_holds_is_refused
    refused("struct local", REFUSED_FIELD, on: :compiled) do
      k = 0
      owner = scene SceneHelperOwner, 1
      box = Struct.new(:h).new(owner.helper)
      game_loop do
        k += 1
        owner.update
        box.h.n += 100
        start_over owner if k == 3
      end
    end
  end

  def test_a_helper_a_hash_of_the_game_block_also_holds_is_refused
    refused("hash local", REFUSED_FIELD, on: :compiled) do
      k = 0
      owner = scene SceneHelperOwner, 1
      table = { counter: owner.helper }
      game_loop do
        k += 1
        owner.update
        table[:counter].n += 100
        start_over owner if k == 3
      end
    end
  end

  def test_a_helper_a_set_of_the_game_block_also_holds_is_refused
    refused("set local", REFUSED_FIELD, on: :compiled) do
      k = 0
      owner = scene SceneHelperOwner, 1
      group = Set[owner.helper]
      game_loop do
        k += 1
        owner.update
        start_over owner if k == 3
      end
    end
  end

  def test_a_helper_a_local_of_an_each_block_also_holds_is_refused
    refused("each block local", REFUSED_FIELD, on: :compiled) do
      k = 0
      owner = scene SceneHelperOwner, 1
      [1].each do
        held = SceneHelperHolder.new(owner.helper)
        func(:bump) { held.bump }
      end
      game_loop do
        k += 1
        owner.update
        call :bump
        start_over owner if k == 3
      end
    end
  end

  # The order of the game's roots does not matter: what the game hands a scene is shared whichever root is met first.
  def test_a_helper_a_part_made_and_a_scene_was_handed_is_refused
    refused("handed after the part", REFUSED_FIELD, on: :compiled) do
      k = 0
      part :play
      owner = SceneHelperPart.new
      sharing = scene SceneHelperGiven, owner.helper
      game_loop do
        k += 1
        owner.step(1)
        sharing.update
        start_over :play if k == 3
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

  # A constructor's parameter that only carried a scene's helper in is not a second holder of it: the helper is
  # still the scene's and goes back with it.
  def test_a_helper_a_part_is_handed_and_only_reads_in_a_routine_goes_back_with_its_scene
    agrees("param read in a routine", reads: %i[m k], passes: 8, on: COMPILER) do
      k = m = 0
      owner = scene SceneHelperOwner, 3
      reader = SceneHelperReader.new(self, owner.helper)
      game_loop do
        k += 1
        owner.update
        call :read_counter
        start_over owner if k == 4
        m = owner.helper.n + reader.frames
      end
    end
  end

  # ...but a part that also keeps the helper in a field is a second holder, as before.
  def test_a_helper_a_part_is_handed_and_keeps_is_refused
    refused("part keeps the helper", REFUSED_FIELD, on: :compiled) do
      k = 0
      owner = scene SceneHelperOwner, 1
      keeper = SceneHelperKeeper.new(self, owner.helper)
      game_loop do
        k += 1
        owner.update
        call :keep_counter
        start_over owner if k == 3
      end
    end
  end
end
