# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "fileutils"
require "tmpdir"

# A game's constants set in files written while the test runs.
class TestGameConstantsInAFolder < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor! # a worker cannot set a constant of Object, which the main Ractor made

  # A game's constant is the game's in a file of a part in a folder of the game's too.
  def test_a_constant_of_the_game_s_file_in_a_file_of_its_folder
    Dir.mktmpdir do |folder|
      main = File.join(folder, "folder_game.rb")
      part = File.join(folder, "folder_game", "part.rb")
      FileUtils.mkdir_p(File.dirname(part))
      File.write(part, "class FolderPart; def step = FolderStep::BY; end")
      File.write(main, "module ::FolderStep; BY = 4; end; proc { part = FolderPart.new; m = 0; game_loop { m += part.step } }")
      load part
      game = load_game(main)

      assert_equal 8, played_game(2, :compiled, &game)[:m]
    end
  end

  # The game whose block is the file's last line.
  private def load_game(path) = eval(File.read(path), binding, path, 1) # rubocop:disable Security/Eval -- the game this test wrote
end
