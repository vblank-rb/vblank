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
    assert_setup_close_to_plain_ruby { |count| build_with_setup(count) }
  end

  # Which part of the game an object belongs to is asked of a line `name = call { ... }`, by
  # watching every call the line makes. A game that puts a part back asks only about the objects it
  # changes, and this one only reads what the line gave.
  def test_a_line_given_a_block_whose_object_is_only_read_builds_close_to_the_speed_of_plain_ruby
    assert_setup_close_to_plain_ruby { |count| build_with_block_line_only_read(count) }
  end

  # No part is put back or kept here, so nothing asks which part the changed object is in.
  def test_a_line_given_a_block_builds_close_to_the_speed_of_plain_ruby_where_no_part_is_put_back
    assert_setup_close_to_plain_ruby { |count| build_with_block_line_and_no_start_over(count) }
  end

  private

  # The build the block makes with its work given, against the same build with none and the work in
  # plain Ruby.
  def assert_setup_close_to_plain_ruby
    rounds = Array.new(ROUNDS) do
      plain = seconds { SetupTraceWork.unpack(UNPACKED) }
      empty = seconds { yield 0 }
      built = seconds { yield UNPACKED }
      [built - empty, plain]
    end
    work, plain = rounds.min_by { |round_work, round_plain| round_work - (round_plain * SLOWER_THAN_PLAIN_RUBY_BY_AT_MOST) }
    assert_operator work, :<, plain * SLOWER_THAN_PLAIN_RUBY_BY_AT_MOST + NOISE_SECONDS,
                    "setup's work took #{work.round(2)} s to build against #{plain.round(2)} s in plain Ruby, " \
                    "in the best of #{ROUNDS} rounds"
  end

  def build_with_block_line_only_read(count)
    VBlank.game("COST", consoles: %i[gba]) do
      screen :bitmap
      part :play
      totals = Array.new(1) { SetupTraceWork.unpack(count) & 7 }
      x = 0
      game_loop do
        x += totals[0]
        start_over :play if x == 99
      end
    end.program
  end

  def build_with_block_line_and_no_start_over(count)
    VBlank.game("COST", consoles: %i[gba]) do
      screen :bitmap
      part :play
      totals = Array.new(1) { SetupTraceWork.unpack(count) & 7 }
      game_loop { totals[0] += 1 }
    end.program
  end

  def build_with_setup(count)
    VBlank.game("COST", consoles: %i[gba]) do
      screen :bitmap
      SetupTraceWork.unpack(count)
      x = 0
      game_loop { x += 1 }
    end.program
  end

  def seconds
    started = Process.clock_gettime(Process::CLOCK_THREAD_CPUTIME_ID)
    yield
    Process.clock_gettime(Process::CLOCK_THREAD_CPUTIME_ID) - started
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
    VBlank.game("WATCHES", consoles: %i[gba]) do
      screen :bitmap
      a = scene SetupTraceScene, 1
      game_loop { a.update }
    end.program
  end

  def build_six_scenes
    VBlank.game("WATCHES", consoles: %i[gba]) do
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

# A helper of a game's that runs the game loop, on a line of a method of its own.
module SetupTraceLoop
  def self.run(game, &body)
    game.game_loop(&body)
  end

  def self.run_in_turn(game, &body)
    [1].each { game.game_loop(&body) }
  end
end

# Hands a save the game's hearts from methods of a part's own, as a game's parts do.
class SetupTraceSaves
  attr_accessor :hearts

  def self.declare(files, part) = files.keep(part.hearts)

  def initialize = @hearts = 3

  def keep_in(files)
    [files].each { |each| each.keep(@hearts) }
  end
end

