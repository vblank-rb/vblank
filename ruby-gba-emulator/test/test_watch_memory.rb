# frozen_string_literal: true

require "fiddle"
require_relative "test_helper"

# Watching a running game attaches a debugger to its core, which destroying the core must free
# again. One left behind is too small to see in the process's size, so this counts the blocks the
# system's allocator has in use, which only macOS lets a program ask for from Ruby.
class TestWatchMemory < Minitest::Test
  include RubyGBAEmulatorTestSupport

  CORES = 400
  # Watched cores may leave this many blocks more than unwatched ones: well under one each.
  MOST_EXTRA_BLOCKS = CORES / 2

  def setup
    skip "only macOS tells a program how many blocks it has in use" unless RUBY_PLATFORM.include?("darwin")
  end

  def test_a_watched_core_that_is_destroyed_leaves_nothing_allocated
    path = red_rom
    watch = lambda do |core|
      core.watch(0x0300_0000)
      core.watch_arrivals(0x0800_0100)
    end
    # What a process allocates once, the first time it opens and watches, is not counted.
    play(path, 10, &watch)

    plain = blocks_left_by { play(path, CORES) }
    watched = blocks_left_by { play(path, CORES, &watch) }

    assert_operator watched - plain, :<, MOST_EXTRA_BLOCKS,
                    "#{CORES} watched cores left #{watched - plain} more blocks allocated than unwatched ones"
  end

  private

  def play(path, count)
    count.times do
      core = RubyGBAEmulator::Core.new(path)
      yield core if block_given?
      core.step
      core.destroy
    end
  end

  def blocks_left_by
    GC.start
    before = blocks_in_use
    yield
    GC.start
    blocks_in_use - before
  end

  # blocks_in_use, the first field of macOS's malloc_statistics_t, over every zone.
  def blocks_in_use
    statistics = Fiddle::Function.new(Fiddle::Handle::DEFAULT["malloc_zone_statistics"],
                                      [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOID)
    counts = "\0".b * 32
    statistics.call(nil, counts)
    counts.unpack1("L")
  end
end
