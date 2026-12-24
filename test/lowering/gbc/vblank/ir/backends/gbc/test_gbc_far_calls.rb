# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a pass of a Game Boy Color game costs must not change when code it does not run is added.
# The cartridge is seen a 16K bank at a time, and a call of a routine in another bank goes through
# the runtime's far call, many times a plain CALL (Runtime::Calls; Pan Docs, "MBC5"). So the
# linker keeps the routines that call each other often in one bank (GBC::CallClusters): a game that
# adds a big routine it seldom runs, or runs only as it starts, must not push the busy ones apart.
class TestGBCFarCalls < Minitest::Test
  HOT = 8
  HOT_LINES = 25
  CAVE_LINES = 40

  # The labels of the runtime a far call spends its time in (Runtime::Calls): the call's entry, the
  # bank switch and call it goes on to, and the jump it makes to the routine.
  FAR_CALL_LABELS = %w[rt_far_call rt_far_call_de rt_jump_hl].freeze

  # A pass calls eight small routines, in a loop of +turns+ or, for nil, once each. +caves+ big
  # routines are declared and called before them, so their code is in the cartridge ahead of the
  # busy routines': +caves_run+ :never calls them under an `if` that never holds, and :at_start
  # calls them as the game starts, from a loop in a loop, and never again.
  private def game(caves:, turns:, caves_run: :never)
    VBlank.game("FAR CALLS", consoles: %i[gbc]) do
      x = 0
      never = 0
      nums = [0] * 8
      caves.times do |c|
        func(:"cave#{c}") do
          TestGBCFarCalls::CAVE_LINES.times do |i|
            nums[(x + (i * 3)) % 8] = nums[(x + c + i) % 7] + (never * (i + 3)) - (x >> (i % 5))
          end
        end
      end
      TestGBCFarCalls::HOT.times do |h|
        func(:"hot#{h}") { TestGBCFarCalls::HOT_LINES.times { |i| x = (x + i + h) & 255 } }
      end
      if caves_run == :at_start
        repeat(2) { repeat(2) { caves.times { |c| call :"cave#{c}" } } }
      end
      game_loop do
        never += 1 if pressed(:a) # a write, so that never is a number the game keeps
        if caves_run == :never
          if never == 1
            caves.times { |c| call :"cave#{c}" }
          end
        end
        each_hot = -> { TestGBCFarCalls::HOT.times { |h| call :"hot#{h}" } }
        turns ? repeat(turns) { each_hot.call } : each_hot.call
      end
    end
  end

  # The part of the time a run of +game+ spends in the far call, counted by the cycles the
  # emulator charged to FAR_CALL_LABELS.
  private def far_call_share(game)
    rom = game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    spent = rom.profile(out: StringIO.new, frames: 30).runtime.to_h { |row| [row.routine, row.share] }
    FAR_CALL_LABELS.sum { |label| spent.fetch(label, 0) }
  end

  # The eight routines and the loop come to well under a bank, so the game without the caves makes
  # no far call at all, and neither may the game with them: no slack.
  private def assert_no_far_calls_with_or_without_caves(turns:, caves_run: :never)
    plain = far_call_share(game(caves: 0, turns: turns))
    caves = far_call_share(game(caves: 3, turns: turns, caves_run: caves_run))

    assert_equal [0, 0], [plain, caves], "far calls took #{(plain * 100).round(2)}% of the frame without the caves " \
                                         "and #{(caves * 100).round(2)}% with them"
  end

  def test_code_that_never_runs_adds_no_far_calls_to_routines_called_in_a_loop
    assert_no_far_calls_with_or_without_caves(turns: 4)
  end

  def test_code_that_never_runs_adds_no_far_calls_to_routines_called_once_a_pass
    assert_no_far_calls_with_or_without_caves(turns: nil)
  end

  def test_code_run_as_the_game_starts_adds_no_far_calls_to_routines_called_once_a_pass
    assert_no_far_calls_with_or_without_caves(turns: nil, caves_run: :at_start)
  end
end