# A trace with no `target:` marks every method of the process, and Ruby never takes the marks off:
# YJIT compiles those methods badly for the rest of the process. So a build sets none where the
# source answers instead.
class TestSetupTracesOfTheWholeProcess < Minitest::Test
  def test_a_game_with_only_declarations_below_its_loop_sets_none
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      screen :bitmap
      n = 0
      game_loop { call :count }
      func(:count) { n += 1 }
    end
    assert_empty whole_process_traces(game)
  end

  def test_a_loop_in_a_branch_with_nothing_after_it_sets_none
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      screen :bitmap
      n = 0
      if built_for?(:gba)
        game_loop { n += 1 }
      else
        game_loop { n += 2 }
      end
    end
    assert_empty whole_process_traces(game)
  end

  def test_a_loop_in_a_method_of_the_game_sets_none
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      screen :bitmap
      n = 0
      SetupTraceLoop.run(self) { n += 1 }
    end
    assert_empty whole_process_traces(game)
  end

  # Ruby may come back to a block and run it again, so the source does not say what runs after the
  # loop.
  def test_a_loop_in_a_block_of_the_game_is_still_watched
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      screen :bitmap
      n = 0
      SetupTraceLoop.run_in_turn(self) { n += 1 }
    end
    refute_empty whole_process_traces(game)
  end

  # The game's own `func` runs lines of the game's below the loop.
  def test_a_game_with_a_func_of_its_own_is_still_watched
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      screen :bitmap
      def self.func(name, &body) = super
      n = 0
      game_loop { call :count }
      func(:count) { n += 1 }
    end
    refute_empty whole_process_traces(game)
  end

  # The line that hands `keep` a number is read once the call comes back, in the method that made
  # it.
  def test_a_number_kept_from_methods_of_the_game_sets_none
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      screen :bitmap
      first = SetupTraceSaves.new
      second = SetupTraceSaves.new
      files = save_data(:file)
      SetupTraceSaves.declare(files, first)
      second.keep_in(files)
      game_loop do
        first.hearts += 1
        second.hearts += 2
        files[0].save if pressed(:a)
      end
    end
    assert_empty whole_process_traces(game)
  end

  def test_a_number_kept_on_a_line_of_the_game_block_sets_none
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      screen :bitmap
      hearts = 3
      files = save_data(:file)
      files.keep(hearts)
      game_loop do
        hearts += 1
        files[0].save if pressed(:a)
      end
    end
    assert_empty whole_process_traces(game)
  end

  # Nothing names the method of a single object, so its frame cannot be found from the stack.
  def test_a_number_kept_from_a_method_of_one_object_is_still_watched
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      screen :bitmap
      part = SetupTraceSaves.new
      def part.hand_over(files) = files.keep(@hearts)
      files = save_data(:file)
      part.hand_over(files)
      game_loop do
        part.hearts += 1
        files[0].save if pressed(:a)
      end
    end
    refute_empty whole_process_traces(game)
  end

  # A build runs the game's block more than once, and each trace set throws away all that YJIT has
  # compiled.
  def test_a_trace_on_a_line_of_setup_is_set_once_however_often_the_build_runs_it
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      screen :bitmap
      n = 0
      ready = true
      if ready
        n = 3
      end
      game_loop { n += 1 }
    end
    lines = []
    trace = TracePoint.new(:call) do |point|
      lines << point.binding.local_variable_get(:target_line) if point.method_id == :enable && point.defined_class == TracePoint
    end
    trace.enable(target_thread: Thread.current) { game.program }
    assert_equal 1, lines.compact.size, "the traces set on one line: #{lines.compact}"
  end

  private

  # The places in the library that set a trace with no target as +game+ builds.
  def whole_process_traces(game)
    set = []
    trace = TracePoint.new(:call) do |point|
      next unless point.method_id == :enable && point.defined_class == TracePoint

      set << caller(2, 1).first if point.binding.local_variable_get(:target).nil?
    end
    trace.enable(target_thread: Thread.current) { game.program }
    set
  end
end

# What a game whose files call `load` or `autoload` costs to build. A file that loads another later
# is ordinary in a large game, and a trace set for it would cost the whole build.
class TestSetupTracesOfAGameThatAutoloads < Minitest::Test
  # A file is game code for the main Ractor alone, which can ask what Ruby loaded.
  runs_on_the_main_ractor!

  def test_a_game_with_an_autoload_in_a_file_sets_no_more_traces_than_one_without
    without = traces_of_a_build
    Dir.mktmpdir do |dir|
      part = File.join(dir, "setup_trace_autoload_part.rb")
      File.write(part, <<~RUBY)
        module SetupTraceAutoloadPart
          autoload :Later, "#{dir}/later"
          def self.read = load("#{dir}/later.rb")
        end
      RUBY
      require part

      assert_equal without, traces_of_a_build
    end
  end

  private

  # How many traces with no target are set as a small game builds.
  def traces_of_a_build
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      screen :bitmap
      n = 0
      game_loop { n += 1 }
    end
    set = 0
    trace = TracePoint.new(:call) do |point|
      set += 1 if point.method_id == :enable && point.defined_class == TracePoint && point.binding.local_variable_get(:target).nil?
    end
    trace.enable(target_thread: Thread.current) { game.program }
    set
  end
end
