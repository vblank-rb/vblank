# frozen_string_literal: true

require "test_helper"

require "open3"
require "rbconfig"
require "tmpdir"

# A file of a person's own with a line that is not Ruby: each command that reads it says the file
# and the line, with no backtrace. Run as a person runs it.
class TestGameFileMistakes < Minitest::Test
  RUBY = RbConfig.ruby.freeze
  BIN = VBlank.root.join("bin/vblank").to_s

  # A line of a Ruby backtrace, which no refusal shows.
  BACKTRACE = /^\s+from |\.rb:\d+:in /

  # Line 3 is not Ruby.
  BROKEN_GAME = <<~RUBY
    VBlank.game "DOT", consoles: %i[gba] do
      screen :bitmap
      x = = 1
    end
  RUBY

  GOOD_GAME = <<~RUBY
    VBlank.game "DOT", consoles: %i[gba] do
      screen :bitmap
      game_loop { clear_screen :black }
    end
  RUBY

  # Line 2 is not Ruby.
  BROKEN_SCRIPT = <<~RUBY
    VBlank.playthrough "look" do
      wait frames: = 2
    end
  RUBY

  # Line 3 has a name that Ruby does not know.
  MISSPELLED_GAME = <<~RUBY
    VBlank.game "DOT", consoles: %i[gba] do
      screen :bitmap
      speedy = sped + 1
      game_loop { clear_screen :black }
    end
  RUBY

  FILES = {
    "name.rb" => MISSPELLED_GAME,
    "broken.rb" => BROKEN_GAME,
    "dot.rb" => GOOD_GAME,
    "look.rb" => "VBlank.playthrough(\"look\") { wait frames: 2 }\n",
    "typo.rb" => BROKEN_SCRIPT,
    "parts.rb" => "def paint\n  clear_screen(\nend\n",
    "split.rb" => "require_relative \"parts\"\n#{GOOD_GAME}",
    "chaser.rb" => "VBlank.bot(\"chaser\", plays: \"broken.rb\") { [] }\n"
  }.freeze

  private def in_folder
    Dir.mktmpdir do |dir|
      FILES.each { |name, text| File.write(File.join(dir, name), text) }
      yield dir
    end
  end

  private def assert_names_line(file, line, *args, dir:)
    out, status = Open3.capture2e(RUBY, BIN, *args, chdir: dir)

    refute status.success?, "#{args}\n#{out}"
    assert_includes out, "#{file} line #{line}: this line is not Ruby", args.to_s
    refute_match BACKTRACE, out, args.to_s
    status
  end

  def test_each_command_that_reads_a_game_file_names_the_line
    in_folder do |dir|
      [%w[build broken.rb], %w[build broken.rb --format=web], %w[memory broken.rb], %w[profile broken.rb],
       %w[slices broken.rb], %w[run broken.rb], %w[run broken.rb --script look.rb --no-window],
       %w[bot chaser.rb --host]].each do |args|
        assert_names_line "broken.rb", 3, *args, dir: dir
      end
    end
  end

  def test_a_misspelled_name_in_a_game_file_names_the_line
    in_folder do |dir|
      # `vblank run` with a window builds in a helper process, which TestBuildHelper asks.
      [%w[build name.rb], %w[memory name.rb], %w[profile name.rb],
       %w[run name.rb --script look.rb --no-window]].each do |args|
        out, status = Open3.capture2e(RUBY, BIN, *args, chdir: dir)

        refute status.success?, "#{args}\n#{out}"
        assert_includes out, "name.rb line 3: undefined local variable or method 'sped'.", args.to_s
        refute_match BACKTRACE, out, args.to_s
      end
    end
  end

  # A NameError that the library itself raises is its own mistake, and keeps its backtrace.
  def test_a_name_error_from_inside_the_library_is_not_a_mistake_of_the_files
    error = assert_raises(NoMethodError) { VBlank::Messages::SourceError.from_syntax_error(nil) }

    assert_nil VBlank::Messages::SourceError.of_name_error(error)
  end

  def test_a_tape_named_in_capitals_is_read_as_a_tape
    in_folder do |dir|
      File.write(File.join(dir, "BOT.TAPE"), "hello\n")
      out, status = Open3.capture2e(RUBY, BIN, "bot", "BOT.TAPE", "--game", "dot.rb", "--host", chdir: dir)

      refute status.success?, out
      assert_match(/is not a tape\. A tape starts with/, out)
      refute_match BACKTRACE, out
    end
  end

  def test_compare_names_the_line_and_says_it_compared_nothing
    in_folder do |dir|
      status = assert_names_line "broken.rb", 3, "compare", "broken.rb", "dot.rb", "--script", "look.rb", dir: dir

      assert_equal 2, status.exitstatus
    end
  end

  def test_film_names_the_line
    begin
      VBlank::Diagnostics::Film.find_commands!
    rescue VBlank::Diagnostics::Film::MissingTool => e
      skip_for_machine e.message
    end

    in_folder do |dir|
      assert_names_line "broken.rb", 3, "film", "broken.rb", dir: dir
    end
  end

  def test_a_file_the_game_file_requires_is_named_itself
    in_folder do |dir|
      assert_names_line "parts.rb", 3, "build", "split.rb", dir: dir
    end
  end

  def test_a_script_of_button_presses_names_the_line
    in_folder do |dir|
      assert_names_line "typo.rb", 2, "run", "dot.rb", "--script", "typo.rb", "--no-window", dir: dir
    end
  end
end
