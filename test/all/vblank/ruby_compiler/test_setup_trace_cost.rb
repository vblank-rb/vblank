# frozen_string_literal: true

require "test_helper"

# Work for a game's setup to do: many calls to methods written in C (Integer#+, Array#[]), as unpacking
# a data pack does.
module SetupTraceWork
  def self.add(left, right) = left + right
  def self.at(list, index) = list[index]

  # Calls of methods written in Ruby as well as C ones, as unpacking a data pack does.
  def self.unpack(count)
    bytes = Array.new(count) { |i| add(i * 7, 0) & 255 }
    total = 0
    index = 0
    while index < count
      total = add(total, add(at(bytes, index), at(bytes, index) >> 2))
      index += 1
    end
    total
  end
end

# What a game's setup costs to build when it makes many calls. The compiler watches setup for the
# objects whose `initialize` runs (PerFrameVerbs#recording_initialized), and that watch must cost in
# step with the initializes, never with the calls.
class TestSetupTraceCost < Minitest::Test
  UNPACKED = 300_000

  # The work in the build may take this many times what plain Ruby takes for it, and a little over for
  # the noise of a short run. A block run for every Ruby or C call costs over seven times; one run for
  # each `initialize` that runs stays inside this.
  SLOWER_THAN_PLAIN_RUBY_BY_AT_MOST = 3
  NOISE_SECONDS = 0.05

  # Each round times plain Ruby, an empty build and the build with the work one after the other,
  # so a machine busy during a round slows all three together. Another process's work in the middle
  # of one round can still skew it, so the test passes if any round is inside the limit: a build
  # whose watch costs per call is over it in every round.
  ROUNDS = 3

  def test_a_setup_of_many_c_calls_builds_close_to_the_speed_of_plain_ruby
    rounds = Array.new(ROUNDS) do
      plain = seconds { SetupTraceWork.unpack(UNPACKED) }
      empty = seconds { build_with_setup(0) }
      built = seconds { build_with_setup(UNPACKED) }
      [built - empty, plain]
    end
    work, plain = rounds.min_by { |round_work, round_plain| round_work - (round_plain * SLOWER_THAN_PLAIN_RUBY_BY_AT_MOST) }
    assert_operator work, :<, plain * SLOWER_THAN_PLAIN_RUBY_BY_AT_MOST + NOISE_SECONDS,
                    "setup's work took #{work.round(2)} s to build against #{plain.round(2)} s in plain Ruby, " \
                    "in the best of #{ROUNDS} rounds"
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

# A scene a game makes, for the cost of watching each scene's setup.
class SetupTraceScene < VBlank::Scene
  def initialize(by) = @by = by

  def update = nil
end

# What a game that makes many scenes costs to build: the watch on each `initialize` is set once for the
# process and not again for each scene or each run of setup, since setting one costs far more than the
# call it watches.
class TestSetupTraceWatchCost < Minitest::Test
  # Setting watches for six scenes may take this many times what one scene's takes: after the first build
  # of a process none is set again, so the two are about alike.
  WATCHES_FOR_SIX_SCENES_AT_MOST = 2
  SLACK_WATCHES = 10

  def test_the_watches_on_initializes_are_set_once_however_many_scenes_a_game_makes
    build_one_scene # sets the watches, once
    one = watches_set { build_one_scene }
    six = watches_set { build_six_scenes }
    assert_operator six, :<=, one * WATCHES_FOR_SIX_SCENES_AT_MOST + SLACK_WATCHES,
                    "six scenes set #{six} watches to build against #{one} for one"
  end

  private

  def build_one_scene
    VBlank.game("WATCHES", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      a = scene SetupTraceScene, 1
      game_loop { a.update }
    end.program
  end

  def build_six_scenes
    VBlank.game("WATCHES", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      a = scene SetupTraceScene, 1
      b = scene SetupTraceScene, 2
      c = scene SetupTraceScene, 3
      d = scene SetupTraceScene, 4
      e = scene SetupTraceScene, 5
      f = scene SetupTraceScene, 6
      game_loop do
        a.update
        b.update
        c.update
        d.update
        e.update
        f.update
      end
    end.program
  end

  def watches_set
    set = 0
    trace = TracePoint.new(:call, :c_call) { |point| set += 1 if point.method_id == :enable && point.defined_class == TracePoint }
    trace.enable { yield }
    set
  end
end
