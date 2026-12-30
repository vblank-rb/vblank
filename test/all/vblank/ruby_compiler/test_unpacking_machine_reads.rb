# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "yaml"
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

# What only the computer that builds the game knows, asked by a method of an object the routine
# makes itself, whose calls the build works out by running them in Ruby.
class MachineAsker
  def home = Dir.home.size
  def tilde = File.expand_path("~").size
  def zone = (Time.now.utc_offset / 3600) + 20
  def zone_of_a_time = Time.at(0).hour
  def new_time = Time.new.year % 100
  def shell = `hostname`.size
  def thread = Thread.new { ENV.fetch("VBLANK_TEST_MACHINE_READS", "none").size }.value
  def current = (Ractor.current[:vblank_test_machine_asker] ||= 7)

  def rescued
    ENV.fetch("VBLANK_TEST_MACHINE_READS", "none").size
  rescue Exception # rubocop:disable Lint/RescueException -- it swallows the build's own stop
    3
  end

  def below = [home, 1].sum

  def spawned = Process.spawn("exit 0").clamp(1, 2)
  def piped = IO.popen("hostname", &:read).size
  def ractor = Ractor.new { ENV.fetch("VBLANK_TEST_MACHINE_READS", "none").size }.value

  def today = Date.today.year % 100
  def date_time = DateTime.now.year % 100
  def real_path = File.realpath(".").size
  def real_dir_path = File.realdirpath("a").size
  def drawn = Kernel.rand(6)
  def drawn_by_random = Random.rand(6)
  def dated_time = Time.new(2000, 1, 2).yday
  def local_time = Time.local(2000).yday
  def working_folder = Dir.pwd.size

  def yaml_load = YAML.load("- 1\n- 2").size
  def yaml_safe_load = YAML.safe_load("- 1\n- 2\n- 3").size
  def yaml_dump = [1].to_yaml.size
  def seeded = Random.new(1).rand(6)

  def joined = File.join("a", "b").size
  def base = File.basename("x/y.bin").size
  def full_path = File.expand_path("/vblank_test/../a.bin").size
  def in_full_folder = File.expand_path("a.bin", "/vblank_test").size
  def zone_given = Time.at(0, in: "+02:00").hour
  def date_with_zone = Time.new(2000, 1, 2, 3, 4, 5, "+02:00").hour

  def rescued_error
    [1, 2].fetch(9)
  rescue Exception # rubocop:disable Lint/RescueException -- an error of the routine's own
    3
  end

  # The routine that puts what the method +name+ gives in the first cell.
  def self.filler(name)
    case name
    when :home then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.home }
    when :tilde then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.tilde }
    when :zone then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.zone }
    when :zone_of_a_time then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.zone_of_a_time }
    when :new_time then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.new_time }
    when :shell then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.shell }
    when :thread then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.thread }
    when :current then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.current }
    when :rescued then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.rescued }
    when :below then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.below }
    when :spawned then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.spawned }
    when :piped then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.piped }
    when :ractor then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.ractor }
    when :joined then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.joined }
    when :base then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.base }
    when :full_path then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.full_path }
    when :in_full_folder then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.in_full_folder }
    when :zone_given then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.zone_given }
    when :date_with_zone then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.date_with_zone }
    when :rescued_error then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.rescued_error }
    when :today then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.today }
    when :date_time then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.date_time }
    when :real_path then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.real_path }
    when :real_dir_path then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.real_dir_path }
    when :drawn then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.drawn }
    when :drawn_by_random then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.drawn_by_random }
    when :dated_time then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.dated_time }
    when :local_time then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.local_time }
    when :working_folder then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.working_folder }
    when :yaml_load then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.yaml_load }
    when :yaml_safe_load then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.yaml_safe_load }
    when :yaml_dump then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.yaml_dump }
    when :seeded then proc { |_copy, pack| pack[:cell][0] = MachineAsker.new.seeded }
    when :copy then proc { |copy, pack| pack[:cell][0] = copy.byte(3) }
    end
  end
