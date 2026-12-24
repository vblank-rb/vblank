# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A title whose logo bends: the rows from +split+ down slide by a number `update` grows.
class SetupBendTitle < VBlank::Scene
  def initialize(split)
    @slide = 0
    logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
    logo.scroll_each_row { |row| row >= split ? @slide : 0 }
  end

  def update
    @slide += 1
  end
end

# A scene that fills an Array once, in `initialize`, and shows how many it holds.
class SetupFilledOnce < VBlank::Scene
  attr_reader :size

  def initialize
    @trail = Array.new(capacity: 8)
    3.times { |at| @trail << at }
    @size = 0
    sprite :block, at: [40, 40]
  end

  def update
    @size = @trail.length
  end
end

# A scene that puts a sprite in an Array in `initialize`, and counts it on every pass.
class SetupFullFromTheStart < VBlank::Scene
  attr_reader :count

  def initialize
    @count = 0
    @sparks = Array.new(capacity: 2)
    @sparks << SetupSpark.new(40, 40)
  end

  def update
    @count = @sparks.length
  end
end

# A spark drawn as a sprite.
SetupSpark = Struct.new(:x, :y) do
  drawn_as :block
end

# A scene that makes one sprite for each of the +count+ it is handed, as Ruby counts them.
class SetupSpritesByTimes < VBlank::Scene
  attr_reader :made

  def initialize(count)
    @made = 0
    count.times do |at|
      @made += 1
      sprite :block, at: [8 + at * 16, 40]
    end
  end

  def update = nil
end

# The same, counted by the game's own `repeat` over a number the game keeps.
class SetupSpritesByRepeat < VBlank::Scene
  attr_reader :made

  def initialize
    @made = 0
    @count = var(:count, 1) # var: a plain number is still a plain Integer here, and the loop is worked out while building
    repeat(@count) do |at|
      sprite :block, at: [8 + at * 16, 40]
    end
  end

  def update
    @count += 1
  end
end

# A scene whose `initialize` counts a field in the same loop that makes a sprite.
class SetupCountsInSpriteLoop < VBlank::Scene
  attr_reader :made

  def initialize
    @made = 0
    repeat(1) do
      @made += 1
      sprite :block, at: [40, 40]
    end
  end

  def update = nil
end

# What a scene class's `initialize` puts up is there from the scene's first pass, played on the interpreter: a bend that reads the
# scene's own number, an Array filled one time, and an Array of sprites that is full on the first pass.
class TestSceneClassSetup < Minitest::Test
  include RubyAnswers

  RED = VBlank::Graphics::Color.resolve(:red)

  def self.block_picture(game)
    game.instance_eval { image(:block, "#" => :red) { "########\n" * 8 } }
  end

  # The rows of bars of +passes+ passes of a title that bends, at a row above the split and one below it.
  private def bar_rows(passes)
    program = built_program(:compiled) do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      title = scene SetupBendTitle, 40
      game_loop { title.update }
    end
    screen = game_player.run(program, frames: passes).screen
    [10, 60].map { |y| (0...12).map { |x| screen.pixel(x, y).to_i.zero? ? "." : "R" }.join }
  end

  # A bend declared where the scene's parts are made, whose block reads a number `update` changes: asked each row as the screen
  # is drawn, so the rows of the picture slide as the number moves.
  def test_a_bend_declared_in_initialize_follows_the_number_the_scene_changes
    first = bar_rows(2)
    later = bar_rows(5)
    assert_equal "RR......RR..", first.first, "above the split line the bars sit as drawn"
    assert_equal "RR......RR..", later.first
    refute_equal first.last, later.last, "below the split line the bars slid as the scene's number grew"
  end

  # What the scene's Array held after each pass.
  private def sizes_of_a_filled_scene(restart_at)
    sizes = []
    player = game_player
    player.each_vblank { sizes << player[:size] }
    player.run(built_program(:compiled) do
      screen :tiled
      TestSceneClassSetup.block_picture(self)
      size = 0
      step = 0
      filled = scene SetupFilledOnce
      game_loop do
        filled.update
        size = filled.size
        start_over filled if step == restart_at
        step += 1
      end
    end, frames: 9)
    sizes
  end

  def test_an_array_filled_in_initialize_is_filled_one_time_and_start_over_puts_it_back
    sizes = sizes_of_a_filled_scene(5)
    assert_equal [0, 3, 3, 3, 3, 3], sizes.first(6), "filled once, before the scene's first pass"
    assert_equal [0] + ([3] * 8), sizes, "start over puts back the three it was made with, not more"
  end

  def test_an_array_of_sprites_made_in_initialize_is_full_on_the_scenes_first_pass
    counts = []
    player = game_player
    player.each_vblank { counts << player[:seen] }
    player.run(built_program(:compiled) do
      screen :tiled
      TestSceneClassSetup.block_picture(self)
      tiles :ground, "#" => :block
      seen = 0
      background :floor, tiles: :ground, map: "##"
      sparks = scene SetupFullFromTheStart
      game_loop do
        sparks.update
        seen = sparks.count
      end
    end, frames: 4)
    assert_equal [0, 1, 1, 1], counts, "one spark from the first pass on (nothing has run before it)"
  end
  # `initialize` runs one time, while the game is built, and Ruby's `times` counts there: the game changes its number
  # afterwards and the scene still made what it made, as Ruby says.
  def test_a_times_loop_in_initialize_over_a_number_the_game_changes_counts_once
    agrees("times in initialize", reads: %i[m k], passes: 8, on: COMPILER) do
      screen :tiled
      TestSceneClassSetup.block_picture(self)
      k = m = 0
      level = 1
      play = scene SetupSpritesByTimes, level
      game_loop do
        k += 1
        level += 1
        play.update
        m = play.made
      end
    end
  end

  # A `repeat` over a game number would be asked again on each pass of the scene, where Ruby runs `initialize` one time, so
  # the sprites it makes could not be the ones Ruby made: refused where it is written.
  def test_a_repeat_in_initialize_over_a_number_the_game_changes_is_refused
    refused("repeat in initialize", /A test or a loop in the `initialize` of SetupSpritesByRepeat reads a number that the game changes.*put the line in `update`/m, on: :compiled) do
      screen :tiled
      TestSceneClassSetup.block_picture(self)
      play = scene SetupSpritesByRepeat
      game_loop { play.update }
    end
  end
  # A loop that makes a sprite and also changes a field would run again on each pass of the scene, where Ruby ran
  # `initialize` one time (a count of 1 on every pass in Ruby, a count that grows in the game): refused.
  def test_a_loop_in_initialize_that_makes_a_sprite_and_counts_a_field_is_refused
    refused("mixed loop in initialize", /A test or a loop in the `initialize` of SetupCountsInSpriteLoop.*holds a sprite or a background and also a line that changes a number.*outside the test or the loop/m, on: :compiled) do
      screen :tiled
      TestSceneClassSetup.block_picture(self)
      play = scene SetupCountsInSpriteLoop
      game_loop { play.update }
    end
  end
end
