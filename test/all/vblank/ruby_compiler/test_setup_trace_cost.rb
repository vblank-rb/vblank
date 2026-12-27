# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

# What a game's setup costs to build when it makes many calls. The compiler watches setup for the
# objects whose `initialize` runs (PerFrameVerbs#recording_initialized), and that watch must cost in
# step with the initializes, never with the calls.
#
# What is counted is how many times the block of a TracePoint runs while the game builds, in a Ruby
# of its own, where the only traces are the build's.
class TestSetupTraceCost < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  UNPACKED = 20_000

  # How many more times a trace may run for the work than for a build without it. The work makes
  # over 100,000 calls, and a watch run for each runs as many times.
  MORE_TRACE_RUNS_AT_MOST = 1_000

  # The script that builds the game named by its first argument, without its work and with it, and
  # prints the trace runs of each. A game reads its own file, so it is a file.
  COUNTS_TRACE_RUNS = <<~'SCRIPT'
    module CountedTraces
      class << self
        attr_accessor :runs
      end
      self.runs = 0

      def new(*events, &run)
        return super(*events) unless run

        super(*events) do |point|
          CountedTraces.runs += 1
          run.call(point)
        end
      end
    end
    TracePoint.singleton_class.prepend(CountedTraces)

    require "vblank"

    # Calls of methods written in C (Integer#+, Array#[]) and in Ruby, as unpacking a data pack makes.
    module SetupTraceWork
      def self.add(left, right) = left + right
      def self.at(list, index) = list[index]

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

    def build_with_setup(count)
      VBlank.game("COST", consoles: %i[gba]) do
        screen :bitmap
        SetupTraceWork.unpack(count)
        x = 0
        game_loop { x += 1 }
      end.program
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

    def build(name, count)
      case name
      when "setup" then build_with_setup(count)
      when "block_line_only_read" then build_with_block_line_only_read(count)
      when "block_line_and_no_start_over" then build_with_block_line_and_no_start_over(count)
      end
    end

    def trace_runs
      before = CountedTraces.runs
      yield
      CountedTraces.runs - before
    end

    name, unpacked = ARGV[0], Integer(ARGV[1])
    build(name, 0) # sets what a process sets once
    empty = trace_runs { build(name, 0) }
    built = trace_runs { build(name, unpacked) }
    puts "runs #{empty} #{built}"
  SCRIPT

  def test_a_setup_of_many_c_calls_runs_no_trace_for_them
    assert_no_trace_run_for_each_call("setup")
  end

  # Which part of the game an object belongs to is asked of a line `name = call { ... }`, by
  # watching every call the line makes. A game that puts a part back asks only about the objects it
  # changes, and this one only reads what the line gave.
  def test_a_line_given_a_block_whose_object_is_only_read_runs_no_trace_for_its_calls
    assert_no_trace_run_for_each_call("block_line_only_read")
  end

  # No part is put back or kept here, so nothing asks which part the changed object is in.
  def test_a_line_given_a_block_runs_no_trace_for_its_calls_where_no_part_is_put_back
    assert_no_trace_run_for_each_call("block_line_and_no_start_over")
  end

  private

  def assert_no_trace_run_for_each_call(name)
    empty, built = trace_runs_of(name)

    assert_operator built - empty, :<=, MORE_TRACE_RUNS_AT_MOST,
                    "traces ran #{built} times to build the game with its work against #{empty} times without it"
  end

  def trace_runs_of(name)
    Dir.mktmpdir do |folder|
      path = File.join(folder, "game.rb")
      File.write(path, COUNTS_TRACE_RUNS)
      output, status = Open3.capture2e(RUBY, "-I", LIB, path, name, UNPACKED.to_s)
      assert_predicate status, :success?, output
      line = output.lines.grep(/\Aruns /).last
      refute_nil line, output
      line.split.last(2).map(&:to_i)
    end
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
