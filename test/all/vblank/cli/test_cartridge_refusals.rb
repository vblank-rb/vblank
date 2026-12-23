# frozen_string_literal: true

require "test_helper"

require "open3"
require "rbconfig"
require "tmpdir"

# What a command says when it is given a cartridge it cannot work with. Run as a person runs it.
class TestCartridgeRefusals < Minitest::Test
  RUBY = RbConfig.ruby.freeze
  BIN = VBlank.root.join("bin/vblank").to_s

  private def cli(*args, dir:) = Open3.capture2e(RUBY, BIN, *args, chdir: dir)

  # memory reads a game file: a cartridge was loaded as Ruby, which ended in a backtrace.
  def test_a_cartridge_where_a_game_file_belongs_is_refused_in_words
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "bird.gba"), "\x00.\x00".b)
      out, status = cli("memory", "bird.gba", dir: dir)

      refute status.success?
      assert_match(/bird\.gba is a cartridge/, out)
      assert_match(/game file \(\.rb\)/, out)
      refute_match(/from .*:in /, out, "no backtrace")
    end
  end

  # A file's ending says it is a cartridge whatever its case, as a Mac reads it.
  def test_a_cartridge_named_in_capitals_is_refused_too
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "BIRD.GBA"), "\x00.\x00".b)
      { "memory" => /BIRD\.GBA is a cartridge/, "run" => /BIRD\.GBA is a cartridge/,
        "profile" => /built cartridge is profiled over a tape/ }.each do |command, words|
        out, status = cli(command, "BIRD.GBA", dir: dir)

        refute status.success?, out
        assert_match(words, out, command)
        refute_match(/from .*:in /, out, command)
      end
    end
  end

  # There is no `vblank play`, so the refusal names a command that is there.
  def test_cartridges_that_cannot_be_compared_name_a_command_there_is
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "dot.rb"), <<~RUBY)
        VBlank.game "DOT", consoles: %i[dos] do
          screen :bitmap
          game_loop { clear_screen :black }
        end
      RUBY
      File.write(File.join(dir, "look.rb"), "VBlank.playthrough(\"look\") { wait frames: 2 }\n")
      out, status = cli("compare", "dot.rb", "dot.rb", "--script", "look.rb", dir: dir)

      refute status.success?
      assert_match(/vblank film/, out)
      refute_match(/`play`/, out)
    end
  end
end
