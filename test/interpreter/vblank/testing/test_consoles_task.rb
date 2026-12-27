# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"
require "tmpdir"

# `rake test:consoles` in a game's own folder: its tests' plays checked on each console's build,
# and the counts the run ends with.
class TestConsolesTask < Minitest::Test
  # Starts child processes, which Ruby cannot do from inside a Ractor. See test_helper.
  runs_on_the_main_ractor!

  LIB = [VBlank.root.join("lib"), VBlank.root.join("ruby-gba-emulator/lib"),
         VBlank.root.join("ruby-snes-emulator/lib")].join(File::PATH_SEPARATOR)
  RAKE = Gem.bin_path("rake", "rake")

  RAKEFILE = <<~RUBY
    require "vblank/testing/consoles_task"

    VBlank::Testing::ConsolesTask.new do |t|
      t.consoles = ENV.fetch("GAME_CONSOLES", "gba gbc").split.map(&:to_sym)
    end
  RUBY

  GAME = <<~RUBY
    require "vblank/testing"

    WALKER = VBlank.game("WALKER", consoles: ENV.fetch("GAME_OWN", "gba gbc").split.map(&:to_sym)) do
      x = 20
      game_loop do
        x += 2 if held(:right)
        clear_screen :black
        fill_rect x, 40, 8, 8, :green
      end
    end

    class WalkerTest < Minitest::Test
      include VBlank::Testing::Play
  RUBY

  WALKS = <<~RUBY
    def test_walks
      play WALKER do
        hold :right, frames: 3
        assert_equal 26, game[:x]
        assert_looks_like :walked
      end
    end
  RUBY

  NO_PLAY = <<~RUBY
    def test_reads_only
      assert_equal 1, 1
    end
  RUBY

  # A play with no steps of a game that stops in the pass that would show its picture.
  NEVER_SHOWN = <<~RUBY
    STOPS_AT_ONCE = VBlank.game("ATONCE", consoles: %i[gba gbc]) do
      trail = Array.new(capacity: 2)
      game_loop do
        3.times { trail << 7 }
      end
    end

    def test_sets_up
      play(STOPS_AT_ONCE) {}
    end
  RUBY

  # True of the Advance's screen and not of the Color's.
  ADVANCE_SIZE = <<~RUBY
    def test_the_screen_is_240_wide
      play WALKER do
        wait frames: 1
        assert_equal 240, game.screen_width
      end
    end
  RUBY

  # `rake test:consoles` in a game of +tests+: what it printed, and whether it passed.
  private def check(*tests, env: {}, whole: nil)
    Dir.mktmpdir do |game|
      File.write(File.join(game, "Rakefile"), RAKEFILE)
      Dir.mkdir(File.join(game, "test"))
      File.write(File.join(game, "test/test_walker.rb"), "#{GAME}#{tests.join}end\n")
      if whole
        Dir.mkdir(File.join(game, "test/whole"))
        File.write(File.join(game, "test/whole/test_whole.rb"),
                   "#{GAME.sub('class WalkerTest', 'class WholeTest').gsub('WALKER', 'WHOLE_WALKER')}" \
                   "#{whole.gsub('WALKER', 'WHOLE_WALKER')}end\n")
      end
      plain = { "RUBYLIB" => LIB, "VBLANK_LOWERING" => nil, "VBLANK_CONSOLE" => nil, "CONSOLE" => nil,
                "TESTOPTS" => nil, "TEST" => nil, "MT_CPU" => nil, "MT_RACTOR" => nil, "TEST_PROCESSES" => nil,
                "MT_RACTOR_WORKERS" => nil, "TEST_PROCESS_CHILD" => nil, "CI" => nil,
                VBlank::Testing::Lowering::RECORD_SETTING => nil,
                VBlank::Testing::Lowering::STOPS_AT_FAILURE_SETTING => nil }
      out, status = Bundler.with_unbundled_env do
        Open3.capture2e(plain.merge(env), RbConfig.ruby, RAKE, "test:consoles", chdir: game)
      end
      [out, status.success?]
    end
  end

  def test_the_run_says_for_each_console_what_was_checked_and_what_was_not
    out, passed = check(WALKS, NO_PLAY)

    assert passed, out
    assert_match(/^  Game Boy Advance: 1 test checked on its numbers and saves, 1 not checked, 0 failed\./, out)
    assert_match(/^    Not compared yet on the Game Boy Advance: the picture, the sprites and the sound\./, out)
    assert_match(/^  Game Boy Color: 1 test checked, 1 not checked, 0 failed\./, out)
    assert_match(/^ +1  this test has no `play`\./, out)
    assert_match(/^ +1  picture :walked not compared with an approved picture/, out)
  end

  def test_the_run_counts_each_play_whose_picture_it_could_not_compare
    out, passed = check(NEVER_SHOWN)

    assert passed, out
    assert_match(/^  Game Boy Color: 1 test checked/, out)
    assert_match(/^ +1  picture not compared: add `wait frames: 1` to the play/, out)
  end

  def test_a_test_that_is_wrong_on_one_console_fails_the_run_and_names_it
    out, passed = check(ADVANCE_SIZE)

    refute passed, out
    assert_match(/Game Boy Color: 0 tests checked, 0 not checked, 1 failed\./, out)
    assert_match(/test_the_screen_is_240_wide/, out)
    assert_match(/Failed on: Game Boy Color\./, out)
  end

  def test_a_run_that_checked_nothing_fails
    out, passed = check(NO_PLAY)

    refute passed, out
    assert_match(/Nothing was checked on the Game Boy Advance and the Game Boy Color, so this run proves nothing there\./, out)
  end

  def test_a_named_console_where_nothing_was_checked_fails_though_another_was_checked
    out, passed = check(WALKS, env: { "GAME_CONSOLES" => "gba gbc snes" })

    refute passed, out
    assert_match(/Game Boy Color: 1 test checked/, out)
    assert_match(/Nothing was checked on the Super Nintendo, so this run proves nothing there\./, out)
  end

  def test_a_console_the_game_names_and_the_rakefile_does_not_is_checked_too
    out, passed = check(WALKS, env: { "GAME_OWN" => "gba gbc snes" })

    assert passed, out
    assert_match(/^  Super Nintendo: 1 test checked/, out)
    assert_match(/The game names the Super Nintendo, and t\.consoles does not\./, out)
  end

  def test_a_play_in_test_whole_is_checked_too
    out, passed = check(NO_PLAY, whole: WALKS)

    assert passed, out
    assert_match(/^  Game Boy Color: 1 test checked/, out)
  end

  def test_a_game_for_the_advance_alone_is_checked_there
    out, passed = check(WALKS, env: { "GAME_CONSOLES" => "gba" })

    assert passed, out
    assert_match(/^  Game Boy Advance: 1 test checked on its numbers and saves, 0 not checked, 0 failed\./, out)
  end

  # A file every Ruby of the run loads first, whose emulator of the Color will not load.
  NO_EMULATOR = <<~RUBY
    require "vblank"

    VBlank::Diagnostics::Emulator.singleton_class.prepend(Module.new do
      def load!(*) = raise(VBlank::Diagnostics::Emulator::Missing, "To fix this, add the emulator.")
    end)
  RUBY

  def test_a_console_whose_emulator_is_missing_fails_and_says_how_to_get_it
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "no_emulator.rb"), NO_EMULATOR)
      out, passed = check(WALKS, env: { "RUBYOPT" => "-r#{File.join(folder, 'no_emulator.rb')}" })

      refute passed, out
      assert_match(/To fix this, add the emulator\./, out)
      assert_match(/Game Boy Color: the run did not finish\.|Failed on: Game Boy Color/, out)
    end
  end

  # A file every Ruby of the run loads first, whose emulator of the Color was built from other
  # source than the checkout has, as a pull leaves it.
  OUT_OF_DATE = <<~RUBY
    require "vblank"

    module RubyGBAEmulator
      class OutOfDate < StandardError; end
    end

    VBlank::Diagnostics::Emulator.singleton_class.prepend(Module.new do
      def load!(*) = raise(RubyGBAEmulator::OutOfDate, "To fix this, run rake clean.")
    end)
  RUBY

  def test_an_emulator_out_of_date_ends_in_words
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "out_of_date.rb"), OUT_OF_DATE)
      out, passed = check(WALKS, env: { "RUBYOPT" => "-r#{File.join(folder, 'out_of_date.rb')}" })

      refute passed, out
      assert_match(/The tests cannot be checked on the Game Boy Color\. To fix this, run rake clean\./, out)
      refute_match(/OutOfDate/, out)
    end
  end

  def test_one_console_can_be_asked_alone
    out, passed = check(WALKS, env: { "CONSOLE" => "gbc" })

    assert passed, out
    assert_match(/^  Game Boy Color: 1 test checked/, out)
    refute_match(/Game Boy Advance:/, out)
  end
end
