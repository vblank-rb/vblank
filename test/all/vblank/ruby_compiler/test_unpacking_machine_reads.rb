# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"
require "rbconfig"
require "open3"

# What a data pack's unpacking routine would read from the machine it runs on: an environment
# variable, what a Ractor keeps, or whether the build is a shell's. Each is refused in words of
# its own, which say where to read the value instead, however many methods the read is inside.
module MachineReads
  def self.folder = ENV.fetch("VBLANK_TEST_MACHINE_READS", "none")

  def self.folder_length = folder.size

  def self.kept = Ractor[:vblank_test_machine_reads] ||= 7

  def self.kept_twice = kept * 2

  def self.shell? = VBlank::Original.copies_hidden?

  def self.step = shell? ? 10 : 1

  def self.sizes = [folder.size, folder.size + 1]

  # A part that reads nothing of its own, whose call is one the build would offer to work out once.
  class Bare
    def env_length = MachineReads.sizes.sum

    def shell_step = [MachineReads.step, 2].sum
  end

  class Part
    def initialize(pack)
      @pack = pack
    end

    def env_in_place
      @pack[:cell][0] = ENV.fetch("VBLANK_TEST_MACHINE_READS", "none").size
    end

    def env_in_a_method
      @pack[:cell][0] = MachineReads.folder_length
    end

    def memo_in_place
      @pack[:cell][0] = (Ractor[:vblank_test_machine_reads] ||= 7)
    end

    def memo_in_a_method
      @pack[:cell][0] = MachineReads.kept_twice
    end

    def shell_in_a_method
      @pack[:cell][0] = MachineReads.step
    end
  end
end

