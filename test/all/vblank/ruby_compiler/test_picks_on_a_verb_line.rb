# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "all/vblank/ruby_compiler/test_reading_verbs"

# A test that changes the place the argument before it reads. +by_name+ keeps each in a local first.
class PickAfterItsArgument < VBlank::Scene
  def initialize(by_name)
    @by_name = by_name
    @at = 8
    @k = 0
  end

  def nxt
    @k += 2
    @at += 4
  end

  def update
    if @by_name
      at = nxt
      tall = @k > 9 ? 4 : 8
      fill_rect at, 8, 2, tall, :white
    else
      fill_rect(self.nxt, 8, 2, @k > 9 ? 4 : 8, :white) # rubocop:disable Style/RedundantSelf -- the shape held
    end
  end
end

# A test that reads what the call that gives the receiver changes.
class PickAfterItsReceiver < VBlank::Scene
  def initialize(by_name)
    @by_name = by_name
    @dir = -1
    image :pick_right, "#" => :white, "." => :black do "#.......\n" * 8 end
    image :pick_left, "#" => :white, "." => :black do ".......#\n" * 8 end
    @hero = sprite :pick_hero, at: [40, 8], facing: { right: :pick_right, left: :pick_left }
    @turns = 0
  end

  def turned
    @turns += 1
    @dir = @turns % 8 < 4 ? 1 : -1
    @hero
  end

  def update
    if @by_name
      hero = turned
      way = @dir > 0 ? :right : :left
      hero.face way
    else
      self.turned.face(@dir > 0 ? :right : :left) # rubocop:disable Style/RedundantSelf -- the shape held
    end
  end
end

# A receiver that is a call of a call, each counting how often it runs.
class PickOnAPondFish < VBlank::Scene
  def initialize(by_name)
    @by_name = by_name
    @n = 0
    @asked = 0
    image :pond_right, "#" => :white, "." => :black do "#.......\n" * 8 end
    image :pond_left, "#" => :white, "." => :black do ".......#\n" * 8 end
    @fish = sprite :pond_fish, at: [40, 8], facing: { right: :pond_right, left: :pond_left }
  end

  def pond
    @asked += 1
    self
  end

  def fish
    @asked += 1
    @fish
  end

  def update
    @n += 1
    if @by_name
      one = pond.fish
      way = @n % 8 < 4 ? :right : :left
      one.face way
    else
      self.pond.fish.face(@n % 8 < 4 ? :right : :left) # rubocop:disable Style/RedundantSelf -- the shape held
    end
    fill_rect @asked, 24, 2, 4, :white
  end
end

# A block given by `yield` as the test.
class PickByYield < VBlank::Scene
  def initialize(by_name)
    @by_name = by_name
    @at = 8
  end

  def painted
    if @by_name
      at = @at
      tall = yield ? 4 : 8
      fill_rect at, 8, 2, tall, :white
    else
      fill_rect @at, 8, 2, yield ? 4 : 8, :white
    end
  end

  def update
    painted { (@at += 4) > 40 }
  end
end

class PickBySuperBase < VBlank::Scene
  def initialize(by_name)
    @by_name = by_name
    @at = 8
  end

  def tall?
    @at += 4
    @at > 40
  end
end

# `super` as the test.
class PickBySuper < PickBySuperBase
  def tall?
    if @by_name
      at = @at
      tall = super ? 4 : 8
      fill_rect at, 8, 2, tall, :white
    else
      fill_rect @at, 8, 2, super ? 4 : 8, :white
    end
  end

  def update
    tall?
  end
end

# A pick written on a verb's line does what Ruby does: the receiver and the arguments in the order
# written, each once. Each case is held to the same game with each kept in a local first.
class TestPicksOnAVerbLine < Minitest::Test
  include RubyAnswers
  include ReadingVerbsPictures

  AREA = [0, 8, 96, 24].freeze

  def test_the_argument_before_a_test_is_worked_out_first
    assert_the_line_shows_as_the_locals(PickAfterItsArgument)
  end

  def test_the_receiver_is_worked_out_before_the_test
    assert_the_line_shows_as_the_locals(PickAfterItsReceiver)
  end

  def test_a_receiver_that_is_a_call_runs_once
    assert_the_line_shows_as_the_locals(PickOnAPondFish)
  end

  def test_a_block_as_the_test_runs_after_what_the_line_reads_before_it
    assert_the_line_shows_as_the_locals(PickByYield)
  end

  def test_super_as_the_test_runs_after_what_the_line_reads_before_it
    assert_the_line_shows_as_the_locals(PickBySuper)
  end

  def test_a_lambda_in_the_test_that_writes_a_local_read_earlier_runs_after_the_read
    answer = proc do
      screen :bitmap
      m = 1
      bump = -> { (m += 5) > 40 }
      game_loop do
        at = m
        tall = bump.call ? 4 : 8
        fill_rect at, 8, 2, tall, :white
      end
    end
    game = proc do
      screen :bitmap
      m = 1
      bump = -> { (m += 5) > 40 }
      game_loop { fill_rect m, 8, 2, bump.call ? 4 : 8, :white }
    end
    shows_alike(AREA, answer, game)
  end

  private def assert_the_line_shows_as_the_locals(part)
    shows_alike(AREA, game_of(part, true), game_of(part, false))
  end

  private def game_of(part, by_name)
    proc do
      screen :bitmap
      shown = scene part, by_name
      game_loop { shown.update }
    end
  end
end
