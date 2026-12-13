# frozen_string_literal: true

require "test_helper"
require "stringio"

# An Array that game code adds to, on a game on the plain Ruby compiler, has a room of a fixed size.
# Where the game gives no `capacity:`, the build says which room it picked, what it costs in memory,
# and the setting that changes it. A room the game gave, and an Array nothing adds to, say nothing;
# and nor does `clear`, which makes the list again as the game plays.
class TestIRGuardrailArrayRoomGuessed < Minitest::Test
  private def build_warnings(&game)
    err = StringIO.new
    VBlank.build("ROOMS", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: err, &game)
    err.string
  end

  def test_a_room_the_game_did_not_set_is_said
    said = build_warnings do
      screen :bitmap
      trail = []
      game_loop do
        trail << 1 if trail.size < 4
        trail.clear if pressed(:a)
      end
    end

    assert_match(/adds items to the Array `trail`/, said)
    assert_match(/room for 16 of them/, said)
    assert_match(/uses 64 bytes of memory/, said)
    assert_match(/Array\.new\(capacity: 32\)/, said)
    refute_match(/made inside/, said)
  end

  # Named as the game writes it, whichever place holds it.
  def test_an_instance_variable_s_array_is_named_as_the_game_writes_it
    said = build_warnings do
      screen :bitmap
      @trail = []
      game_loop { @trail << 1 if @trail.size < 4 }
    end

    assert_match(/the Array `@trail`/, said)
  end

  # An Array made in the loop is made again, empty, on every pass, so what the game adds to it is
  # lost. One who means to empty an Array writes `clear`, so an Array made above the loop and made
  # again in it is warned of too.
  def test_an_array_made_again_every_frame_is_said
    said = build_warnings do
      screen :bitmap
      game_loop do
        q = Array.new(capacity: 4)
        q << 1
      end
    end

    assert_match(/The Array `q` made at .* is made inside your game loop/, said)
  end

  def test_an_array_made_above_the_loop_and_again_in_it_is_said
    said = build_warnings do
      screen :bitmap
      q = Array.new(capacity: 4)
      game_loop do
        q = Array.new(capacity: 4)
        q << 1
      end
    end

    assert_match(/is made again, empty, every frame/, said)
  end

  # Made on the passes that pass its test only, so it is not made again on every pass.
  def test_an_array_made_under_a_test_in_the_loop_is_not_said_to_be_made_every_frame
    said = build_warnings do
      screen :bitmap
      q = Array.new(capacity: 4)
      m = 0
      game_loop do
        m += 1
        q = Array.new(capacity: 4) if m == 1
        q << 1 if q.size < 4
      end
    end

    refute_match(/made again, empty, every frame/, said)
  end

  def test_a_room_the_game_set_and_an_array_nothing_adds_to_say_nothing
    said = build_warnings do
      screen :bitmap
      trail = Array.new(capacity: 4)
      marks = [1, 2, 3]
      game_loop do
        trail << 1 if trail.size < 4
        marks[0] += 1
        marks.pop if pressed(:a)
        marks[-1] = 2
      end
    end

    refute_match(/sets aside room/, said)
    refute_match(/can stop as it plays/, said, "a check of a place is said at each line")
  end
end