class TestUnpackingMachineReads < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  private def answer_parts = [*super, "MachineReads"]

  FIX = /[Rr]ead (?:it|the value you need) above the unpacking routine/

  # A call whose refused line is some calls in is not offered as one to work out once: the answer
  # would be this machine's, or this build's.
  def test_env_read_below_a_call_that_reads_nothing_else
    words = refusal_of(:env_below)

    assert_match(/`ENV` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_whether_the_build_is_a_shells_asked_below_a_call_that_reads_nothing_else
    words = refusal_of(:shell_below)

    assert_match(/`VBlank::Original.copies_hidden\?` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_env_read_in_the_routine
    words = refusal_of(:env_in_place)

    assert_match(/`ENV` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_env_read_in_a_method_the_routine_calls
    words = refusal_of(:env_in_a_method)

    assert_match(/`ENV` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_a_memo_kept_in_a_ractor_in_the_routine
    words = refusal_of(:memo_in_place)

    assert_match(/`Ractor` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_a_memo_kept_in_a_ractor_by_a_method_the_routine_calls
    words = refusal_of(:memo_in_a_method)

    assert_match(/`Ractor` cannot run on the console/, words)
    assert_own_words(words)
  end

  def test_whether_the_build_is_a_shells_asked_by_a_method_the_routine_calls
    words = refusal_of(:shell_in_a_method)

    assert_match(/`VBlank::Original.copies_hidden\?` cannot run on the console/, words)
    assert_own_words(words)
  end

  private

  def assert_own_words(words)
    assert_match FIX, words
    refute_match(/allow:/, words)
    refute_match(/`every`/, words)
    refute_match(/worked out once/, words)
  end

  def refusal_of(way)
    Dir.mktmpdir do |folder|
      assert_raises(VBlank::RubyCompiler::Refused) { played_game(1, :compiled, &game_filling(original(folder), way)) }.message
    end
  end

  def game_filling(from, way)
    fill = filler(way)
    proc do
      pack = data_pack(from: from, version: "1") do |slots|
        slots.numbers :cell, count: 1, width: :byte, signed: false
        slots.fill_from_copy(&fill)
      end
      cells = table :cells, pack[:cell]
      n = 0
      game_loop { n = cells[0] }
    end
  end

  def filler(way)
    case way
    when :env_in_place then proc { |_copy, pack| MachineReads::Part.new(pack).env_in_place }
    when :env_in_a_method then proc { |_copy, pack| MachineReads::Part.new(pack).env_in_a_method }
    when :memo_in_place then proc { |_copy, pack| MachineReads::Part.new(pack).memo_in_place }
    when :memo_in_a_method then proc { |_copy, pack| MachineReads::Part.new(pack).memo_in_a_method }
    when :shell_in_a_method then proc { |_copy, pack| MachineReads::Part.new(pack).shell_in_a_method }
    when :env_below then proc { |_copy, pack| pack[:cell][0] = MachineReads::Bare.new.env_length }
    when :shell_below then proc { |_copy, pack| pack[:cell][0] = MachineReads::Bare.new.shell_step }
    end
  end
end

# The watch itself: what it stops while a run is watched, and what it leaves alone. A run in a
# Ractor is watched by a trace and a run in the main Ractor by methods in front, so each is asked
# in both.
module MachineReadsWatchCases
  Watch = VBlank::RubyCompiler::MachineReads

  # Each way of reading or writing the environment: ENV's own methods, those Ruby aliases,
  # Enumerable's, and each way of calling around it.
  def test_every_read_of_env_stops_a_watched_run
    # rubocop:disable VBlank/ReachAround -- each way of calling around ENV is what is asked here
    reads = {
      "[]" => -> { ENV["PATH"] }, "fetch" => -> { ENV.fetch("PATH", nil) }, "[]=" => -> { ENV["VBLANK_WATCHED"] = "1" },
      "to_a" => -> { ENV.to_a }, "map" => -> { ENV.map(&:itself) }, "dup" => -> { ENV.dup }, "clone" => -> { ENV.clone },
      "method(:[])" => -> { ENV.method(:[]).call("PATH") }, "send" => -> { ENV.send(:keys) },
      "__send__" => -> { ENV.__send__(:keys) }, "in a text" => -> { "#{ENV}" }, "splat" => -> { { **ENV.to_hash } },
      "instance_eval" => -> { ENV.instance_eval { fetch("PATH", nil) } },
      "count" => -> { ENV.count }, "sort" => -> { ENV.sort }, "size" => -> { ENV.size }
    }
    # rubocop:enable VBlank/ReachAround
    reads.each { |name, read| assert_equal :stopped, watched { read.call }, name }

    assert_nil ENV.fetch("VBLANK_WATCHED", nil), "the write was not stopped before it wrote"
  end

  def test_a_method_of_env_taken_before_the_run_stops_it
    fetch = ENV.method(:fetch) # rubocop:disable VBlank/ReachAround -- a Method taken early is what is asked

    assert_equal :stopped, watched { fetch.call("PATH", nil) }
  end

  def test_what_a_ractor_keeps_and_whether_the_build_is_a_shells_stop_a_watched_run
    assert_equal :stopped, watched { Ractor[:vblank_test_machine_reads] }
    assert_equal :stopped, watched { Ractor[:vblank_test_machine_reads] = 1 }
    assert_equal :stopped, watched { Ractor.store_if_absent(:vblank_test_machine_reads) { 1 } }
    assert_equal :stopped, watched { VBlank::Original.copies_hidden? }
    assert_equal Ractor.current.object_id, watched { Ractor.current.object_id }, "only the store is the machine's"
  end

  def test_a_run_inside_another_leaves_the_outer_one_watched
    outer = watched do
      inner = watched { ENV.size }
      [inner, ENV.size]
    end

    assert_equal :stopped, outer
  end

  def test_nothing_is_stopped_once_the_run_is_over
    watched { ENV.size }

    assert_kind_of Integer, ENV.size
    refute VBlank::Original.copies_hidden?
  end

  private

  def watched(&) = Watch.answer_unless_read(:stopped, &)
end

class TestMachineReadsWatch < Minitest::Test
  include MachineReadsWatchCases

  # Each Ractor watches its own thread: one that is not watched reads while the others are.
  def test_runs_in_several_ractors_at_once
    watching = Array.new(3) do
      Ractor.new { Array.new(200) { VBlank::RubyCompiler::MachineReads.answer_unless_read(:stopped) { ENV.size } }.uniq }
    end
    reading = Ractor.new { Array.new(200) { ENV.size }.all?(Integer) }

    assert_equal [[:stopped]] * 3, watching.map(&:value)
    assert reading.value
  end
end

class TestMachineReadsWatchInTheMainRactor < Minitest::Test
  include MachineReadsWatchCases

  runs_on_the_main_ractor!

  def test_runs_in_several_threads_at_once
    watching = Array.new(3) { Thread.new { Array.new(20) { watched { ENV.size } }.uniq } }
    reading = Thread.new { Array.new(200) { ENV.size }.all?(Integer) }

    assert_equal [[:stopped]] * 3, watching.map(&:value)
    assert reading.value
  end
end

# What would change the whole process is asked in a Ruby of its own: a `prepend` on ENV, a method
# or a refinement of its own, a stub, and a count of the traces set, taken by a `prepend` on
# TracePoint.
class TestMachineReadsInItsOwnProcess < Minitest::Test
  # Where this Ruby is (RbConfig) is read by the main Ractor alone.
  runs_on_the_main_ractor!

  # What each script starts with: `watched`, and `build`, which builds a game whose data pack has
  # a routine that calls a method the build works out in Ruby, and says whether a run was watched.
  SCRIPT_START = <<~'RUBY'
    require "digest"
    require "tmpdir"
    require "vblank"

    def watched(&) = VBlank::RubyCompiler::MachineReads.answer_unless_read("stopped", &)

    module Plain
      def self.sizes = [3, 4]

      class Part
        def total = Plain.sizes.sum
      end
    end

    @watched_runs = 0
    TracePoint.new(:call) { @watched_runs += 1 }
              .enable(target: VBlank::RubyCompiler::MachineReads.method(:answer_unless_read))

    def build(version)
      before = @watched_runs
      Dir.mktmpdir do |folder|
        copy = File.join(folder, "made_up.gba")
        File.binwrite(copy, "made up")
        from = VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => copy },
                                          settings_file: File.join(folder, "made_up.yml"),
                                          releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest("made up"), "size" => 7 } })
        game = proc do
          screen :bitmap
          pack = data_pack(from: from, version: version) do |slots|
            slots.numbers :cell, count: 1, width: :byte, signed: false
            slots.fill_from_copy { |_copy, filled| filled[:cell][0] = Plain::Part.new.total }
          end
          cells = table :cells, pack[:cell]
          n = 0
          game_loop { n = cells[0] }
        end
        settings = VBlank::RubyCompiler::Settings.new(allow: %w[Plain])
        VBlank.game("WATCHED", consoles: %i[gba], &VBlank::RubyCompiler.game_block(game, settings)).program
      end
      puts "built, a run watched: #{@watched_runs > before}"
    end
  RUBY

  def test_a_games_prepend_and_refinement_of_env_still_run
    script = <<~'RUBY'
      module Own
        def fetch(*given) = "own #{super}"
      end
      module Refined
        refine ENV.singleton_class do
          def [](name) = "refined #{super(name)}"
        end
      end
      using Refined
      ENV.singleton_class.prepend(Own)
      ENV["VBLANK_WATCHED"] = "value"
      puts ENV.fetch("VBLANK_WATCHED"), ENV["VBLANK_WATCHED"]
      puts watched { ENV.fetch("VBLANK_WATCHED") }, watched { ENV["VBLANK_WATCHED"] }
    RUBY

    assert_equal "own value\nrefined value\nstopped\nstopped\n", ran(script)
  end

  # minitest's `stub`, and a game's own wrapper, keep the old method under another name. A method
  # that calls `super` from a prepended module, kept so, would call itself for ever.
  def test_env_can_be_stubbed_and_wrapped_by_an_alias_after_a_watched_run
    script = <<~'RUBY'
      def stubbed(object, name, answer)
        owner = object.singleton_class
        owner.alias_method(:kept_by_stub, name)
        owner.define_method(name) { |*| answer }
        yield
      ensure
        owner.remove_method(name)
        owner.alias_method(name, :kept_by_stub)
        owner.remove_method(:kept_by_stub)
      end

      ENV["VBLANK_WATCHED"] = "value"
      build "1"
      stubbed(ENV, :fetch, 7) { puts ENV.fetch("VBLANK_WATCHED") }
      puts ENV.fetch("VBLANK_WATCHED")
      stubbed(Ractor, :[], 8) { puts Ractor[:vblank_test] }
      puts Ractor[:vblank_test].inspect
      class << ENV
        alias_method :fetch_unwrapped, :fetch
        def fetch(name, *given) = name == "VBLANK_WATCHED" ? "wrapped #{fetch_unwrapped(name, *given)}" : fetch_unwrapped(name, *given)
      end
      puts ENV.fetch("VBLANK_WATCHED"), watched { ENV.fetch("VBLANK_WATCHED") }
      build "2"
      puts ENV.fetch("VBLANK_WATCHED")
    RUBY

    assert_equal "built, a run watched: true\n7\nvalue\n8\nnil\nwrapped value\nstopped\n" \
                 "built, a run watched: true\nwrapped value\n", ran(script)
  end

  # A method that hides one of Object's makes YJIT compile again what it had compiled for every
  # object, and none of those reads a variable.
  def test_the_methods_in_front_hide_none_that_every_object_has
    script = <<~'RUBY'
      in_front = watched { VBlank::RubyCompiler::MachineReads::ENV_FRONT.instance_methods(false) }
      puts in_front.include?(:fetch)
      p in_front & %i[== != ! === class hash is_a? respond_to? method send object_id __id__ __send__]
    RUBY

    assert_equal "true\n[]\n", ran(script)
  end

  def test_a_method_a_game_gives_env_stops_a_watched_run
    script = <<~'RUBY'
      def ENV.settings = "set"
      puts watched { ENV.settings }, ENV.settings
    RUBY

    assert_equal "stopped\nset\n", ran(script)
  end

  # A module put in front later, whose method does not call `super`, answers before any method
  # behind it is reached.
  def test_a_later_prepend_that_answers_by_itself_stops_a_watched_run
    script = <<~'RUBY'
      module Own
        def values_at(*) = ["own"]
      end
      ENV.singleton_class.prepend(Own)
      puts watched { ENV.values_at("HOME") }, ENV.values_at("HOME").first
    RUBY

    assert_equal "stopped\nown\n", ran(script)
  end

  # A module put into ENV answers from itself, so none of the methods in front is reached.
  def test_a_module_env_is_extended_with_stops_a_watched_run
    script = <<~'RUBY'
      module Own
        def settings = "set"
      end
      ENV.extend(Own)
      puts watched { ENV.settings }, ENV.settings
    RUBY

    assert_equal "stopped\nset\n", ran(script)
  end

  # An UnboundMethod runs Ruby's own method, whichever object it is bound to and whenever.
  def test_an_unbound_method_of_envs_that_is_held_stops_a_watched_run
    script = <<~'RUBY'
      ENV["VBLANK_WATCHED"] = "value"
      FETCH = ENV.method(:fetch).unbind
      STORE = Ractor.method(:[]).unbind
      puts watched { FETCH.bind_call(ENV, "VBLANK_WATCHED") }, watched { FETCH.bind(ENV).call("VBLANK_WATCHED") }
      puts watched { STORE.bind_call(Ractor, :vblank_test) }.inspect
    RUBY

    assert_equal "stopped\nstopped\n\"stopped\"\n", ran(script)
  end

  # What a run watched by the trace slows is all that runs after it, so the log says when one is,
  # and why, and once for each reason.
  def test_a_run_watched_by_the_trace_is_logged_with_why
    reasons = {
      "a Ractor other than the main one" => <<~'RUBY',
        Ractor.new do
          VBlank.logger = VBlank::Logger.new($stdout, level: :info)
          2.times { VBlank::RubyCompiler::MachineReads.answer_unless_read(1) { 2 } }
        end.value
      RUBY
      "ENV has other modules" => "ENV.extend(Module.new)\n2.times { watched { 1 } }\n",
      "put in front of Ractor" => "Ractor.singleton_class.prepend(Module.new)\n2.times { watched { 1 } }\n",
      "a Method of ENV" => "HELD = ENV.method(:fetch)\n2.times { watched { 1 } }\n",
      "names another object" => "$VERBOSE = nil\nENV = ENV.to_h\n2.times { watched { 1 } }\n"
    }

    reasons.each do |why, script|
      said = ran("VBlank.logger = VBlank::Logger.new($stdout, level: :info)\n#{script}")
      lines = said.lines.grep(/\[machine reads\]/)

      assert_equal 1, lines.size, "#{why}: #{said}"
      assert_match why, lines.first
    end

    said = ran("VBlank.logger = VBlank::Logger.new($stdout, level: :info)\nwatched { 1 }\n")

    assert_empty said.lines.grep(/machine reads/), "the methods in front answer: nothing is logged"
  end

  # A thread killed as the methods go in front, or as they are taken away, leaves none there. The
  # kill comes from another thread as the module says it gained or lost `fetch`, so no race.
  def test_a_thread_killed_as_the_methods_go_in_front_or_are_taken_away_leaves_none_there
    script = <<~'RUBY'
      FRONT = VBlank::RubyCompiler::MachineReads::ENV_FRONT
      def FRONT.method_added(name) = kill_at(:method_added, name)
      def FRONT.method_removed(name) = kill_at(:method_removed, name)
      def FRONT.kill_at(moment, name)
        return unless name == :fetch && Thread.current[:kill_at] == moment

        Thread.current[:kill_at] = nil
        victim = Thread.current
        Thread.new { victim.kill }.join
      end

      %i[method_added method_removed].each do |moment|
        Thread.new do
          Thread.current[:kill_at] = moment
          watched { 1 }
        end.join
        left = -> { FRONT.instance_methods(false).size }
        puts "#{moment}: #{left.call} left, #{watched { ENV.size }}, #{left.call} left"
      end
    RUBY

    none = "0 left, stopped, 0 left"

    assert_equal "method_added: #{none}\nmethod_removed: #{none}\n", ran(script)
  end

  def test_an_error_of_envs_own_starts_at_the_line_that_read
    script = <<~'RUBY'
      build "1"
      begin
        ENV.fetch("VBLANK_NOPE")
      rescue KeyError => e
        puts File.basename(e.backtrace_locations.first.path)
      end
    RUBY

    assert_equal "built, a run watched: true\nscript.rb\n", ran(script)
  end

  # The builds `vblank build` makes note what they read, by modules of VBlank's in front of ENV.
  def test_a_build_in_the_main_ractor_with_no_later_prepend_sets_no_trace
    script = <<~'RUBY'
      module Counted
        @untargeted = 0
        class << self
          attr_accessor :untargeted
        end

        def enable(**given, &block)
          Counted.untargeted += 1 unless given.key?(:target)
          super
        end
      end
      TracePoint.prepend(Counted)
      build "1"
      require "vblank/live"
      VBlank::Live::BuildInputs.recording { build "2" }
      puts "traces without a target: #{Counted.untargeted}"
      puts "methods left in front: #{VBlank::RubyCompiler::MachineReads::ENV_FRONT.instance_methods.size}"
    RUBY

    assert_equal "built, a run watched: true\nbuilt, a run watched: true\ntraces without a target: 0\n" \
                 "methods left in front: 0\n", ran(script)
  end

  private

  # What a Ruby of its own prints for SCRIPT_START and +script+, run from a file as a game is. These
  # scripts ask about the watch a compiled routine is run under, so the routine is compiled: a
  # routine run as plain Ruby runs in a process of its own.
  def ran(script)
    Dir.mktmpdir do |folder|
      path = File.join(folder, "script.rb")
      File.write(path, SCRIPT_START + script)
      environment = { "VBLANK_CACHE_PACKS_PATH" => folder, "VBLANK_UNPACK" => "compiled" }
      said, status = Open3.capture2e(environment, RbConfig.ruby, "-I", VBlank.root.join("lib").to_s, path)

      assert status.success?, said[0, 3000]
      said
    end
  end
end