end

# Each call above in a small game with a data pack. A build in a Ractor watches the call another way
# than one in the main Ractor, so each case is played in both.
module MachineAskerCases
  include RubyAnswers
  include MadeUpOriginal

  READ_ABOVE = "read it above the unpacking routine, keep it in a constant, and read that here."
  NO_THREAD = "do the work here without a thread or a Ractor."
  GIVE_THE_ZONE = 'give the zone, for example `in: "UTC"`.'
  SEED_FIX = "use a generator with a seed, for example `Random.new(1).rand(6)`."

  def test_the_home_folder_is_refused = assert_machine_read(:home, "`Dir.home`")
  def test_a_path_from_the_home_folder_is_refused = assert_machine_read(:tilde, "`File.expand_path`")
  def test_the_clock_and_its_time_zone_are_refused = assert_machine_read(:zone, "`Time.now`")
  def test_a_time_in_the_machines_own_zone_is_refused = assert_machine_read(:zone_of_a_time, "`Time.at`", fix: GIVE_THE_ZONE)
  def test_a_time_of_a_date_with_no_zone_is_refused = assert_machine_read(:dated_time, "`Time.new`", fix: GIVE_THE_ZONE)
  def test_a_local_time_is_refused = assert_machine_read(:local_time, "`Time.local`", fix: 'give the zone: use `Time.new` with `in: "UTC"`.')
  def test_the_date_of_today_is_refused = assert_machine_read(:today, "`Date.today`")
  def test_the_date_and_time_of_now_is_refused = assert_machine_read(:date_time, "`DateTime.now`")
  def test_a_real_path_of_the_working_folder_is_refused = assert_machine_read(:real_path, "`File.realpath`")
  def test_a_real_folder_path_is_refused = assert_machine_read(:real_dir_path, "`File.realdirpath`")
  def test_a_random_number_from_kernel_is_refused = assert_machine_read(:drawn, "`Kernel.rand`", fix: SEED_FIX)
  def test_a_random_number_from_random_is_refused = assert_machine_read(:drawn_by_random, "`Random.rand`", fix: SEED_FIX)
  def test_a_time_made_now_is_refused = assert_machine_read(:new_time, "`Time.new`")
  def test_a_shell_command_is_refused = assert_machine_read(:shell, "A shell command in backticks")
  def test_a_thread_is_refused = assert_machine_read(:thread, "`Thread.new`", fix: NO_THREAD)
  def test_what_the_current_ractor_keeps_is_refused = assert_machine_read(:current, "`Ractor`")
  def test_a_command_spawned_is_refused = assert_machine_read(:spawned, "`Process.spawn`")
  def test_a_command_piped_is_refused = assert_machine_read(:piped, "`IO.popen`")
  def test_a_ractor_started_is_refused = assert_machine_read(:ractor, "`Ractor.new`", fix: NO_THREAD)

  # The routine's own rescue takes the stop, so the build stops by what it noted.
  def test_a_read_whose_stop_is_rescued_is_refused = assert_machine_read(:rescued, "`ENV`", lines_down: 1)

  def test_a_read_some_calls_down_names_the_lines_that_called_it
    words = asker_refusal(:below)

    assert_match(/\A#{line_of(:home)}: `Dir.home` cannot run/, words)
    assert_match(/Called from #{line_of(:below)}, from test_unpacking_machine_reads.rb:\d+\.\z/, words)
  end

  def test_joined_names_build = assert_builds(:joined, 3)
  def test_the_last_name_of_a_path_builds = assert_builds(:base, 5)
  def test_a_full_path_expanded_builds = assert_builds(:full_path, "/a.bin".size)
  def test_a_path_in_a_full_folder_builds = assert_builds(:in_full_folder, "/vblank_test/a.bin".size)
  def test_a_time_with_its_zone_given_builds = assert_builds(:zone_given, 2)
  def test_a_date_with_its_zone_given_builds = assert_builds(:date_with_zone, 3)
  def test_an_error_the_routine_rescues_builds = assert_builds(:rescued_error, 3)
  def test_yaml_read_builds = assert_builds(:yaml_load, 2)
  def test_yaml_read_safely_builds = assert_builds(:yaml_safe_load, 3)
  def test_yaml_written_builds = assert_builds(:yaml_dump, "---\n- 1\n".size)
  def test_a_number_drawn_from_a_seed_builds = assert_builds(:seeded, Random.new(1).rand(6))

  def test_a_read_of_the_copy_builds
    assert_equal MadeUpOriginal::COPY.getbyte(3), asker_answer(:copy)
  end

  private

  def answer_parts = [*super, "MachineAsker"]

  def line_of(method, lines_down = 0)
    file, line = MachineAsker.instance_method(method).source_location
    "#{File.basename(file)}:#{line + lines_down}"
  end

  # The words are ENV's, with the thing's own name and the line that asks.
  def assert_machine_read(method, what, lines_down: 0, fix: READ_ABOVE)
    words = asker_refusal(method)

    assert_match(/\A#{line_of(method, lines_down)}: #{Regexp.escape(what)} cannot run on the console\.$/, words)
    assert_match(/this code runs after the build\.$/, words)
    assert_match(/^To fix this, #{Regexp.escape(fix)}$/, words)
  end

  def assert_builds(method, answer) = assert_equal(answer, asker_answer(method))

  def asker_refusal(method) = assert_raises(VBlank::RubyCompiler::Refused) { asker_answer(method) }.message

  # What the first cell holds in the game, played.
  def asker_answer(method)
    fill = MachineAsker.filler(method)
    Dir.mktmpdir do |folder|
      from = original(folder)
      played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1", cache: false) do |slots|
          slots.numbers :cell, count: 1, width: :byte, signed: false
          slots.fill_from_copy(&fill)
        end
        cells = table :cells, pack[:cell]
        n = 0
        game_loop { n = cells[0] }
      end.var(:n)
    end
  end
end

class TestMachineAsker < Minitest::Test
  include MachineAskerCases
end

class TestMachineAskerInTheMainRactor < Minitest::Test
  include MachineAskerCases

  runs_on_the_main_ractor!

  # Methods in front are handed the arguments, so they can say which folder was asked for.
  def test_a_refusal_says_which_folder_was_read
    assert_match(/It reads the home folder of the machine/, asker_refusal(:home))
    assert_match(/It reads the home folder of the machine/, asker_refusal(:tilde))
    assert_match(/It reads the working folder of the machine/, asker_refusal(:working_folder))
    assert_match(/It reads the working folder of the machine/, asker_refusal(:real_path))
  end

  def test_a_refusal_says_whether_the_clock_or_the_time_zone_was_read
    assert_match(/It reads the clock of the machine/, asker_refusal(:zone))
    assert_match(/It reads the clock of the machine/, asker_refusal(:new_time))
    assert_match(/It reads the time zone of the machine/, asker_refusal(:zone_of_a_time))
    assert_match(/It reads the time zone of the machine/, asker_refusal(:dated_time))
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

  def test_what_only_this_computer_knows_stops_a_watched_run
    utc = Time.at(0, in: "UTC").freeze
    reads = {
      "Dir.home" => -> { Dir.home }, "Dir.pwd" => -> { Dir.pwd }, "a path from ~" => -> { File.expand_path("~/a") },
      "a path from here" => -> { File.expand_path("a") }, "a folder from ~" => -> { File.expand_path("a", "~") },
      "absolute_path" => -> { File.absolute_path("a") }, "Pathname" => -> { Pathname.new("~").expand_path },
      "Time.now" => -> { Time.now(in: "UTC") }, "Time.new" => -> { Time.new }, "Time.new, a date" => -> { Time.new(2000, 1, 2) },
      "Time.new, words" => -> { Time.new("2000-01-02 03:04:05") }, "Time.at" => -> { Time.at(0) }, "Time.local" => -> { Time.local(2000) },
      "getlocal" => -> { utc.getlocal }, "localtime" => -> { utc.dup.localtime }, "a shell" => -> { `exit 0` },
      "system" => -> { system("exit 0") }, "Kernel.system" => -> { Kernel.system("exit 0") }, "IO.popen" => -> { IO.popen("exit 0", &:read) },
      "Thread.new" => -> { Thread.new { 1 }.value }, "Ractor.current[]" => -> { Ractor.current[:vblank_test_machine_reads] },
      "Ractor.current[]=" => -> { Ractor.current[:vblank_test_machine_reads] = 1 },
      "Date.today" => -> { Date.today }, "DateTime.now" => -> { DateTime.now }, "realpath" => -> { File.realpath(".") },
      "realdirpath" => -> { File.realdirpath("a") }, "Kernel.rand" => -> { Kernel.rand(6) }, "Random.rand" => -> { Random.rand(6) },
      "Ractor.new" => -> { Ractor.new { 1 }.value }
    }
    reads.each { |name, read| assert_equal :stopped, watched { read.call }, name }
  end

  def test_what_every_computer_answers_alike_goes_on
    utc = Time.at(0, in: "UTC").freeze
    asked = {
      "a full path" => -> { File.expand_path("/vblank_test/../a") }, "a full folder" => -> { File.expand_path("a", "/vblank_test") },
      "folders in a full one" => -> { File.expand_path("a", "/vblank_test/b") }, "File.join" => -> { File.join("~", "a") },
      "Time.at" => -> { Time.at(5, in: "+02:00").hour }, "Time.at, parts" => -> { Time.at(5, 6, :millisecond, in: "UTC").usec },
      "Time.utc" => -> { Time.utc(2000, 1, 2).yday }, "Time.new, in:" => -> { Time.new(2000, 1, 2, in: "+02:00").utc_offset },
      "Time.new, a zone" => -> { Time.new(2000, 1, 2, 3, 4, 5, "+02:00").utc_offset },
      "Time.new, words" => -> { Time.new("2000-01-02 03:04:05 +02:00").utc_offset },
      "getlocal" => -> { utc.getlocal("+02:00").hour }, "Thread.current" => -> { Thread.current.name.to_s },
      "realpath of a full path" => -> { File.realpath("/") }, "realdirpath of a full one" => -> { File.realdirpath("/vblank_test") },
      "a seeded draw" => -> { Random.new(1).rand(6) }, "YAML.load" => -> { YAML.load("a: 1") },
      "YAML.safe_load" => -> { YAML.safe_load("- 1") }, "to_yaml" => -> { { "a" => 1 }.to_yaml }
    }
    asked.each { |name, read| assert_equal read.call, watched { read.call }, name }
  end

  # Ruby's YAML library keeps a cache in its Ractor's store, which is no read of the game's.
  def test_a_yaml_file_is_read_in_a_watched_run
    Dir.mktmpdir do |folder|
      path = File.join(folder, "sizes.yml")
      File.write(path, "a: 1\n")

      assert_equal({ "a" => 1 }, watched { YAML.load_file(path) })
    end
  end

  # The run ends with an answer, or with an error of its own that came of the stop.
  def test_a_stop_the_run_rescues_still_counts
    rescued = lambda do |&after|
      ENV.size
    rescue Exception # rubocop:disable Lint/RescueException -- the stop is one
      after.call
    end

    assert_equal :stopped, watched { rescued.call { 3 } }
    assert_equal :stopped, watched { rescued.call { raise ArgumentError, "after the stop" } }
  end

  def test_an_error_of_the_runs_own_is_raised_as_it_was
    error = assert_raises(ArgumentError) { watched { raise ArgumentError, "its own" } }

    assert_equal "its own", error.message
    assert_kind_of Integer, ENV.size
    assert_kind_of String, Dir.home
    assert_kind_of Time, Time.now
  end

  # A step resumes the Fiber made by the first one, before the run was watched.
  def test_a_read_as_an_enumerator_stepped_before_the_run_is_stepped_again
    steps = Enumerator.new do |given|
      given << 1
      given << ENV.size
    end
    steps.next

    assert_equal :stopped, watched { steps.next }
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

  # A thread that is not watched uses Ruby as ever while the methods are in front for another.
  def test_a_thread_not_watched_goes_on_while_another_is
    asked = Queue.new
    answers = Queue.new
    other = Thread.new do
      asked.pop
      answers << [Dir.home, File.expand_path("~"), Time.new.class, Time.at(0).class, Thread.new { 5 }.value, `echo a`.strip]
    end
    seen = watched do
      asked << :go
      answers.pop
    end
    other.join

    assert_equal [Dir.home, Dir.home, Time, Time, 5, "a"], seen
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

  # Whatever a run came to, a game's own use of Ruby afterwards is Ruby's, with nothing printed.
  # A method left in front would call itself for ever once it is kept by another name, as
  # minitest's `stub` keeps it.
  def test_nothing_is_left_in_front_of_ruby_after_a_run
    script = <<~'RUBY'
      def stubbed(owner, name)
        owner.alias_method(:kept_by_stub, name)
        owner.define_method(name) { |*| "stubbed" }
        yield
      ensure
        owner.remove_method(name)
        owner.alias_method(name, :kept_by_stub)
        owner.remove_method(:kept_by_stub)
      end

      $VERBOSE = true
      [proc { 1 }, proc { Dir.home }, proc { raise "its own" }, proc { throw :out }].each do |run|
        catch(:out) { watched(&run) }
      rescue RuntimeError
        nil
      end
      Thread.new { watched { Thread.current.kill } }.join
      puts $VERBOSE.inspect

      ENV["VBLANK_WATCHED"] = "value"
      stubbed(ENV.singleton_class, :fetch) { puts ENV.fetch("VBLANK_WATCHED") }
      stubbed(Time.singleton_class, :now) { puts Time.now }
      stubbed(Dir.singleton_class, :home) { puts Dir.home }
      stubbed(File.singleton_class, :expand_path) { puts File.expand_path("a") }
      stubbed(Thread.singleton_class, :new) { puts Thread.new }
      stubbed(Random.singleton_class, :rand) { puts Random.rand }
      puts ENV.fetch("VBLANK_WATCHED"), Time.now.class, Dir.home == ENV["HOME"], File.expand_path("/a/../b"), Thread.new { 5 }.value
    RUBY

    home = Dir.home == ENV.fetch("HOME", nil)

    assert_equal "true\n#{"stubbed\n" * 6}value\nTime\n#{home}\n/b\n5\n", ran(script)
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

  # Ruby names a game started by a relative path (`ruby two.rb`) that way in `__FILE__`.
  def test_a_path_from_the_games_own_file_goes_on_however_the_game_was_started
    script = <<~'RUBY'
      puts watched { File.basename(File.expand_path("../data.txt", __FILE__)) }
      puts watched { File.basename(File.expand_path(__FILE__)) }
      puts watched { File.basename(File.expand_path("data.txt", File.dirname(__FILE__))) }
      puts watched { File.basename(File.realpath(__FILE__)) }
      puts watched { File.expand_path("data.txt") }
      puts watched { File.expand_path("../data.txt", "other.rb") }
    RUBY
    answers = "data.txt\nscript.rb\ndata.txt\nscript.rb\nstopped\nstopped\n"

    assert_equal answers, ran(script, started_by: :relative_path)
    assert_equal answers, ran(script)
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
  def ran(script, started_by: :full_path)
    Dir.mktmpdir do |folder|
      path = File.join(folder, "script.rb")
      File.write(path, SCRIPT_START + script)
      environment = { "VBLANK_CACHE_PACKS_PATH" => folder, "VBLANK_UNPACK" => "compiled" }
      named = started_by == :relative_path ? "script.rb" : path
      said, status = Open3.capture2e(environment, RbConfig.ruby, "-I", VBlank.root.join("lib").to_s, named, chdir: folder)

      assert status.success?, said[0, 3000]
      said
    end
  end
end
