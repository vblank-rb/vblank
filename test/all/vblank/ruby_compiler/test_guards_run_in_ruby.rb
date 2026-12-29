# frozen_string_literal: true

require "test_helper"

# A few of the library's `refuse_` guards are met thousands of times in a large game's build. Each
# only raises or returns, so a walk runs them in Ruby where it knows what they are given, and walks
# none of their lines. One that refuses is walked, as any method is.
class TestGuardsRunInRuby < Minitest::Test
  # A trace of one method is of the whole process.
  runs_on_the_main_ractor!

  GUARDS = %i[refuse_now_not_flag! refuse_on_bitmap_screen!].freeze

  def test_a_guard_whose_values_are_known_is_not_walked
    walked = methods_walked { built { |field| field.set_tile(1, 1, ".", now: true) } }

    assert_includes walked, :set_tile
    assert_empty walked & GUARDS
  end

  def test_a_guard_that_refuses_is_walked_and_names_the_line_that_asked
    line = nil
    error = assert_raises(ArgumentError, VBlank::BuildError) do
      line = __LINE__ + 1
      built { |field| field.set_tile(1, 1, ".", now: 3) }
    end

    assert_match(/set_tile was given `now:` that is not true or false/, error.message)
    refute_empty error.backtrace.grep(/#{File.basename(__FILE__)}:#{line}:/), "the trace names the line that asked"
  end

  # A background a painted scene declares is refused once the game is read, each line by name, and
  # the guard that notes them is run in Ruby.
  def test_each_change_of_a_painted_background_is_named_by_its_line
    error = assert_raises(ArgumentError, VBlank::BuildError) do
      VBlank.game("PAINTED", consoles: %i[gba]) do
        screen :tiled
        image :sand, width: 8, height: 8, data: [:yellow] * 64
        tiles :ground, "." => :sand
        pass = 0
        scene :field do
          screen :bitmap
          field = background :field, tiles: :ground, map: ["."]
          field.set_tile(0, 0, ".") if pass >= 2 # a painted change
          field.set_tile(0, 0, ".") if pass >= 3 # a painted change
        end
        game_loop do
          call :field
          pass += 1
        end
      end.program
    end

    lines = File.readlines(__FILE__).each_with_index.filter_map { |text, at| at + 1 if text.end_with?("# a painted change\n") }
    assert_equal 2, lines.length
    lines.each do |line|
      assert_match(/no cell left for set_tile.*\(at #{File.basename(__FILE__)}:#{line}\)/, error.message)
    end
  end

  private

  # A game whose pass runs the block with its background.
  def built(&pass)
    VBlank.game("GUARDS", consoles: %i[gba]) do
      screen :tiled
      image :sand, width: 8, height: 8, data: [:yellow] * 64
      tiles :ground, "." => :sand
      field = background :field, tiles: :ground, map: ["."]
      game_loop { pass.call(field) }
    end.program
  end

  # The names of the methods the block's build walked.
  def methods_walked
    walked = []
    watch = TracePoint.new(:call) { |point| walked << point.binding.local_variable_get(:method).name }
    watch.enable(target: VBlank::RubyCompiler::Walk.instance_method(:walk_method_in_place)) { yield }
    walked.uniq
  end
end
