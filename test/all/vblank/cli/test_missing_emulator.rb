# frozen_string_literal: true

require "test_helper"

require "open3"
require "rbconfig"
require "tmpdir"

# A command that plays a cartridge, on a machine whose emulator was never built: it says what to
# do, with no backtrace round the words. Run as a person runs it.
class TestMissingEmulator < Minitest::Test
  RUBY = RbConfig.ruby.freeze
  BIN = VBlank.root.join("bin/vblank").to_s

  # A line of a Ruby backtrace.
  BACKTRACE = /^\s+from |\.rb:\d+:in /

  # Loaded into the child before VBlank: asking for an emulator fails as it does where it was
  # never built. The Advance's gem does not load at all; each other one loads and then finds no
  # extension of its own.
  REFUSE_EMULATOR = <<~'RUBY'
    module RefuseEmulators
      def require(name)
        if name.to_s.start_with?("ruby_gba_emulator") || name.to_s.end_with?("_emulator_ext")
          raise LoadError, "cannot load such file -- #{name}"
        end

        super
      end
    end
    Kernel.prepend(RefuseEmulators)
  RUBY

  # Loaded into the child before VBlank: the Super Nintendo's gem is there, and has no core to
  # play a cartridge in.
  NO_SNES_CORE = <<~'RUBY'
    module RubySNESEmulator
      class Core
        def initialize(*, **) = raise(LoadError, "There is no bsnes core built.")
      end
    end
  RUBY

  # The consoles whose emulator is not the Advance's.
  OTHER_CONSOLES = %w[snes genesis ps1 dos].freeze

  FILES = {
    "no_emulator.rb" => REFUSE_EMULATOR,
    "dot.rb" => "VBlank.game \"DOT\", consoles: %i[gba] do\n  screen :bitmap\n  game_loop { clear_screen :black }\nend\n",
    "look.rb" => "VBlank.playthrough(\"look\") { wait frames: 2 }\n"
  }.freeze

  private def without_emulator(*args, files: {}, advice: /you must have an emulator/,
                               refusal: "no_emulator.rb")
    Dir.mktmpdir do |dir|
      FILES.merge(files).each { |name, text| File.write(File.join(dir, name), text) }
      out, status = Open3.capture2e(RUBY, "-r", File.join(dir, refusal), BIN, *args, chdir: dir)

      refute status.success?, out
      assert_match advice, out
      refute_match BACKTRACE, out
      yield status if block_given?
    end
  end

  def test_each_other_consoles_missing_emulator_is_said_without_a_backtrace
    OTHER_CONSOLES.each do |console|
      game = FILES.fetch("dot.rb").sub("%i[gba]", "%i[#{console}]")
      without_emulator("profile", "other.rb", files: { "other.rb" => game }, advice: /emulator.*rake compile/m)
    end
  end

  def test_a_missing_emulator_core_is_said_without_a_backtrace
    game = FILES.fetch("dot.rb").sub("%i[gba]", "%i[snes]")
    without_emulator("profile", "other.rb", refusal: "no_core.rb", advice: /no bsnes core built/,
                                            files: { "other.rb" => game, "no_core.rb" => NO_SNES_CORE })
  end

  def test_compare_says_what_to_do
    without_emulator("compare", "dot.rb", "dot.rb", "--script", "look.rb") { |status| assert_equal 2, status.exitstatus }
  end

  def test_profile_says_what_to_do
    without_emulator("profile", "dot.rb")
  end

  def test_film_says_what_to_do
    begin
      VBlank::Diagnostics::Film.find_commands!
    rescue VBlank::Diagnostics::Film::MissingTool => e
      skip_for_machine e.message
    end

    without_emulator("film", "dot.rb", "--frames", "10")
  end
end
