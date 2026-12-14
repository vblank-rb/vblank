# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A helper whose fields the holders below change.
class HelperQueue
  attr_accessor :items, :frame

  def initialize
    @items = 0
    @frame = 0
  end
end

# A holder that keeps the queue it is handed and changes its fields, with a number of its own.
class HelperHolder
  def initialize(queue, by)
    @queue = queue
    @by = by
    @own = 0
  end

  def step
    @own += 1
    @queue.items += @by
    @queue.frame += 1
  end

  attr_reader :own

  # What the queue holds, as this holder sees it.
  def sees = @queue.items
end

# A scene whose initialize makes a helper on a plain line and hands it to three other helpers.
class SceneQueueOwner < VBlank::Scene
  attr_reader :queue

  def initialize
    queue = HelperQueue.new
    @queue = queue
    @first = HelperHolder.new(queue, 1)
    @second = HelperHolder.new(queue, 10)
    @third = HelperHolder.new(queue, 100)
  end

  def update
    @first.step
    @second.step
    @third.step
  end

  def own_total = @first.own + @second.own + @third.own

  # What the third holder sees of the queue the first holder changes.
  def third_sees = @third.sees
end

# The same, with no reader of the queue, and the holders kept in an Array.
class SceneQueueInList < VBlank::Scene
  def initialize
    queue = HelperQueue.new
    @all = [HelperHolder.new(queue, 1), HelperHolder.new(queue, 10), HelperHolder.new(queue, 100)]
    @queue = queue
  end

  def update = @all.each(&:step)

  def items = @queue.items
end

# A holder reached by name through another holder, as a screen is reached through an animation.
class SceneQueueChain < VBlank::Scene
  attr_reader :queue

  def initialize
    @queue = HelperQueue.new
    @first = HelperHolder.new(@queue, 1)
    @second = HelperHolder.new(@queue, 10)
    @wrapper = HelperWrapper.new(@first, @second, @queue)
  end

  def update = @wrapper.step
end

# A holder of two holders and the queue itself.
class HelperWrapper
  def initialize(first, second, queue)
    @first = first
    @second = second
    @queue = queue
  end

  def step
    @first.step
    @second.step
    @queue.items += 1000
  end
end

# A helper that keeps the blocks it is handed, as a queue of loads keeps what each does, and
# declares a routine of the game for each that calls it, the block a local of that routine.
class HelperActions
  attr_accessor :ran

  def initialize(game)
    @game = game
    @actions = {}
    @ran = 0
  end

  def allocate(key, &action)
    @actions[key] = action
    @game.func(key) { action.call }
  end

  def run(key) = @game.call(key)
end

# A scene whose initialize hands blocks to a helper that keeps them, and keeps other helpers in
# locals the blocks close over.
class SceneQueueWithActions < VBlank::Scene
  attr_reader :queue, :actions

  def initialize
    queue = HelperQueue.new
    @queue = queue
    billboard = @billboard = HelperHolder.new(queue, 1)
    @actions = HelperActions.new(self)
    @actions.allocate(:one) { billboard.step }
    @actions.allocate(:two) { queue.items += 10 }
    @second = HelperHolder.new(queue, 100)
  end

  def update
    @actions.run(:one)
    @actions.run(:two)
    @second.step
  end
end

# A Struct a helper keeps in a frozen Hash, whose number the helper changes: its class's
# `initialize` is Ruby's own.
HelperTouched = Struct.new(:which)

# A helper that keeps one Struct for each name, in a Hash that does not change.
class HelperTouches
  def initialize(names)
    @touched = names.to_h { |name| [name, HelperTouched.new(0)] }.freeze
  end

  def touch(name, which) = @touched.fetch(name).which = which
  def read(name) = @touched.fetch(name).which
end

# A scene whose helper keeps Structs, read by two other helpers.
class SceneTouches < VBlank::Scene
  attr_reader :touches

  def initialize
    @touches = HelperTouches.new(%i[left right])
    @frames = 0
  end

  def update
    @frames += 1
    @touches.touch(:left, @frames)
    @touches.touch(:right, @frames * 2)
  end
end

# A Struct made before any scene, which a scene takes from where the game keeps it (a Ractor's
# own storage stands in for a constant made when a file loads) and so did not make.
HelperLoadedPoint = Struct.new(:x)

