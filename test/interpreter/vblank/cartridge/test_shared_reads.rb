# frozen_string_literal: true

require "test_helper"
require "shared_read_games"
require "fileutils"
require "rbconfig"
require "stringio"

# The Ractors of a test run share one read of a game (VBlank::Cartridge::SharedReads). The counting
# tests start Ractors of their own, so they count the same however the run plays its tests.
class TestSharedReads < Minitest::Test
  RUBY_PROGRAM = RbConfig.ruby.dup.freeze # read here: a test in a Ractor cannot ask

  RACTORS = 8

  # A number no process has: above what Linux and macOS give, and not a multiple of four, which
  # every number Windows gives is. A process that just ended will not do, since Windows gives its
  # number to the next one.
  NO_PROCESS = 999_999_999

  def setup
    @run = name
    SharedReadGames.forget(@run)
    @folders = []
    @reads = []
  end

  def teardown
    SharedReadGames.forget(@run)
    @folders.each { |folder| FileUtils.rm_rf(folder) }
    @reads.each(&:remove)
  end

  # The pixels and the numbers of +program+ after +frames+ frames on the interpreter.
  def self.played(program, frames: 20)
    run = VBlank::IR::Backends::Reference.new.run(program, frames: frames)
    screen = run.screen
    pixels = Array.new(screen.height) { |y| Array.new(screen.width) { |x| screen.pixel(x, y) } }
    [pixels, run.vars.to_h { |name, value| [name.to_s, value] }]
  end

  def test_eight_ractors_that_play_a_game_read_it_once
    game = SharedReadGames::GAME.with_settings(run: @run)

    plays = in_ractors(game) { |each| TestSharedReads.played(each.program) }

    assert_equal runs_of_one_read(game), SharedReadGames.runs(@run)
    assert_equal 1, plays.uniq.size
    assert_equal TestSharedReads.played(own_read(game)), plays.first
  end

  def test_eight_ractors_that_check_a_game_read_it_once
    game = SharedReadGames::GAME.with_settings(run: @run)

    plays = in_ractors(game) { |each| TestSharedReads.played(each.checked_program(err: nil)) }

    assert_equal runs_of_one_read(game, :checked), SharedReadGames.runs(@run)
    assert_equal 1, plays.uniq.size
  end

  def test_each_ractor_plays_a_copy_no_other_has_played
    game = SharedReadGames::GAME.with_settings(run: @run)
    first = in_ractor(game) { |each| [each.program.equal?(each.program), TestSharedReads.played(each.program, frames: 40)] }

    second = in_ractor(game) { |each| TestSharedReads.played(each.program, frames: 40) }

    assert first[0], "a Ractor that asks twice gets the one tree"
    assert_equal first[1], second
    assert_equal runs_of_one_read(game), SharedReadGames.runs(@run)
  end

  # A Ractor cannot load a console's build, and a run with no Ractors of its own loads none until
  # it is asked for, so a test that reads the Color in a Ractor loads that build first.
  private def load_color_build = VBlank::IR::Backends.console_build(:GBC, title: "Game Boy Color")

  def test_builds_that_differ_are_each_read
    load_color_build
    game = SharedReadGames::GAME.with_settings(run: @run)
    builds = [
      [game, {}], [game.with_settings(speed: 2), {}], [game.starting_with(x: 9), {}], [game, { console: :gbc }],
      [game, { for_computer: true }], [game.slice(:silent), {}]
    ]

    builds.each.with_index do |(handle, how), at|
      before = SharedReadGames.runs(@run)
      in_ractor([handle, how]) { |(each, asked)| TestSharedReads.played(each.program(**asked)) }
      assert_operator SharedReadGames.runs(@run), :>, before, "build #{at}, asked #{how}, was not read"
    end
  end

  def test_two_games_of_one_title_are_each_read
    plays = [SharedReadGames::OneTwin::GAME, SharedReadGames::OtherTwin::GAME].map do |game|
      in_ractor(game) { |each| TestSharedReads.played(each.program)[1] }
    end

    refute_equal plays[0], plays[1]
  end

  def test_a_warning_is_printed_by_every_ractor_that_reads_or_loads
    game = SharedReadGames::WARNED.with_settings(run: @run)

    warnings = Array.new(2) do
      in_ractor(game) do |each|
        said = StringIO.new
        each.checked_program(err: said)
        said.string
      end
    end

    assert_match(/wait_vblank/, warnings[0])
    assert_equal warnings[0], warnings[1]
    assert_equal runs_of_one_read(game, :checked), SharedReadGames.runs(@run)
  end

  def test_a_game_that_cannot_be_read_stops_every_ractor_with_its_own_error
    game = SharedReadGames::BROKEN.with_settings(run: @run)

    errors = in_ractors(game) do |each|
      each.program
    rescue ArgumentError => e
      e.message
    end

    assert_equal ["this game cannot be read"], errors.uniq
    assert_equal RACTORS * runs_of_one_read(game), SharedReadGames.runs(@run)
  end

  def test_a_game_that_stops_in_a_copy_stops_as_the_read_one_does
    stopped = Array.new(2) do
      in_ractor(SharedReadGames::STOPS) do |game|
        TestSharedReads.played(game.program)
      rescue VBlank::IR::ProgramError => e
        e.message
      end
    end

    assert_match(/shared_read_games\.rb:\d+: `marks` has no such item/, stopped[0])
    assert_equal stopped[0], stopped[1]
  end

  # --- A read that could answer differently is not shared ---

  # The settings of the library's own that change what a read gives or says
  # (VBlank::Cartridge::ReadOverrides).
  OVERRIDES = %i[refusals_lifted image_adapter keeping_calls pack_folder known_seed copies_hidden files_recording
                 logger notice_interval build_record effect_bound].freeze

  # Runs the block with the override named +override+ in force in this Ractor.
  def self.under(override)
    case override
    when :refusals_lifted then VBlank::Console::Answers.lifting_refusals([[:pulse, nil]]) { yield }
    when :image_adapter then VBlank::Graphics::Image.with_adapter(Object.new) { yield }
    when :pack_folder then VBlank::Original::PackCache.with_default_folder("0") { yield }
    when :known_seed then VBlank::RubyCompiler::KnownSeed.with(folder: VBlank.root.join("build", "test", "seed").to_s) { yield }
    when :copies_hidden then VBlank::Original.without_copies { yield }
    when :files_recording then VBlank::Original::FilesRead.recording { yield }.last
    when :notice_interval then VBlank::RubyCompiler::SetupNotice.every(90) { yield }
    when :build_record then VBlank::Messages::BuildStats.recording(record_path, console: :gba, made_by: "test", setting: "on") { yield }
    when :effect_bound then VBlank::IR::Backends::SNES::EffectWakeCost.passing_over { yield }
    when :keeping_calls, :logger then under_setting(override) { yield }
    end
  end

  def self.record_path = VBlank.root.join("build", "test", "shared-reads-stats-#{Process.pid}.txt").to_s

  # The two that are set and put back, with no block of their own.
  def self.under_setting(override)
    was = VBlank.logger
    if override == :logger
      VBlank.logger = VBlank::Logger.new(StringIO.new)
    else
      Ractor.current[:ruby_compiler_keeping_calls] = false
    end
    yield
  ensure
    VBlank.logger = was
    Ractor.current[:ruby_compiler_keeping_calls] = nil
  end

  # What is only heard of a build stops the sharing, and leaves a Ractor's own earlier read good.
  ONLY_HEARD = %i[logger notice_interval build_record].freeze

  def test_each_override_is_in_force_while_it_is_set_and_no_longer
    said = in_ractor(OVERRIDES) do |overrides|
      overrides.to_h do |override|
        during = nil
        TestSharedReads.under(override) { during = TestSharedReads.overrides_now }
        [override, [during, TestSharedReads.overrides_now]]
      end
    end

    expected = OVERRIDES.to_h { [_1, [[true, !ONLY_HEARD.include?(_1)], [false, false]]] }
    assert_equal expected, said
  end

  # Whether sharing is stopped here, and whether a read can differ from an earlier one.
  def self.overrides_now
    [VBlank::Cartridge::ReadOverrides.in_force?, VBlank::Cartridge::ReadOverrides.result_changed?]
  end

  def test_a_read_made_under_an_override_is_kept_for_nobody
    game = SharedReadGames::GAME.with_settings(run: @run)
    in_ractor(game) { |each| TestSharedReads.under(:refusals_lifted) { each.program } && nil }
    before = SharedReadGames.runs(@run)

    in_ractor(game) { |each| each.program && nil }

    assert_operator SharedReadGames.runs(@run), :>, before, "a plain read took its copy"
  end

  def test_a_read_under_an_override_takes_no_copy_and_none_its_own_ractor_kept
    game = SharedReadGames::GAME.with_settings(run: @run)
    in_ractor(game) { |each| each.program && nil }
    stored = SharedReadGames.runs(@run)

    in_ractor(game) { |each| TestSharedReads.under(:refusals_lifted) { each.program } && nil }

    of_another = SharedReadGames.runs(@run)
    assert_operator of_another, :>, stored, "it took another Ractor's read"

    before = in_ractor([game, @run]) do |(each, run)|
      each.program
      SharedReadGames.runs(run).tap { TestSharedReads.under(:refusals_lifted) { each.program } }
    end

    assert_operator SharedReadGames.runs(@run), :>, before, "it took the one it had kept"
  end

  # A logger changes only what is heard of a build, so the Ractor's own earlier read still answers.
  def test_a_logger_that_was_set_does_not_make_a_ractor_read_again
    game = SharedReadGames::GAME.with_settings(run: @run)

    in_ractor(game) do |each|
      TestSharedReads.under(:logger) { each.program && each.program && nil }
    end

    assert_equal runs_of_one_read(game), SharedReadGames.runs(@run)
  end

  def test_a_setting_put_back_leaves_the_reads_shared
    game = SharedReadGames::GAME.with_settings(run: @run)
    in_ractor(game) { |each| each.program && nil }

    in_ractor(game) do |each|
      TestSharedReads.under(:logger) { nil }
      TestSharedReads.under(:keeping_calls) { nil }
      each.program && nil
    end

    assert_equal runs_of_one_read(game), SharedReadGames.runs(@run)
  end

  def test_a_refusal_lifted_for_one_check_still_stops_the_next
    load_color_build
    game = SharedReadGames::PULSING.with_settings(run: @run)

    said = in_ractor(game) do |each|
      TestSharedReads.under(:refusals_lifted) { each.checked_program(err: nil, console: :gbc) }
      TestSharedReads.stopped(each)
    end
    assert_match(/pulse/, said, "in the Ractor that lifted it")

    assert_match(/pulse/, in_ractor(game) { |each| TestSharedReads.stopped(each) }, "in another Ractor")
  end

  # What the Color's checks say as they stop +game+, or nil where they let it pass.
  def self.stopped(game)
    said = StringIO.new
    game.checked_program(err: said, console: :gbc)
    nil
  rescue VBlank::StoppedByChecks
    said.string
  end

  def test_a_game_checked_again_is_read_again
    number = VBlank.root.join("build", "test", "shared-number-#{Process.pid}-#{@run}").to_s
    FileUtils.mkdir_p(File.dirname(number))
    game = SharedReadGames::FROM_FILE.with_settings(run: @run, from: number)

    read = in_ractor([game, number]) do |(each, file)|
      [1, 5].map do |written|
        File.write(file, written.to_s)
        TestSharedReads.played(each.checked_program(err: nil), frames: 2)[1]["x"]
      end
    end

    assert_equal [1, 5], read
  ensure
    FileUtils.rm_f(number)
  end

  # --- Folders that runs left behind ---

  def test_a_folder_of_a_run_that_is_gone_is_removed_and_no_other
    parent = VBlank.root.join("build", "test", "shared-stale-#{Process.pid}-#{@run}").to_s
    @folders << parent
    dead = run_folder(parent, "vblank-reads-#{NO_PROCESS}-00000000000000aa")
    mine = run_folder(parent, "vblank-reads-#{Process.pid}-00000000000000bb")
    running = run_folder(parent, "vblank-reads-#{Process.ppid}-00000000000000cc")
    other = run_folder(parent, "vblank-readings-#{NO_PROCESS}-00000000000000dd")
    near = %w[vblank-reads-31999-bad vblank-reads-2025-12].map { run_folder(parent, _1) }

    VBlank::Cartridge::SharedReads.remove_stale_folders(parent)

    refute File.exist?(dead)
    assert_equal [true, true, true], [mine, running, other].map { File.exist?(_1) }

    VBlank::Cartridge::SharedReads.remove_stale_folders(parent, now: Time.now + (25 * 60 * 60))

    refute File.exist?(running), "a day old: no run lasts a day, so another process has that number now"
    assert File.exist?(mine), "never this run's own"
    assert_equal [true, true], near.map { File.exist?(_1) }, "a run's folder ends in sixteen hex digits"
  end

  # A name in the temporary folder can be bytes that are no text in its encoding.
  def test_a_name_that_is_no_text_is_passed_over
    parent = VBlank.root.join("build", "test", "shared-bytes-#{Process.pid}-#{@run}").to_s
    @folders << parent
    dead = "vblank-reads-#{NO_PROCESS}-00000000000000aa"
    run_folder(parent, dead)
    bytes = "vblank-reads-\xFF".dup.force_encoding(Encoding::UTF_8)

    VBlank::Cartridge::SharedReads.remove_stale_folders(parent, names: [bytes, dead])

    refute File.exist?("#{parent}/#{dead}"), "the names after it are still looked at"
  end

  def test_a_link_among_the_folders_is_not_followed
    parent = VBlank.root.join("build", "test", "shared-linked-#{Process.pid}-#{@run}").to_s
    @folders << parent
    target = run_folder(parent, "someone-elses")
    link = "#{parent}/vblank-reads-#{NO_PROCESS}-00000000000000ee"
    link_folder(target, link)

    VBlank::Cartridge::SharedReads.remove_stale_folders(parent)

    assert File.exist?("#{target}/kept")
  end

  private def run_folder(parent, name)
    "#{parent}/#{name}".tap do |folder|
      FileUtils.mkdir_p(folder)
      File.write("#{folder}/kept", "a read")
    end
  end

  # A symbolic link, or where Windows lets this person make none, a junction, which anyone can make.
  private def link_folder(target, link)
    File.symlink(target, link)
  rescue NotImplementedError, SystemCallError
    assert system("cmd", "/c", "mklink", "/J", link.tr("/", "\\"), target.tr("/", "\\"), out: File::NULL)
  end

  # --- No Ractor waits for another's read for ever ---

  def test_a_read_that_raised_leaves_the_next_to_read_for_itself
    reads = reads_of_its_own
    assert_raises(RuntimeError) { reads.fetch("key") { raise "no read" } }

    assert_equal "mine", reads.fetch("key") { "mine" }
    assert_equal "another", reads.fetch("key") { "another" }, "nothing was stored, so each reads for itself"
  end

  def test_a_read_held_past_the_longest_wait_is_read_for_itself
    reads = reads_of_its_own(longest_wait: 0.2)
    holding = Thread::Queue.new
    release = Thread::Queue.new
    reader = Thread.new do
      reads.fetch("key") do
        holding << true
        release.pop
        "the reader's"
      end
    end
    holding.pop

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    mine = reads.fetch("key") { "mine" }
    waited = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    release << true
    reader.join

    assert_equal "mine", mine
    assert_operator waited, :>=, 0.2
    assert_operator waited, :<, 5
  end

  def test_a_value_that_cannot_be_written_as_bytes_is_read_by_each
    reads = reads_of_its_own
    first = reads.fetch("key") { [proc {}] }

    second = reads.fetch("key") { "mine" }

    assert_kind_of Proc, first.first
    assert_equal "mine", second
  end

  def test_what_was_frozen_in_the_read_is_frozen_in_a_copy
    reads = reads_of_its_own
    shared = "held twice".dup
    reads.fetch("key") { { list: [1, 2].freeze, open: [3], words: shared, again: shared } }

    copy = reads.fetch("key") { flunk "a copy was to be loaded" }

    assert_predicate copy[:list], :frozen?
    refute_predicate copy[:open], :frozen?
    refute_predicate copy[:words], :frozen?
    assert_same copy[:words], copy[:again]
  end

  # --- The folder is the run's own ---

  def test_each_run_has_a_folder_of_its_own
    refute_equal VBlank::Cartridge::SharedReads.new.folder, VBlank::Cartridge::SharedReads.new.folder
  end

  def test_the_folder_is_removed_even_while_a_file_in_it_is_open
    reads = reads_of_its_own
    reads.fetch("key") { 1 }
    held = Thread::Queue.new
    holder = Thread.new do
      File.open(Dir.glob("#{reads.folder}/*").first) do
        held << true
        sleep 0.2
      end
    end
    held.pop

    reads.remove
    holder.join

    refute File.exist?(reads.folder)
  end

  def test_a_test_run_removes_its_folder_as_it_ends
    project = VBlank.root.join("build", "test", "shared-run-#{@run}").to_s
    @folders << project
    FileUtils.mkdir_p(project)
    File.write("#{project}/reads.rb", <<~RUBY)
      $stdout.reopen(File.join(__dir__, "reads.log"), "w")
      $stderr.reopen($stdout)
      ENV["TMPDIR"] = __dir__
      require "minitest/autorun"
      require "vblank/testing"
      require "shared_read_games"

      class Reads < Minitest::Test
        def test_reads_in_a_ractor
          Ractor.new { SharedReadGames::GAME.with_settings(run: "child").program && nil }.value
          folder = VBlank::Cartridge::Game.shared_reads.folder
          puts "folder \#{folder} \#{Dir.exist?(folder)}"
          SharedReadGames.forget("child")
        end
      end
    RUBY
    command = [RUBY_PROGRAM, "-I", VBlank.root.join("lib").to_s, "-I", VBlank.root.join("test").to_s, "#{project}/reads.rb"]

    left = run_folder(project, "vblank-reads-#{NO_PROCESS}-00000000000000ff")

    # The child writes its own log, and no `chdir:`, environment or redirection starts it: Windows
    # changes this process's own while it starts a child with one, and each Ractor's read has the
    # folder and ENV in its key. No pipe either: Open3 in a Ractor has waited for ever here on
    # Windows, after the child had ended.
    ran = system(*command)
    out = File.read("#{project}/reads.log")

    assert ran, out
    folder = out[/^folder (.+) true$/, 1]
    assert folder, out
    refute File.exist?(folder), out
    refute File.exist?(left), "a folder a run that is gone left is removed as the next starts: #{out}"
  end

  # How often the block of +game+ runs where one Ractor reads it by itself, asked for as +how+
  # says: :program or :checked.
  private def runs_of_one_read(game, how = :program)
    alone = "#{@run}-alone"
    SharedReadGames.forget(alone)
    in_ractor([game.with_settings(run: alone), how]) do |(each, asked)|
      asked == :checked ? each.checked_program(err: nil) && nil : each.program && nil
    rescue ArgumentError
      nil
    end
    SharedReadGames.runs(alone).tap { SharedReadGames.forget(alone) }
  end

  private def reads_of_its_own(**how) = VBlank::Cartridge::SharedReads.new(**how).tap { @reads << _1 }

  # What +block+ gives of +given+ in a Ractor of its own.
  private def in_ractor(given, &block) = Ractor.new(given, &Ractor.shareable_proc(&block)).value

  private def in_ractors(given, &block)
    shared = Ractor.shareable_proc(&block)
    Array.new(RACTORS) { Ractor.new(given, &shared) }.map(&:value)
  end

  # A read of +game+ that nothing shares: one that is handed what it read is never shared.
  private def own_read(game) = game.checked_program(err: nil, for_computer: false, on_read: ->(_read) {})
end
