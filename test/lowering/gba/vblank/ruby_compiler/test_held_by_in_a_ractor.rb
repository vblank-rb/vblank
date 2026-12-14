# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a Ractor asks Ruby about constants while a game builds (Ruby bug 22622, see HeldBy):
# no constant is asked about, and the game it builds is the one the main Ractor builds.
class TestHeldByInARactor < Minitest::Test
  runs_on_the_main_ractor!

  # A frozen table, which a Ractor can read, as a game's table of numbers is.
  HELD_BY_RACTOR_TABLE = [5, 6, 7].freeze

  # Counts the calls of Module#autoload? a Ractor makes, in a count of its own, and does nothing
  # in any other Ractor. Put on Module once for the process: a prepended module stays.
  module AutoloadCount
    def autoload?(*)
      Ractor.current[:autoload_calls] = Ractor.current[:autoload_calls].to_i + 1 if Ractor.current[:counting_autoload]
      super
    end
  end
  Module.prepend(AutoloadCount) unless Module <= AutoloadCount

  def test_a_game_built_in_a_ractor_is_the_game_built_in_the_main_ractor_and_asks_nothing_of_an_autoload
    in_main = build_game
    in_ractor, calls = Ractor.new do
      Ractor.current[:counting_autoload] = true
      rom = VBlank.build("HELDBYRACTOR", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
        total = 0
        table = [1].map { TestHeldByInARactor::HELD_BY_RACTOR_TABLE }.find { true }
        second = [3].map { 4 }.find { true }
        game_loop { total = table[1] + second }
      end
      [rom.buffer.dup, Ractor.current[:autoload_calls].to_i]
    end.value

    assert_equal in_main, in_ractor
    assert_equal 0, calls
  end

  private def build_game
    VBlank.build("HELDBYRACTOR", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      total = 0
      table = [1].map { TestHeldByInARactor::HELD_BY_RACTOR_TABLE }.find { true }
      second = [3].map { 4 }.find { true }
      game_loop { total = table[1] + second }
    end.buffer.dup
  end
end
