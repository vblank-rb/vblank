# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "random_walker"

# Random games of methods and loops that leave part way (RandomWalker), each held to plain Ruby's
# own answer on every pass. The hand-written cases hold the faults already known; these look for
# the ones nobody thought of.
class TestPlainRubyAnswersRandomMethods < Minitest::Test
  include RubyAnswers

  # Each game is a class loaded from a file as the test runs, which changes the whole process.
  runs_on_the_main_ractor!

  PASSES = 6

  # Seeds that a build once played wrong: a copy of a picked object's number, taken before a loop,
  # went with the loop and was never set.
  SEEDS_ONCE_WRONG = [71, 93, 120, 127, 179, 182, 187, 253].freeze

  # Seeds that only add to what is looked at.
  OTHER_SEEDS = (1..8).to_a.freeze

  # Seeds of the games with empty sides (RandomWalker's `empty_arms:`) that a build once played
  # wrong: a copy of a number was left out though a test with nothing on its first side changed
  # that number on its other side.
  EMPTY_ARM_SEEDS_ONCE_WRONG = [293, 807, 1026].freeze

  # Seeds of the same games that only add to what is looked at. Those left out ask for a part of
  # Ruby the compiler refuses.
  OTHER_EMPTY_ARM_SEEDS = [1, 2, 4, 5, 6, 7, 8, 9].freeze

  # Seeds of the games with jumps (RandomWalker's `jumps:`) that a build once played wrong: a local
  # set before a `break` or a `next` and set again after it kept only the second set.
  JUMP_SEEDS_ONCE_WRONG = [14, 16, 21].freeze

  def test_the_seeds_once_played_wrong
    SEEDS_ONCE_WRONG.each { |seed| check_seed(seed) }
  end

  def test_other_seeds
    OTHER_SEEDS.each { |seed| check_seed(seed) }
  end

  def test_the_seeds_of_empty_sides
    (EMPTY_ARM_SEEDS_ONCE_WRONG + OTHER_EMPTY_ARM_SEEDS).each { |seed| check_seed(seed, empty_arms: true) }
  end

  def test_the_seeds_of_jumps
    JUMP_SEEDS_ONCE_WRONG.each { |seed| check_seed(seed, jumps: true) }
  end

  # The game's file is written where a failure can be read, and left there if it fails.
  private def check_seed(seed, empty_arms: false, jumps: false)
    name = RandomWalker.module_name(seed, empty_arms: empty_arms, jumps: jumps)
    folder = Dir.mktmpdir(name)
    path = File.join(folder, "random_walk_#{seed}.rb")
    File.write(path, RandomWalker.source(seed, empty_arms: empty_arms, jumps: jumps))
    load path
    agrees("seed #{seed}, the game in #{path}", reads: %i[out], passes: PASSES, &Object.const_get(name).game)
    FileUtils.rm_rf(folder)
  end
end
