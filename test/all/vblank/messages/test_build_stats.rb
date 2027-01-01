# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"
require "fileutils"
require "tmpdir"

BuildStatsBall = Struct.new(:zorblat_x, :zorblat_y)

# The file a build leaves in the game's build folder, which says where its time went
# (Messages::BuildStats).
class TestBuildStats < Minitest::Test
  RUBY = RbConfig.ruby.freeze
  LIB = VBlank.root.join("lib").to_s.freeze

  # Names no line of the file may hold: the game's own words.
  GAME_WORDS = /zorblat|secret_step|TOPSECRET/

  # What the file says at a line that makes a place keep whole numbers and fractions both.
  BOTH_KINDS_SENTENCE = "This place is given whole numbers and fractions. To drop the byte and the extra code, " \
                        "write every number you give it with a decimal point (0.0, 3.0), the first one too. " \
                        "A division then gives a fraction."

  # The stored answers a build asks while the program is being written, which it does not keep.
  ASKED_AS_WRITTEN = %w[stacking_picture scenery_reached].freeze

  # A local, a field of an object and an item of an Array each start as a whole number and are
  # given a fraction, and a local that starts as a fraction is given a whole number. Each line that
  # gives the other kind is marked.
  MIXED = lambda do
    progress.step "reading the zorblat levels"
    screen :bitmap
    zorblat_speed = 0
    zorblat_ball = BuildStatsBall.new(0, 0)
    zorblat_trail = [0, 0, 0]
    zorblat_at = 0
    zorblat_drift = 0.5
    game_loop do
      zorblat_speed += 0.5 if held(:right) # gives: local
      zorblat_ball.zorblat_x += 0.25 # gives: field
      zorblat_trail[zorblat_at] += 0.5 # gives: item
      zorblat_at = (zorblat_at + 1) % 3
      zorblat_drift = 1 if held(:left) # gives: drift
      fill_rect zorblat_drift.to_i, 50, 8, 8, :white
      fill_rect zorblat_speed.to_i, (zorblat_trail[zorblat_at] / 2).to_i, 8, 8, :white
      fill_rect zorblat_ball.zorblat_x.to_i, 30, 8, 8, :white
    end
  end

  # A local, a field and an item that start as fractions, each given a whole number, and a local
  # given another that holds both.
  WHOLE_LATER = lambda do
    screen :bitmap
    zorblat_speed = 0.0
    zorblat_copy = 0.0
    zorblat_ball = BuildStatsBall.new(0.0, 0)
    zorblat_trail = [0.0, 0.0]
    game_loop do
      zorblat_speed += 0.5
      zorblat_speed = 0 if held(:left) # gives: whole local
      zorblat_copy = zorblat_speed if held(:up) # gives: copy
      zorblat_ball.zorblat_x = 0 if held(:right) # gives: whole field
      zorblat_trail[1] = 0 if held(:down) # gives: whole item
      fill_rect (zorblat_ball.zorblat_x / 2).to_i, (zorblat_copy / 2).to_i, 8, 8, :white
      fill_rect zorblat_speed.to_i, (zorblat_trail[1] / 2).to_i, 8, 8, :white
    end
  end

  # WHOLE_LATER after the file's advice: every number is written with a decimal point.
  ADVICE_TAKEN = lambda do
    screen :bitmap
    zorblat_speed = 0.0
    zorblat_copy = 0.0
    zorblat_ball = BuildStatsBall.new(0.0, 0)
    zorblat_trail = [0.0, 0.0]
    game_loop do
      zorblat_speed += 0.5
      zorblat_speed = 0.0 if held(:left)
      zorblat_copy = zorblat_speed if held(:up)
      zorblat_ball.zorblat_x = 0.0 if held(:right)
      zorblat_trail[1] = 0.0 if held(:down)
      fill_rect (zorblat_ball.zorblat_x / 2).to_i, (zorblat_copy / 2).to_i, 8, 8, :white
      fill_rect zorblat_speed.to_i, (zorblat_trail[1] / 2).to_i, 8, 8, :white
    end
  end

  # Reads the count of frames, so its cartridge is made from a copy of the program, with loops
  # that each ask for the plan of the whole game.
  LOOPS = lambda do
    screen :bitmap
    turns = 0
    game_loop do
      turns = frames_since_power_on % 4
      6.times { |row| repeat(turns) { pixel row, 0, :red } }
    end
  end

  # A build of +game+ for the Advance recorded in +path+, and what it logged.
  private def recorded_build(path, game = MIXED, title: "TOPSECRET")
    said = StringIO.new
    saved = VBlank.logger
    VBlank.logger = VBlank::Logger.new(said, level: :info)
    VBlank::Messages::BuildStats.recording(path, console: :gba, made_by: "a test", setting: "on") do
      VBlank.build(title, console: :gba, out: StringIO.new, err: StringIO.new, &game)
    end
    said.string
  ensure
    VBlank.logger = saved
  end

  private def stats_of(game = MIXED)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "stats.txt")
      recorded_build(path, game)
      File.read(path)
    end
  end

  private def line_marked(mark) = File.foreach(__FILE__).with_index(1).find { |line, _| line.end_with?("# gives: #{mark}\n") }.last

  def test_a_build_records_its_versions_readings_steps_and_stored_answers
    text = stats_of

    assert_includes text, "vblank: #{VBlank::VERSION}"
    assert_match(/^ruby: #{Regexp.escape(RUBY_VERSION)}, YJIT (on|off)$/, text)
    assert_includes text, "console: gba\n"
    assert_match(/^reading 1: \d+\.\d s CPU; read again: .*fields of objects the game changes: \d+/, text)
    assert_match(/^reading 2: \d+\.\d s CPU; /, text)
    assert_match(/^reading \d+: \d+\.\d s CPU; found nothing new(, peak memory \d+ MB)?$/, text)
    assert_match(/^step Checking for mistakes: \d+\.\d\d s, \d+\.\d\d s CPU/, text)
    assert_match(/^step Assembling cartridge: /, text)
    assert_match(/^ {2}lowering_plan: asked \d+, worked out \d+, of them again 0, on a program not finished \d+, dropped \d+/, text)
    assert_match(/^end of build: \d+\.\d\d s, \d+\.\d\d s CPU/, text)
    refute_match(/^now:/, text)
  end

  def test_the_file_holds_no_name_of_the_game_and_no_folder_of_this_machine
    text = stats_of

    refute_match GAME_WORDS, text
    [Dir.home, VBlank.root.to_s, __dir__, Dir.tmpdir].each { |folder| refute_includes text, folder }
  end

  private def assert_lines_named(text, marks)
    marks.each do |mark|
      assert_includes text, "  test_build_stats.rb:#{line_marked(mark)}: #{BOTH_KINDS_SENTENCE}\n"
    end
    assert_equal marks.size, text.scan(BOTH_KINDS_SENTENCE).size, text
  end

  def test_a_place_given_whole_numbers_and_fractions_is_named_by_the_line_that_gives_the_other_kind
    assert_lines_named(stats_of, ["local", "field", "item", "drift"])
  end

  def test_a_place_that_starts_as_a_fraction_is_named_by_the_line_that_gives_it_a_whole_number
    assert_lines_named(stats_of(WHOLE_LATER), ["whole local", "copy", "whole field", "whole item"])
  end

  def test_the_advice_followed_leaves_no_place_that_keeps_both
    refute_includes stats_of(ADVICE_TAKEN), "whole numbers and fractions"
  end

  # A game and its effect packs can name a phase of the build, in words of their own.
  def test_a_phase_the_game_names_keeps_its_time_and_not_its_name
    assert_match(/^step named by the game: \d+\.\d\d s, /, stats_of)
  end

  def test_a_game_that_mixes_no_numbers_names_no_line
    refute_includes stats_of(LOOPS), BOTH_KINDS_SENTENCE
  end

  def test_no_stored_answer_about_a_finished_program_is_worked_out_twice
    [MIXED, LOOPS].each do |game|
      answers = stats_of(game).scan(/^ {2}(\w+): asked \d+, worked out \d+, of them again (\d+), on a program not finished (\d+)/)

      refute_empty answers
      assert_empty(answers.reject { |_, again, _| again == "0" })
      assert_empty(answers.reject { |name, _, unfinished| unfinished == "0" || ASKED_AS_WRITTEN.include?(name) })
    end
  end

  def test_the_log_and_the_file_give_one_count_of_each_reading
    Dir.mktmpdir do |dir|
      path = File.join(dir, "stats.txt")
      said = recorded_build(path)

      logged = said.scan(/\[reading\] (\d+): (\d+\.\d+) s CPU/)
      assert_equal logged, File.read(path).scan(/^reading (\d+): (\d+\.\d+) s CPU/)
      refute_empty logged
      assert_match(/names the game changes: .*zorblat_speed/, said) # the log adds the names
    end
  end

  def test_a_reason_in_the_words_of_another_is_told_by_its_kind_alone
    Dir.mktmpdir do |dir|
      path = File.join(dir, "stats.txt")
      VBlank::Messages::BuildStats.recording(path, console: :gba, made_by: "a test", setting: "on") do
        VBlank::Messages::BuildStats.report_outcome(:unpacking_gave_up, gave_up: "it calls `zorblat`, which only the compiled way offers") { "" }
        VBlank::Messages::BuildStats.report_outcome(:unpacking_gave_up, gave_up: "it raises NameError: undefined zorblat in /Users/x/game.rb") { "" }
        VBlank::Messages::BuildStats.report_outcome(:unpacking_gave_up, gave_up: "something TOPSECRET nobody wrote down") { "" }
      end
      text = File.read(path)

      refute_match GAME_WORDS, text
      assert_includes text, "data pack unpacking: compiled, as the plain Ruby run gave up: it uses what only the compiled way offers\n"
      assert_includes text, "data pack unpacking: compiled, as the plain Ruby run gave up: it raised an error\n"
      assert_includes text, "data pack unpacking: compiled, as the plain Ruby run gave up: another reason (VBLANK_LOG=info gives it)\n"
    end
  end

  def test_the_record_of_the_build_before_is_kept_beside_it
    Dir.mktmpdir do |dir|
      path = File.join(dir, "stats.txt")
      recorded_build(path, MIXED)
      first = File.read(path)
      recorded_build(path, LOOPS)

      assert_equal first, File.read(File.join(dir, "stats.previous.txt"))
      refute_equal first, File.read(path)
      assert_equal %w[stats.previous.txt stats.txt], Dir.children(dir).sort
    end
  end

  def test_a_place_that_cannot_be_written_costs_no_build
    Dir.mktmpdir do |dir|
      blocker = File.join(dir, "file")
      File.write(blocker, "not a folder")

      recorded_build(File.join(blocker, "stats.txt"))

      assert_equal "not a folder", File.read(blocker)
    end
  end

  # A script that builds its game by calling the library, as a port's does. The second reading of
  # its game ends the process with no warning, as a person who stops a long build does.
  STOPPED_BUILD = <<~'RUBY'
    require "vblank"

    readings = 0
    Ball = Struct.new(:x)
    VBlank.build("STOPPED", console: :gba, out: $stdout, err: $stderr) do
      readings_file = File.join(__dir__, "readings")
      File.write(readings_file, "x", mode: "a")
      Process.kill(:KILL, Process.pid) if File.size(readings_file) > 1 && ENV["STOP_THE_BUILD"]
      screen :bitmap
      ball = Ball.new(0)
      game_loop do
        ball.x += 1
        fill_rect ball.x, 10, 8, 8, :white
      end
    end
  RUBY

  # The script in a folder of its own, run with +environment+: its output, status and the file
  # VBLANK_BUILD_STATS named, the console before its ending.
  private def run_library_build(environment)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "build.rb"), STOPPED_BUILD)
      stats = File.join(dir, "out", "stats-gba.txt")
      out, status = Open3.capture2e({ "VBLANK_BUILD_STATS" => File.join(dir, "out", "stats.txt") }.merge(environment),
                                    RUBY, "-I", LIB, "build.rb", chdir: dir)
      yield out, status, (File.read(stats) if File.file?(stats))
    end
  end

  def test_each_console_of_one_command_writes_a_file_of_its_own_at_the_path_asked_for
    in_small_game_folder do |dir|
      File.write(File.join(dir, "game.rb"), SMALL_GAME.sub("%i[gba]", "%i[gba gbc]"))

      out, status = Open3.capture2e({ "VBLANK_BUILD_STATS" => File.join(dir, "one.txt") }, RUBY, BIN, "build", "game.rb", chdir: dir)

      assert status.success?, out
      assert_equal %w[one-gba.txt one-gbc.txt], Dir.children(dir).grep(/one/).sort
      assert_includes File.read(File.join(dir, "one-gbc.txt")), "console: gbc\n"
    end
  end

  def test_a_path_asked_for_that_cannot_be_opened_costs_no_build_and_leaves_nothing
    Dir.mktmpdir do |dir|
      folder = File.join(dir, "out", "folder")
      FileUtils.mkdir_p(folder)
      ["~nosuchuser-vblank/stats.txt", folder, "#{folder}/"].each do |asked|
        File.write(File.join(dir, "build.rb"), STOPPED_BUILD)
        out, status = Open3.capture2e({ "VBLANK_BUILD_STATS" => asked }, RUBY, "-I", LIB, "build.rb", chdir: dir)

        assert status.success?, "#{asked}: #{out}"
      end
      assert_equal %w[build.rb out readings], Dir.children(dir).sort
      assert_equal %w[folder], Dir.children(File.join(dir, "out"))
      assert_empty Dir.children(folder)
    end
  end

  # Several builds of a game that does not change, each told to write its cartridge elsewhere, the
  # last reading of each kept as `vblank build` keeps it.
  KEPT_COMMANDS = <<~'RUBY'
    require "vblank"
    require "vblank/cli"

    VBlank::RubyCompiler::KnownSeed.with(folder: File.join(__dir__, "known"), forced: true) do
      3.times { VBlank::CLI.start(["build", "--output", "out.gba", "game.rb"]) }
    end
  RUBY

  READ_TWICE = <<~RUBY
    require "vblank"

    Ball = Struct.new(:x)
    VBlank.game("KEPT", consoles: %i[gba]) do
      screen :bitmap
      ball = Ball.new(0)
      game_loop do
        ball.x += 1
        fill_rect ball.x, 10, 8, 8, :white
      end
    end
  RUBY

  # The record's own files are in the build folder, whose list of names is no input of a build.
  def test_a_game_built_elsewhere_with_a_build_folder_there_is_built_from_its_kept_reading
    base = VBlank.root.join(".cache", "vblank").tap(&:mkpath)
    Dir.mktmpdir("build-stats-", base.to_s) do |dir|
      File.write(File.join(dir, "game.rb"), READ_TWICE)
      File.write(File.join(dir, "commands.rb"), KEPT_COMMANDS)
      FileUtils.mkdir_p(File.join(dir, "build"))

      out, status = Open3.capture2e({ "VBLANK_BUILD_STATS" => nil }, RUBY, "-I", LIB, "commands.rb", chdir: dir)

      assert status.success?, out
      last = File.read(File.join(dir, "build", ".build-stats-gba.txt"))
      assert_includes last, "known seed: used: the game is unchanged, one reading\n"
    end
  end

  # A build whose reads are recorded, as `vblank run` records them, and recorded in a file, which
  # asks the system for the peak memory.
  RECORDED_READS = <<~'RUBY'
    require "vblank"
    require "vblank/live"
    require "stringio"

    seconds = 0
    long = -> { seconds += 60 } # every look at the clock finds a minute gone
    recorder = VBlank::Live::BuildInputs.recording(game_folder: __dir__) do
      VBlank::Messages::BuildStats.recording(File.join(__dir__, "stats.txt"), console: :gba, made_by: "a test", setting: "on",
                                             clock: long) do
        VBlank.build("READS", console: :gba, out: StringIO.new, err: StringIO.new) { game_loop { clear_screen :blue } }
      end
    end
    puts recorder.paths.keys.grep(/fiddle/)
  RUBY

  def test_what_the_record_loads_is_no_input_of_the_build
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "build.rb"), RECORDED_READS)

      out, status = Open3.capture2e(RUBY, "-I", LIB, "build.rb", chdir: dir)

      assert status.success?, out
      assert_empty out
      stats = File.read(File.join(dir, "stats.txt"))
      assert_match(/^end of build: .*, peak memory \d+ MB$/, stats) unless Gem.win_platform?
    end
  end

  # A build of a few hundred milliseconds would pay more to load what reads the memory than for all
  # the rest of its record, so only a build that has run a while has the figure.
  SHORT_AND_LONG = <<~'RUBY'
    require "vblank"

    [1.0, VBlank::Messages::BuildStats::MEMORY_AFTER_SECONDS].each do |ran|
      seconds = 0.0
      stats = File.join(__dir__, "ran-#{ran.to_i}.txt")
      VBlank::Messages::BuildStats.recording(stats, console: :gba, made_by: "a test", setting: "on", clock: -> { seconds }) do
        seconds = ran
        VBlank::Messages::BuildStats.report_reading(1, 0.5, []) { "" }
      end
      puts "#{ran.to_i} #{$LOADED_FEATURES.grep(/fiddle/).empty?} #{File.read(stats).scan("peak memory").size}"
    end
  RUBY

  def test_the_memory_is_read_only_once_a_build_has_run_a_while
    skip_for_machine "this machine gives no peak memory" if Gem.win_platform?

    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "clock.rb"), SHORT_AND_LONG)

      out, status = Open3.capture2e(RUBY, "-I", LIB, "clock.rb", chdir: dir)

      assert status.success?, out
      short, long = out.lines.map(&:split)
      assert_equal %w[1 true 0], short, out
      assert_equal "2", long.last, out # at its reading and at its end
    end
  end

  # What a reading keeps in a record of its own and does not add to what it knows.
  NOT_FACTS = %w[
    Places::HashPresent Places::SetupMakeOnce Places::FieldUse Places::RoutineRead Places::RoutineCall
    Places::UnreachedRead Places::OncePart Places::OncePartAsked Places::OwningRoot Places::OwnedIndex
    Places::HashFieldName Places::FieldHolding Places::Reached Places::Played UnmadeHandles::HeldPlace
    UnmadeHandles::Span UnmadeHandles::HandleTrial KeptItems::ItemName Places::FrozenWrite
  ].freeze

  # A new kind of fact gets words, or is added above.
  def test_every_kind_of_fact_a_reading_learns_has_words
    modules = [VBlank::RubyCompiler::Places, VBlank::RubyCompiler::UnmadeHandles, VBlank::RubyCompiler::KeptItems]
    records = modules.flat_map { |within| within.constants.map { |name| within.const_get(name) } }
    facts = records.grep(Class).select { |kind| kind < Data }
    facts.reject! { |kind| NOT_FACTS.include?(kind.name.delete_prefix("VBlank::RubyCompiler::")) }
    reason = VBlank::RubyCompiler::ReadingReason

    assert_empty(facts - reason::FACT_WORDS.keys - reason::BOOKKEEPING - [VBlank::RubyCompiler::Places::Key])
    reason::FACT_WORDS.each_value { |words| refute_match(/[a-z][A-Z]|Key\b|::/, words) }
  end

  def test_a_script_that_calls_the_library_writes_the_file_it_is_asked_for
    run_library_build({}) do |out, status, text|
      assert status.success?, out
      assert_includes text, "made by: VBlank.build\n"
      assert_match(/^end of build: \d+\.\d\d s, \d+\.\d\d s CPU$/, text)
    end
  end

  def test_a_build_stopped_half_way_leaves_a_file_that_reads
    skip_for_machine "this machine cannot end a process with a signal" if Gem.win_platform?

    run_library_build({ "STOP_THE_BUILD" => "1" }) do |out, status, text|
      assert status.signaled?, out
      assert_match(/^reading 1: /, text)
      assert_match(/^now: reading 2$/, text)
      refute_includes text, "end of build"
    end
  end

  # A game built twice with its last reading kept, as `vblank build` keeps it.
  KEPT_BUILD = <<~'RUBY'
    require "vblank"
    require "vblank/live"
    require "stringio"

    Ball = Struct.new(:x)
    GAME = VBlank.game("KEPT", consoles: %i[gba]) do
      screen :bitmap
      ball = Ball.new(0)
      func(:show) { fill_rect ball.x, 10, 8, 8, :white }
      game_loop do
        ball.x += 1
        call :show
      end
    end

    2.times do
      VBlank::Live::BuildInputs.recording(game_folder: __dir__) do
        VBlank::RubyCompiler::KnownSeed.with(folder: File.join(__dir__, "known"), forced: true) do
          VBlank::Messages::BuildStats.recording_in(__dir__, :gba, made_by: "a test") do
            GAME.build_rom(console: :gba, from_cache: false, out: StringIO.new, err: StringIO.new)
          end
        end
      end
    end
  RUBY

  # Writing the file is no input of the build, so a game that did not change is still built from
  # its kept reading, and the file of the build before is kept beside the new one.
  def test_a_game_that_did_not_change_is_still_built_from_its_kept_reading
    # Outside the folder for temporary files, whose reads a kept reading is not used after.
    base = VBlank.root.join(".cache", "vblank").tap(&:mkpath)
    Dir.mktmpdir("build-stats-", base.to_s) do |dir|
      File.write(File.join(dir, "game.rb"), KEPT_BUILD)
      out, status = Open3.capture2e({ "VBLANK_BUILD_STATS" => nil }, RUBY, "-I", LIB, "game.rb", chdir: dir)

      assert status.success?, out
      files = File.join(dir, "build")
      assert_equal %w[.build-stats-gba.previous.txt .build-stats-gba.txt .gitignore], Dir.children(files).sort
      first = File.read(File.join(files, ".build-stats-gba.previous.txt"))
      second = File.read(File.join(files, ".build-stats-gba.txt"))
      assert_includes first, "known seed: not used: no build of this game is kept\n"
      assert_match(/^reading 2: /, first)
      assert_includes second, "known seed: used: the game is unchanged, one reading\n"
      assert_match(/^reading 1: \d+\.\d s CPU; from the kept reading(, peak memory \d+ MB)?$/, second)
      refute_match(/^reading 2: /, second)
    end
  end

  # KEPT_BUILD's game with an Array of fractions that is given a whole number. An unchanged game is
  # read once, knowing both kinds from its start, so nothing is learnt at that line.
  KEPT_BOTH_KINDS = KEPT_BUILD.sub(/^GAME = .*?^end\n/m, <<~'RUBY')
    GAME = VBlank.game("KEPT", consoles: %i[gba]) do
      screen :bitmap
      trail = [0.0, 0.0]
      game_loop do
        trail[0] += 0.5
        trail[1] = 0 if held(:down) # gives
        fill_rect (trail[1] / 2).to_i, (trail[0] / 2).to_i, 8, 8, :white
      end
    end
  RUBY

  def test_a_game_built_from_its_kept_reading_still_names_the_line_of_an_array_that_keeps_both
    base = VBlank.root.join(".cache", "vblank").tap(&:mkpath)
    Dir.mktmpdir("build-stats-", base.to_s) do |dir|
      File.write(File.join(dir, "game.rb"), KEPT_BOTH_KINDS)
      out, status = Open3.capture2e({ "VBLANK_BUILD_STATS" => nil }, RUBY, "-I", LIB, "game.rb", chdir: dir)

      assert status.success?, out
      line = KEPT_BOTH_KINDS.lines.index { |each| each.end_with?("# gives\n") } + 1
      second = File.read(File.join(dir, "build", ".build-stats-gba.txt"))
      assert_includes second, "known seed: used: the game is unchanged, one reading\n"
      assert_includes second, "  game.rb:#{line}: #{BOTH_KINDS_SENTENCE}\n"
    end
  end

  SMALL_GAME = <<~RUBY
    require "vblank"

    VBlank.game("SMALL", consoles: %i[gba]) { game_loop { clear_screen :blue } }.write_if_main
  RUBY

  BIN = VBlank.root.join("bin/vblank").to_s.freeze

  # The two commands a person builds a game with, as this test's child processes, with
  # VBLANK_BUILD_STATS as +setting+ gives it: nil is unset, and {} is what the suite hands on.
  private def build_by_command(dir, setting)
    [[RUBY, BIN, "build", "game.rb"], [RUBY, "-I", LIB, "game.rb"]].each do |command|
      out, status = Open3.capture2e(setting, *command, chdir: dir)

      assert status.success?, out
    end
  end

  private def in_small_game_folder
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "game.rb"), SMALL_GAME)
      yield dir
    end
  end

  # Off writes no file and moves none: an old record stays where it is.
  def test_a_command_told_off_writes_no_record_and_moves_none
    in_small_game_folder do |dir|
      FileUtils.mkdir_p(File.join(dir, "build"))
      File.write(File.join(dir, "build", ".build-stats-gba.txt"), "old")

      %w[off OFF 0 false].each { |word| build_by_command(dir, { "VBLANK_BUILD_STATS" => word }) }

      assert_equal %w[build game.rb], Dir.children(dir).sort
      assert_equal %w[.build-stats-gba.txt], Dir.children(File.join(dir, "build")).grep(/build-stats/)
      assert_equal "old", File.read(File.join(dir, "build", ".build-stats-gba.txt"))
    end
  end

  # A suite builds thousands of small games, so what it runs records none of them. A person who
  # named a file by hand is not overruled, so the test is for a run nobody told one.
  def test_a_child_process_of_a_test_writes_no_record
    skip_for_machine "VBLANK_BUILD_STATS names a file for this run" unless ["off", nil].include?(ENV.fetch("VBLANK_BUILD_STATS", nil))

    in_small_game_folder do |dir|
      build_by_command(dir, {})

      assert_empty Dir.children(File.join(dir, "build")).grep(/build-stats/)
    end
  end

  def test_a_command_nobody_told_writes_its_record_and_so_does_one_told_on
    [nil, "on"].each do |setting|
      in_small_game_folder do |dir|
        build_by_command(dir, { "VBLANK_BUILD_STATS" => setting })

        assert_equal %w[build game.rb], Dir.children(dir).sort
        assert_match(/^made by: ruby game.rb$/, File.read(File.join(dir, "build", ".build-stats-gba.txt")))
        assert_match(/^made by: vblank build$/, File.read(File.join(dir, "build", ".build-stats-gba.previous.txt")))
      end
    end
  end

  def test_a_library_call_nobody_told_writes_nothing
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "build.rb"), STOPPED_BUILD)
      out, status = Open3.capture2e({ "VBLANK_BUILD_STATS" => nil }, RUBY, "-I", LIB, "build.rb", chdir: dir)

      assert status.success?, out
      assert_equal %w[build.rb readings], Dir.children(dir).sort
    end
  end
end
