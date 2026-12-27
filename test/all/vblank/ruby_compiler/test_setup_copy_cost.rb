# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

# Setup runs as Ruby, and before a line of it writes a number that another was worked out from, the
# compiler looks through what setup holds for a place that has the worked-out one. It looks at each
# such line, so a setup loop looks once a turn, and the look must cost next to nothing for what
# cannot hold one: a name whose value is a plain number, and a number in an Array.
#
# Counted in objects and calls and never seconds, in a Ruby of its own where nothing else
# allocates.
class TestSetupCopyCost < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # More than a turn of the loop makes for everything that does not depend on what setup holds.
  SPARE_OBJECTS_A_TURN = 100

  def test_a_turn_of_a_setup_loop_makes_nothing_for_each_number_setup_holds
    names = (0...500).map { |at| "@name#{at} = #{at}" }.join("\n")

    assert_in_delta objects_a_turn(""), objects_a_turn(names), SPARE_OBJECTS_A_TURN
  end

  def test_a_turn_of_a_setup_loop_makes_nothing_for_each_number_of_an_array
    assert_in_delta objects_a_turn(""), objects_a_turn("@level = Array.new(2000, 1)"), SPARE_OBJECTS_A_TURN
  end

  # An Array of numbers that setup holds, a table or a recording, is asked about as a whole and
  # not an item at a time in Ruby.
  def test_a_turn_of_a_setup_loop_asks_nothing_of_each_number_of_an_array
    assert_in_delta looks_a_turn(""), looks_a_turn("@level = Array.new(2000, 1)"), 10
  end

  private

  # The objects each turn of a setup loop makes, in a game whose block holds what +held+ writes.
  def objects_a_turn(held) = counted_a_turn(held, "objects")

  # How many parts each turn of that loop asks about in Ruby.
  def looks_a_turn(held) = counted_a_turn(held, "looks")

  def counted_a_turn(held, what)
    output, status = Dir.mktmpdir do |dir|
      script = File.join(dir, "count.rb")
      File.write(script, script_of(held, what))
      Open3.capture2e(RUBY, "-I", LIB, script)
    end

    assert_predicate status, :success?, output
    output.lines.last.to_i
  end

  # The game's block is read from its file, so the script is run from one.
  def script_of(held, what)
    <<~SCRIPT
      require "vblank"
      # Counted by a method put in front: the look runs inside a trace of the compiler's own,
      # where a second trace sees nothing.
      $asked = 0
      VBlank::RubyCompiler::Places.prepend(Module.new do
        private def unchanging?(value) = ($asked += 1) && super
      end)
      def build(turns)
        VBlank.game("LOOP", consoles: %i[gba]) do
          screen :bitmap
          #{held}
          sum = var :sum, 0
          turns.times { |i| sum = (sum + i) & 0xFFFF }
          game_loop { sum += 1 }
        end.program(console: :gba)
      end
      def objects(turns)
        GC.start
        GC.disable
        before = GC.stat(:total_allocated_objects)
        build(turns)
        GC.stat(:total_allocated_objects) - before
      ensure
        GC.enable
      end
      def looks(turns)
        before = $asked
        build(turns)
        $asked - before
      end
      build(10)
      puts((#{what}(200) - #{what}(100)) / 100)
    SCRIPT
  end
end
