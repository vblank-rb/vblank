# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose number setup can change on a line of its own.
class BelowBox
  attr_accessor :v

  def initialize(v) = @v = v
end

# A helper of the game's that a line below `game_loop` calls.
module BelowHelper
  def self.change(box) = box.v = 5

  # Runs the game loop and then changes +box+, as a method of the game's can.
  def self.loop_then_change(game, box)
    game.game_loop { game.call :first }
    box.v = 5
  end

  # Runs the game loop with the block given, a method of one line, after which the line that called it may go on.
  def self.loop_with(game, &body) = game.game_loop(&body)

  # Runs the game loop with the block given, with nothing after it here, after which the line that called it may go on.
  def self.loop_multi(game, &body)
    game.game_loop(&body)
  end
end

# Ruby never comes back from `game_loop`, so it never runs a line below it. The compiler runs setup to its end, and
# builds a `func` or a `scene` after that, so only their declarations may stand below the loop.
class TestBelowLoop < Minitest::Test
  include RubyAnswers

  BELOW = /below `game_loop` cannot run on the console/

  def test_a_line_below_the_loop_that_a_func_reads_is_refused
    refused("func reads box.v; box.v = 5 below game_loop", /test_below_loop\.rb:#{__LINE__ + 7}: A line #{BELOW}/, on: :compiled) do
      box = BelowBox.new(3)
      n = 0
      func(:first) do
        n = box.v
      end
      game_loop { call :first }
      box.v = 5
    end
  end

  def test_a_line_below_the_loop_that_a_once_in_a_func_reads_is_refused
    refused("func once box.v; box.v = 5 below game_loop", BELOW, on: :compiled) do
      box = BelowBox.new(3)
      n = 0
      func(:first) do
        n = once { box.v }
      end
      game_loop { call :first }
      box.v = 5
    end
  end

  def test_a_local_set_below_the_loop_is_refused
    refused("z = 5 below game_loop", BELOW, on: :compiled) do
      z = 1
      n = 0
      func(:first) { n = z }
      game_loop { call :first }
      z = 5 # rubocop:disable Lint/UselessAssignment -- the line refused
    end
  end

  def test_a_method_called_below_the_loop_is_refused
    refused("BelowHelper.change(box) below game_loop", BELOW, on: :compiled) do
      box = BelowBox.new(3)
      n = 0
      func(:first) { n = box.v }
      game_loop { call :first }
      BelowHelper.change(box)
    end
  end

  def test_a_line_after_the_loop_in_a_method_of_the_game_is_refused
    refused("a method runs game_loop, then changes box.v", /test_below_loop\.rb:20: A line #{BELOW}/o, on: :compiled) do
      box = BelowBox.new(3)
      n = 0
      func(:first) { n = box.v }
      BelowHelper.loop_then_change(self, box)
    end
  end

  def test_a_second_game_loop_is_refused
    refused("two game_loops", BELOW, on: :compiled) do
      n = 0
      game_loop { n += 1 }
      game_loop { n += 2 }
    end
  end

  def test_a_line_after_the_loop_on_its_own_line_is_refused
    refused("game_loop { }; box.v = 5", /`game_loop` with more code on its line/, on: :compiled) do
      box = BelowBox.new(3)
      n = 0
      func(:first) { n = box.v }
      game_loop { call :first }; box.v = 5 # rubocop:disable Style/Semicolon -- the line refused
    end
  end

  def test_lines_before_the_loop_on_its_line_build
    agrees("n = 0; game_loop { n += 1 }", reads: %i[n], passes: 2, on: COMPILER) do
      n = 0; game_loop { n += 1 } # rubocop:disable Style/Semicolon -- the line built
    end
  end

  # Of two games on one line, the loop of the one built is the one looked at.
  def test_the_loop_of_the_game_built_is_found_on_a_line_of_two
    games = [proc { n = 0; game_loop { n += 2 }; n = 5 }, proc { n = 0; game_loop { n += 1 } }] # rubocop:disable Style/Semicolon,Lint/UselessAssignment
    agrees("the second of two games on one line", reads: %i[n], passes: 2, on: COMPILER, &games.last)
  end

  # A method of one line that runs the loop ends where the loop does, so the line that called it is the one looked at.
  def test_a_loop_in_a_method_of_one_line_builds
    agrees("BelowHelper.loop_with(self) { }", reads: %i[n], passes: 2, on: COMPILER) do
      n = 0
      BelowHelper.loop_with(self) do
        n += 1
      end
    end
  end

  def test_code_after_a_method_of_one_line_that_runs_the_loop_is_refused
    refused("BelowHelper.loop_with(self) { }; n = 5", /test_below_loop\.rb:#{__LINE__ + 3}: `game_loop` with more code on its line/, on: :compiled) do
      n = 0
      # rubocop:disable Style/Semicolon,Lint/UselessAssignment -- the line refused
      BelowHelper.loop_with(self) { n += 1 }; n = 5
      # rubocop:enable Style/Semicolon,Lint/UselessAssignment
    end
  end

  # A method of many lines that runs the loop goes back to the line that called it all the same.
  def test_code_after_a_method_of_many_lines_that_runs_the_loop_is_refused
    refused("BelowHelper.loop_multi(self) { }; box.v = 5", /test_below_loop\.rb:#{__LINE__ + 5}: `game_loop` with more code on its line/, on: :compiled) do
      box = BelowBox.new(3)
      n = 0
      func(:first) { n = box.v }
      # rubocop:disable Style/Semicolon -- the line refused
      BelowHelper.loop_multi(self) { call :first }; box.v = 5
      # rubocop:enable Style/Semicolon
    end
  end

  # A part's `initialize` that runs the loop goes back to the line that made the part.
  def test_code_after_making_a_part_that_runs_the_loop_is_refused
    refused("BelowLooper.new(self) { }; box.v = 5", /test_below_loop\.rb:#{__LINE__ + 5}: `game_loop` with more code on its line/, on: :compiled) do
      box = BelowBox.new(3)
      n = 0
      func(:first) { n = box.v }
      # rubocop:disable Style/Semicolon -- the line refused
      BelowLooper.new(self) { call :first }; box.v = 5
      # rubocop:enable Style/Semicolon
    end
  end

  def test_the_answer_of_a_method_that_runs_the_loop_kept_is_refused
    refused("kept = BelowHelper.loop_multi(self) { }", /`game_loop` with more code on its line/, on: :compiled) do
      n = 0
      kept = BelowHelper.loop_multi(self) { n += 1 } # rubocop:disable Lint/UselessAssignment -- the line refused
    end
  end

  def test_a_method_of_many_lines_that_runs_the_loop_builds
    agrees("BelowHelper.loop_multi(self) { }", reads: %i[n], passes: 2, on: COMPILER) do
      n = 0
      BelowHelper.loop_multi(self) do
        n += 1
      end
    end
  end

  # A scene's settings are plain values: a list of buttons, or a tape read from a file.
  def test_a_scene_below_the_loop_with_settings_builds
    agrees("scene :s, measure_holding: below the loop", reads: %i[n], passes: 3, on: COMPILER) do
      n = 0
      now = :s
      game_loop { call now }
      scene :s, measure_holding: %i[up b], fast: false do
        n += 1
        now = :t
      end
      scene :t, measure_holding: VBlank::Playthroughs::Tape.read("test/fixtures/below_loop.tape") do
        n += 2
        now = :s
      end
    end
  end

  def test_a_setting_worked_out_below_the_loop_is_refused
    refused("measure_holding: read(...)", BELOW, on: :compiled) do
      n = 0
      game_loop { call :s }
      func :s, fast: [read("x")] do
        n += 1
      end
    end
    refused("measure_holding: Tape.read", BELOW, on: :compiled) do
      n = 0
      game_loop { call :s }
      func :s, fast: VBlank::Playthroughs::Tape.read do
        n += 1
      end
    end
  end

  def test_a_loop_whose_answer_is_kept_is_refused
    refused("kept = game_loop { }", /`game_loop` with more code on its line/, on: :compiled) do
      n = 0
      kept = game_loop { n += 1 } # rubocop:disable Lint/UselessAssignment -- the line refused
    end
  end

  def test_a_declaration_with_a_worked_out_name_below_the_loop_is_refused
    refused("func(:\"f\#{k += 1}\") below game_loop", BELOW, on: :compiled) do
      k = 0
      n = 0
      func(:f1) { n = k }
      game_loop { call :f1 }
      func(:"f#{k += 1}") { n = 2 }
    end
  end

  def test_funcs_and_scenes_declared_below_the_loop_build
    agrees("func and scene below game_loop", reads: %i[n m], passes: 3, on: COMPILER) do
      n = m = 0
      now = :s
      game_loop do
        call :count
        call now
      end
      func(:count) { n += 1 }
      scene :s, fast: false do
        m += 2
        now = :t
      end
      scene(:t) do
        m += 1
        now = :s
      end
    end
  end

  def test_a_loop_inside_a_test_with_nothing_below_builds
    agrees("if ready then game_loop", reads: %i[n], passes: 2, on: COMPILER) do
      n = 0
      ready = true
      if ready
        game_loop { n += 1 }
      else
        game_loop { n += 2 }
      end
    end
  end
end

# A part whose `initialize` runs the game loop with the block given.
class BelowLooper
  def initialize(game, &body)
    game.game_loop(&body)
  end
end

# Ruby runs the finalizer of a collected object between two lines of whatever is running, and a
# played cartridge's finalizer runs the emulator gem's own Ruby (`Probe#closed?`). Those lines are
# no game's, so the watches the compiler holds while setup runs must not count them: a line watch
# that did raised `Reached` inside the finalizer, where Ruby swallowed it as "Exception in
# finalizer".
class TestLibraryLinesAreNotTheGames < Minitest::Test
  EMULATOR_LINES = %w[ruby-gba-emulator ruby-snes-emulator ruby-genesis-emulator ruby-ps1-emulator ruby-dos-emulator].map do |gem|
    VBlank.root.join(gem, "lib", "#{gem.tr('-', '_')}.rb").to_s
  end.freeze

  def test_the_loop_watch_leaves_an_emulator_gems_lines_alone
    EMULATOR_LINES.each do |path|
      assert VBlank::RubyCompiler::BelowLoop::NOT_THE_GAMES.match?(path), "#{path} is counted as the game's"
    end
  end

  def test_the_once_watch_leaves_an_emulator_gems_lines_alone
    EMULATOR_LINES.each do |path|
      assert(VBlank::RubyCompiler::SetupWatch::NOT_THE_GAMES.any? { |folder| path.start_with?(folder) }, "#{path} is counted as the game's")
    end
  end
end
