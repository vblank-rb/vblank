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

  # Loaded into the child before VBlank: asking for the emulator fails as it does where it was
  # never built.
  REFUSE_EMULATOR = <<~'RUBY'
    module RefuseAdvanceEmulator
      def require(name)
        raise LoadError, "cannot load such file -- #{name}" if name.to_s.start_with?("ruby_gba_emulator")

        super
      end
    end
    Kernel.prepend(RefuseAdvanceEmulator)
  RUBY

  FILES = {
    "no_emulator.rb" => REFUSE_EMULATOR,
    "dot.rb" => "VBlank.game \"DOT\", consoles: %i[gba] do\n  screen :bitmap\n  game_loop { clear_screen :black }\nend\n",
    "look.rb" => "VBlank.playthrough(\"look\") { wait frames: 2 }\n"
  }.freeze

  private def without_emulator(*args)
    Dir.mktmpdir do |dir|
      FILES.each { |name, text| File.write(File.join(dir, name), text) }
      out, status = Open3.capture2e(RUBY, "-r", File.join(dir, "no_emulator.rb"), BIN, *args, chdir: dir)

      refute status.success?, out
      assert_match(/you must have an emulator/, out)
      refute_match BACKTRACE, out
      yield status if block_given?
    end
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
