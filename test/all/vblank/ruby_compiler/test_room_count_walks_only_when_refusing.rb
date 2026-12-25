# frozen_string_literal: true

require "test_helper"

# The count of what setup made is for the words of a refusal, so a build that fits walks
# setup's objects for it never, and a build that is refused walks once.
class TestRoomCountWalksOnlyWhenRefusing < Minitest::Test
  # The walk counter is put on a class every test in the process shares.
  runs_on_the_main_ractor!

  Marker = Struct.new(:x, :y)

  # Counts the walks of setup's objects whose parts are read from the objects themselves (the
  # ones that copy nothing), which are the ones the room's count makes.
  module CountedWalks
    def self.calls = Ractor.current[:counted_room_walks] ||= []

    def reach_uncached(roots, copy: true, &)
      CountedWalks.calls << copy
      super
    end
  end
  VBlank::RubyCompiler::Places.prepend(CountedWalks)

  class Field
    def initialize
      @markers = Array.new(70) { |i| Marker.new(i, i) }
    end

    def total = @markers.map(&:x).length
  end

  def test_a_build_that_fits_walks_nothing_for_the_count
    CountedWalks.calls.clear
    build(rooms: { Marker => 70 })

    assert_empty CountedWalks.calls.select { |copy| copy == false }
  end

  def test_a_refused_build_walks_once_for_the_count
    CountedWalks.calls.clear
    assert_raises(VBlank::RubyCompiler::Refused) { build(rooms: { Marker => 8 }) }

    assert_equal 1, CountedWalks.calls.count(false)
  end

  private def build(**settings)
    VBlank.game("ROOMWALKS", consoles: [game_console], **settings) do
      screen :bitmap
      field = Field.new
      total = 0
      game_loop { total = field.total }
    end.program(console: game_console)
  end
end
