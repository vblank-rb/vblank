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

  def test_the_seeds_once_played_wrong
    SEEDS_ONCE_WRONG.each { |seed| check_seed(seed) }
  end

  def test_other_seeds
    OTHER_SEEDS.each { |seed| check_seed(seed) }
  end

  # The game's file is written where a failure can be read, and left there if it fails.
  private def check_seed(seed)
    name = RandomWalker.module_name(seed)
    folder = Dir.mktmpdir(name)
    path = File.join(folder, "random_walk_#{seed}.rb")
    File.write(path, RandomWalker.source(seed))
    load path
    agrees("seed #{seed}, the game in #{path}", reads: %i[out], passes: PASSES, &Object.const_get(name).game)
    FileUtils.rm_rf(folder)
  end
end
