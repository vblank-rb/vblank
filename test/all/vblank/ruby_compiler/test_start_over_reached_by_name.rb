# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A counter a scene reaches by a name.
class ReachedByNameCounter
  attr_accessor :n

  def initialize = @n = 0
end

# A scene that reaches a counter through a constant made while the test runs, a class's field, a class variable or a
# default argument, and so did not make it in its initialize.
class ReachedByNameScene < VBlank::Scene
  @shared = ReachedByNameCounter.new
  @@shared = ReachedByNameCounter.new

  class << self
    attr_reader :shared
  end

  def self.class_variable = @@shared

  def initialize(where, other = ReachedByNameScene.shared)
    @helper = case where
              when :constant then Object.const_get(:REACHED_BY_NAME_COUNTER)
              when :class_field then self.class.shared
              when :class_variable then self.class.class_variable
              else other
              end
  end

  def update = @helper.n += 1
end

# A scene that keeps an Array its class holds, which it did not make.
class ReachedByNameArrayScene < VBlank::Scene
  @counts = [0, 0]

  class << self
    attr_reader :counts
  end

  def initialize = @counts = self.class.counts

  def update = @counts[0] += 1
end

# A part of the game block that keeps a counter its class holds, which its `initialize` did not make.
class ReachedByNamePart
  @shared = ReachedByNameCounter.new

  class << self
    attr_reader :shared
  end

  def initialize = @helper = self.class.shared

  def step = @helper.n += 1
end

# A helper whose class holds the counter it keeps.
class ReachedByNameInner
  @shared = ReachedByNameCounter.new

  class << self
    attr_reader :shared
  end

  def initialize = @counter = self.class.shared

  def step = @counter.n += 1
end

# A part of the game block that makes a helper, whose class holds what it keeps.
class ReachedByNameOuterPart
  def initialize = @inner = ReachedByNameInner.new

  def step = @inner.step
end

# What a scene reaches by a name, and did not make in its `initialize`, is not its own to put back: the game or another
# scene may reach it too, so the build refuses `start_over` and names the field.
class TestStartOverReachedByName < Minitest::Test
  include RubyAnswers

  # A constant, a class's fields and a class variable are state of the whole process.
  runs_on_the_main_ractor!

  def test_a_helper_a_part_reaches_through_its_class_is_refused
    refused("part through its class", /`start_over` or `keep part:` in a game where setup makes a field the game changes \(`@n`\)/, on: :compiled) do
      k = 0
      part :play
      play = ReachedByNamePart.new
      game_loop do
        k += 1
        play.step
        start_over :play if k == 3
      end
    end
  end

  def test_a_helper_of_a_part_reaches_through_its_class_is_refused
    refused("helper of a part through its class", /`start_over` or `keep part:` in a game where setup makes a field the game changes \(`@n`\)/, on: :compiled) do
      k = 0
      part :play
      play = ReachedByNameOuterPart.new
      game_loop do
        k += 1
        play.step
        start_over :play if k == 3
      end
    end
  end

  def test_an_array_a_class_holds_is_refused
    refused("array of the class", /`start_over` or `keep part:` in a game where setup makes a field the game changes|Array the game changes is not held/, on: :compiled) do
      k = 0
      reaching = scene ReachedByNameArrayScene
      game_loop do
        k += 1
        reaching.update
        start_over reaching if k == 3
      end
    end
  end

  %i[class_field class_variable default].each do |where|
    define_method(:"test_a_helper_reached_through_#{where}_is_refused") do
      Object.const_set(:REACHED_BY_NAME_COUNTER, ReachedByNameCounter.new)
      refused("helper through #{where}", /`start_over` or `keep part:` in a game where setup makes a field the game changes \(`@n`\)/, on: :compiled) do
        k = 0
        reaching = scene ReachedByNameScene, where
        game_loop do
          k += 1
          reaching.update
          start_over reaching if k == 3
        end
      end
    ensure
      Object.send(:remove_const, :REACHED_BY_NAME_COUNTER) # rubocop:disable VBlank/ReachAround -- taking away the constant the test made
    end
  end
end
