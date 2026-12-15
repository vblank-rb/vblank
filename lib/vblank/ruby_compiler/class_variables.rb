# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Refuses a class variable (`@@count`) in the code of a game.
    #
    # A class variable is shared by a class and all its subclasses, and it outlives the scene that
    # set it. Ruby gives a scene made again the value the last one left, and the built game makes
    # the scene once, so the two disagree in ways no rule about the way the variable is written can
    # tell in every case. A game has better places for the same data. So the build stops at the
    # first read or write of one, whether the game uses `start_over` or not.
    #
    # ### Which code is the game's
    #
    # - In the file the game's block is written in: the block itself, and a class or module body
    #   that is not a test (its superclass is not a Minitest test). A test file builds games inline,
    #   and its own helpers are not game code.
    # - In every other file the game loaded as game code (`VBlank.require_game_file`) in the folder
    #   of that file or below (GameFiles.of): the whole file.
    #
    # The files of another game built in the same process are not read.
    module ClassVariables
      TEST_CLASS = /Minitest|\bTest\b|Test\z/

      # A test of the library is not a game, so a file under the library's own `test/` folder
      # is not looked at.
      TESTS_FOLDER = GameFiles::TESTS_FOLDER
      private_constant :TEST_CLASS, :TESTS_FOLDER

      module_function

      # Raises Refused for the first class variable in the code of the game whose block is +setup+.
      def refuse_in_game_files!(setup)
        block_file = File.expand_path(setup.source_location.first)
        GameFiles.of(block_file).each do |file|
          next if file.start_with?(TESTS_FOLDER) || !RubyCompiler.game_code_path?(file) || !File.file?(file)

          hit = GameFiles.scan(file).class_variables.find { |each| game_code?(each, file, block_file, setup) }
          raise refusal(hit, file) if hit
        end
      end

      def game_code?(hit, file, block_file, setup)
        return true unless file == block_file

        in_block?(hit, setup) || (hit.in_class && !hit.superclass.to_s.match?(TEST_CLASS))
      end

      # Is the hit between the first and last line of the block of the game?
      def in_block?(hit, setup)
        location = Source.tree_of(setup).node.location
        hit.line.between?(location.start_line, location.end_line)
      end

      def refusal(hit, file)
        Refused.at("#{File.basename(file)}:#{hit.line}", "A class variable (`#{hit.name}`)",
                   why: "Ruby shares a class variable with the subclasses, and it keeps its value when a scene starts over. " \
                        "The built game does not do this.",
                   fix: "To fix this, use a constant for data that does not change. For data that does, use an `@` variable of the " \
                        "scene, or give the value to the scene. Use `keep part:` for what must stay when a scene starts over.")
      end
    end
  end
end
