# frozen_string_literal: true

require "test_helper"

# What finding the Array a walk meets among the Arrays the game changes costs the build (RubyCompiler::Places#array_room,
# #changed_array?): the places of the changed Arrays are looked up once for a walk, not once for each Array met.
class TestPlacesArrayLookups < Minitest::Test
  ARRAYS = 12

  def test_the_paths_followed_do_not_grow_with_changed_arrays_times_arrays_met
    followed = paths_followed
    # A lookup that follows every known path for each Array met follows about half of ARRAYS * ARRAYS of them (78 for 12)
    # in the build that knows them; one lookup of each follows ARRAYS.
    assert_operator followed, :<, ARRAYS * 2, "the build followed #{followed} paths for #{ARRAYS} changed Arrays"
  end

  # The paths Places follows to an object while a game of ARRAYS Arrays, each changed and read every pass, is built.
  private def paths_followed
    built = VBlank.game("LOOKUPS", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      a0 = [1, 2]
      a1 = [1, 2]
      a2 = [1, 2]
      a3 = [1, 2]
      a4 = [1, 2]
      a5 = [1, 2]
      a6 = [1, 2]
      a7 = [1, 2]
      a8 = [1, 2]
      a9 = [1, 2]
      a10 = [1, 2]
      a11 = [1, 2]
      total = 0
      game_loop do
        a0[0] += 1
        a1[0] += 2
        a2[0] += 3
        a3[0] += 4
        a4[0] += 5
        a5[0] += 6
        a6[0] += 7
        a7[0] += 8
        a8[0] += 9
        a9[0] += 10
        a10[0] += 11
        a11[0] += 12
        total += a0[1] + a1[1] + a2[1] + a3[1] + a4[1] + a5[1] + a6[1] + a7[1] + a8[1] + a9[1] + a10[1] + a11[1]
      end
    end
    followed = 0
    trace = TracePoint.new(:call) { |point| followed += 1 if point.method_id == :object_at && point.defined_class == VBlank::RubyCompiler::Places }
    trace.enable(target_thread: Thread.current) { built.program }
    followed
  end
end