# A scene that keeps the Struct made before it, and changes it.
class SceneLoadedStruct < VBlank::Scene
  def initialize = @point = Ractor.current[:helper_loaded_point]
  def update = @point.x += 1
  def value = @point.x
end

# A scene that keeps a block made before it, which changes a number the block closed over.
class SceneLoadedBlock < VBlank::Scene
  def initialize
    @tick = Ractor.current[:helper_loaded_tick]
    @read = Ractor.current[:helper_loaded_read]
  end

  def update = @tick.call
  def value = @read.call
end

class TestStartOverSceneHelperShared < Minitest::Test
  include RubyAnswers

  def test_a_helper_handed_to_three_helpers_goes_back_once
    agrees("queue and three holders", reads: %i[m n k], passes: 9, on: COMPILER) do
      k = m = n = 0
      part :play
      owner = scene SceneQueueOwner
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.queue.items
        n = owner.own_total
      end
    end
  end

  def test_holders_kept_in_an_array
    agrees("holders in an Array", reads: %i[m k], passes: 9, on: COMPILER) do
      k = m = 0
      part :play
      owner = scene SceneQueueInList
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.items
      end
    end
  end

  def test_holders_held_by_a_wrapper
    agrees("wrapper", reads: %i[m k], passes: 9, on: COMPILER) do
      k = m = 0
      part :play
      owner = scene SceneQueueChain
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.queue.items
      end
    end
  end

  # A block a helper keeps is made by the scene's initialize, as the helper is: it goes back
  # with the scene.
  def test_helpers_that_keep_blocks_the_scene_made_go_back
    agrees("blocks kept by a helper", reads: %i[m n k], passes: 9, on: COMPILER) do
      k = m = n = 0
      part :play
      owner = scene SceneQueueWithActions
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.queue.items
        n = owner.queue.frame
      end
    end
  end

  # A Struct's `initialize` is Ruby's own, so the build does not see it run: it is still made by
  # the scene.
  def test_a_struct_a_helper_made_goes_back
    agrees("struct in a frozen Hash", reads: %i[m n k], passes: 9, on: COMPILER) do
      k = m = n = 0
      part :play
      owner = scene SceneTouches
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.touches.read(:left)
        n = owner.touches.read(:right)
      end
    end
  end

  # One object, however many hold it: after the part goes back, what one holder changes the
  # others see.
  def test_a_change_through_one_holder_is_seen_through_another_after_start_over
    agrees("identity", reads: %i[seen m k], passes: 9, on: COMPILER) do
      k = seen = m = 0
      part :play
      owner = scene SceneQueueOwner
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        seen = owner.third_sees
        m = owner.queue.items
      end
    end
  end

  # An object a local of the game block also holds is held from outside the part, and is
  # refused: putting it back would change what that holder sees, which the build cannot tell
  # is meant.
  def test_a_helper_a_local_of_the_game_block_also_holds_is_refused
    refused("also held by the game", /where setup makes a field the game changes \(`@items`\)/, on: :compiled) do
      k = 0
      part :play
      owner = scene SceneQueueOwner
      outside = [owner.queue]
      game_loop do
        k += 1
        owner.update
        outside[0].items += 1
        start_over :play if k == 3
      end
    end
  end

  # Ruby keeps the number: the Struct is made before the scene, not by it, so `start_over`
  # leaves it.
  # The build cannot tell what the scene did not make, and refuses in place of answering 0.
  def test_a_struct_made_before_the_scene_is_refused
    refused("struct made before", /where setup makes a field the game changes \(`x`\)/, on: :compiled) do
      k = m = 0
      Ractor.current[:helper_loaded_point] = HelperLoadedPoint.new(0)
      part :play
      owner = scene SceneLoadedStruct
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.value
      end
    end
  end

  # A block made before the scene is not the scene's, and what it closed over is the game
  # block's, above the part: it stays.
  def test_a_block_made_before_the_scene_leaves_what_it_closed_over
    agrees("block made before", reads: %i[m k], passes: 9, on: COMPILER) do
      k = m = 0
      held = HelperQueue.new
      Ractor.current[:helper_loaded_tick] = -> { held.items += 1 }
      Ractor.current[:helper_loaded_read] = -> { held.items }
      part :play
      owner = scene SceneLoadedBlock
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.value
      end
    end
  end
end
