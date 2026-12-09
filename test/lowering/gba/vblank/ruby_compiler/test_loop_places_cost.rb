# frozen_string_literal: true

require "test_helper"

# A read of an Array at a loop's own number costs the console no more than the same read on the front end
# that does not check places (`plain_ruby: :rewritten`): where the build can tell the number is 0 or more, or
# below the Array's size, the read needs no test, and where it is not so the read keeps its test.
class TestLoopPlacesCost < Minitest::Test
  def test_a_repeat_over_the_arrays_size_reads_it_as_cheaply_as_the_old_front_end
    game = proc do
      screen :bitmap
      xs = Array.new(capacity: 20)
      found = -1
      target = 0
      n = 0
      game_loop do
        n += 1
        xs.push n if xs.length < 12
        target = n % 12
        repeat(xs.length) do |i|
          found = i if xs[i] == target
        end
      end
    end

    assert_operator emitted_size(:compiled, &game), :<=, emitted_size(:rewritten, &game)
  end

  private

  def emitted_size(front_end, &game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: front_end, &game)
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
