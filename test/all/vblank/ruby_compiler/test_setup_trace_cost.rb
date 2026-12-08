# frozen_string_literal: true

require "test_helper"

# Work for a game's setup to do: many calls to methods written in C (Integer#+, Array#[]), as unpacking
# a data pack does.
module SetupTraceWork
  def self.unpack(count)
    bytes = Array.new(count) { |i| (i * 7) & 255 }
    total = 0
    bytes.each_index { |i| total += bytes[i] + (bytes[i] >> 2) }
    total
  end
end

# What a game's setup costs to build when it makes many calls. The compiler watches setup for the
# objects whose `initialize` runs (PerFrameVerbs#recording_initialized), and that watch must cost in
# step with the initializes, never with the calls.
class TestSetupTraceCost < Minitest::Test
  UNPACKED = 1_000_000

  # The work in the build may take this many times what plain Ruby takes for it. Running a Ruby block
  # for every C call costs over twenty times; running one for each Ruby method call that is an
  # `initialize` stays well inside this.
  SLOWER_THAN_PLAIN_RUBY_BY_AT_MOST = 6

  def test_a_setup_of_many_c_calls_builds_close_to_the_speed_of_plain_ruby
    plain = seconds { SetupTraceWork.unpack(UNPACKED) }
    empty = seconds { build_with_setup(0) }
    built = seconds { build_with_setup(UNPACKED) }
    work = built - empty
    assert_operator work, :<, plain * SLOWER_THAN_PLAIN_RUBY_BY_AT_MOST,
                    "setup's work took #{work.round(2)} s to build against #{plain.round(2)} s in plain Ruby"
  end

  private

  def build_with_setup(count)
    VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      SetupTraceWork.unpack(count)
      x = 0
      game_loop { x += 1 }
    end.program
  end

  def seconds
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  end
end
