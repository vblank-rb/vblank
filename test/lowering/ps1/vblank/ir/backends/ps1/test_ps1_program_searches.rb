# frozen_string_literal: true

require "test_helper"

# What a PlayStation build finds out by searching the whole program it asks once. Asked again for
# each routine, the searches grow with the routines times the size of the game, and a big game
# builds slowly.
class TestPS1ProgramSearches < Minitest::Test
  include VBlank::IR

  def test_a_game_with_more_routines_is_searched_no_more_often
    assert_equal searches_with(routines: 2), searches_with(routines: 12)
  end

  private

  # How often a build of a flat game with +routines+ routines walks the whole program.
  def searches_with(routines:)
    names = Array.new(routines) { |index| :"routine_#{index}" }
    program = Build.program(
      *names.map { |name| Build.func(name, Build.set(:x, Build.int(1))) },
      Build.set(:x, Build.int(0)),
      Build.loop_(*names.map { |name| Build.call(name) }, Build.wait_vblank)
    )
    searches = 0
    program.define_singleton_method(:walk) do |&block|
      searches += 1
      super(&block)
    end
    Backends::PS1.new.build(program)
    searches
  end
end
