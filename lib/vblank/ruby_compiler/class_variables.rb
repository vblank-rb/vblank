# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Refuses a class variable (`@@count`) in the code of a game.
    #
    # A class variable is shared by a class and all its subclasses, and it outlives the scene that
    # set it. Ruby gives a scene made again the value the last one left, and the built game makes
    # the scene once, so the two disagree in ways no rule about the way the variable is written can
    # tell in every case. A game has better places for the same data.
    #
    # ### Where it is met
    #
    # - In code that runs as the game plays, in any file: the walk of the code stops at it
    #   (Walk#refuse_class_variable!).
    # - In the file the game's block is written in: the block itself, and a class or module body
    #   that is not a test (its superclass is not a Minitest test), whether it runs as the game
    #   plays or not. A test file builds games inline, and its own helpers are not game code.
    # - In a scene's `initialize` where a scene can start over (SetupStateReads), and where a
    #   scene's making changes one, through whatever call (OutsideChanges).
    #
    # Elsewhere setup is Ruby, and a class variable there gives Ruby's answer: before a build runs
    # setup again, it puts back what setup changed (OutsideState).
    module ClassVariables
      TEST_CLASS = /Minitest|\bTest\b|Test\z/
      private_constant :TEST_CLASS

      module_function

      # Raises Refused for the first class variable the file of the game's block writes, given the
      # block, +setup+. A test of the library is not a game, so its file is not looked at.
      def refuse_in_block_file!(setup)
        block_file = File.expand_path(setup.source_location.first)
        return if GameFiles.library_test?(block_file) || !GameFiles.game_file?(block_file)

        hit = GameFiles.scan(block_file).class_variables.find { |each| game_code?(each, setup) }
        raise refusal(hit.name, "#{File.basename(block_file)}:#{hit.line}") if hit
      end

      def game_code?(hit, setup)
        in_block?(hit, setup) || (hit.in_class && !hit.superclass.to_s.match?(TEST_CLASS))
      end

      # Is the hit between the first and last line of the block of the game?
      def in_block?(hit, setup)
        location = Source.tree_of(setup).node.location
        hit.line.between?(location.start_line, location.end_line)
      end

      # The refusal of the class variable +name+, met at +place+ ("game.rb:12").
      def refusal(name, place)
        Refused.at(place, "A class variable (`#{name}`)",
                   why: "Ruby shares a class variable with the subclasses, and it keeps its value when a scene starts over. " \
                        "The built game does not do this.",
                   fix: "To fix this, use a constant for data that does not change. For data that does, use an `@` variable of the " \
                        "scene, or give the value to the scene. Use `keep part:` for what must stay when a scene starts over.")
      end
    end
  end
end
