# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

HandedPoint = Struct.new(:x)

# Keeps a Struct and an Array that are there before any scene runs. A constant would do in a game,
# and a test file's are frozen (Testing::InRactors::FrozenConstants).
class HandedLoaded
  class << self
    attr_accessor :point

    def row = @row

    def load!
      @point = HandedPoint.new(1)
      @row = [7, 7]
    end
  end
end

# Hands them on: the Array by a method with a body, the Struct by a reader.
class HandedOn
  attr_reader :point, :row

  def initialize
    @point = HandedLoaded.point
    @row = HandedLoaded.row
  end
end

# The same, found by a class method and by a default of a parameter.
class HandedByMethods
  def self.shared = HandedLoaded.point

  attr_reader :point, :row

  def initialize(row = HandedLoaded.row)
    @point = HandedByMethods.shared
    @row = row
  end
end

# Keeps what it is handed.
class HandedHolder
  attr_reader :held

  def initialize(held) = @held = held
end

# `start_over` puts back what a scene's `||=` made. What the objects it made were handed was there
# before: Ruby makes the scene's object again and hands it the same Struct, with the numbers the
# game left in it. So the build refuses to put that back (Places#note_once_made).
class TestStartOverWhatAOnceWasHanded < Minitest::Test
  include RubyAnswers

  # A class's instance variables belong to the Ractor that made the class.
  runs_on_the_main_ractor!

  FIELD = /where setup makes a field the game changes \(`x`\)/
  ARRAY = /where an Array the game changes is not held by one local of the game block/

  def setup
    super
    HandedLoaded.load!
  end

  def test_a_struct_kept_by_a_class_is_refused
    refused("a Struct a class keeps", FIELD) do
      passes = 0
      mode = :play
      scene :play do
        @play ||= HandedOn.new
        @play.point.x += 1
        passes += 1
        start_over :play if passes == 3
      end
      game_loop { call mode }
    end
  end

  def test_an_array_kept_by_a_class_is_refused
    refused("an Array a class keeps", ARRAY) do
      passes = 0
      mode = :play
      scene :play do
        @play ||= HandedOn.new
        @play.row[0] += 1
        passes += 1
        start_over :play if passes == 3
      end
      game_loop { call mode }
    end
  end

  def test_a_struct_a_class_method_hands_on_is_refused
    refused("a Struct of a class method", FIELD) do
      passes = 0
      mode = :play
      scene :play do
        @play ||= HandedByMethods.new
        @play.point.x += 1
        passes += 1
        start_over :play if passes == 3
      end
      game_loop { call mode }
    end
  end

  def test_an_array_a_default_of_a_parameter_hands_on_is_refused
    refused("an Array of a default", ARRAY) do
      passes = 0
      mode = :play
      scene :play do
        play = once { HandedByMethods.new }
        play.row[0] += 1
        passes += 1
        start_over :play if passes == 3
      end
      game_loop { call mode }
    end
  end

  # A line of the setting up made the Struct, and a method of the game block's hands it on.
  def test_a_struct_setup_made_is_refused
    refused("a Struct of the game block's own", /`start_over` or `keep part:` in a game/) do
      @point = HandedPoint.new(5)
      def self.shared_point = @point
      passes = 0
      mode = :play
      scene :play do
        @play ||= HandedHolder.new(shared_point)
        @play.held.x += 1
        passes += 1
        start_over :play if passes == 3
      end
      game_loop { call mode }
    end
  end
end
