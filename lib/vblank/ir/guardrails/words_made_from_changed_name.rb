# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about words that setup made from a name the game changes, which `draw_text`
        # shows as they were made, on a game built on the plain Ruby compiler. It names the line
        # that made the words, the method that reads the name, or the line that hands the name to a
        # method or a block:
        #
        # > game.rb:12: line 10 can make these words from `score`, which the game changes.
        # > `draw_text` shows the words that setup made. The words do not change. To show the number
        # > as it changes, write it in the `draw_text` call, as in `"HP #{hp}"`.
        #
        # > game.rb:12: the method `label` reads `@score`, which the game changes. ...
        # > game.rb:14: this line hands `label` a value from `score`, which the game changes. ...
        # > game.rb:16: this block goes over `score`, which the game changes. ...
        #
        # Setup is real Ruby, so a String keeps the number that it was made with.
        #
        #--
        # Reports from data rather than from the tree: RubyCompiler::ReadingVerbs::SetupWordTests
        # lists each of these, and says what it does not see.
        #++
        class WordsMadeFromChangedName
          NAME = :words_made_from_changed_name
          PLAIN_NAME = "words made in setup from a number that the game changes later"
          TOPIC = :data

          # @param made [Array<RubyCompiler::ReadingVerbs::SetupWordTests::MadeFromChangedName,
          #   RubyCompiler::ReadingVerbs::SetupWordTests::ReadByMethod,
          #   RubyCompiler::ReadingVerbs::SetupWordTests::HandedChangedName>]
          def initialize(made)
            @made = made
          end

          def detect(_program)
            @made.map { |each| Finding.new(check: NAME, severity: :warning, message: message(each), node: :program) }
          end

          private

          def message(made)
            "#{made.place}: #{source_message(made)} `#{made.name}`, which the game changes. " \
              "`draw_text` shows the words that setup made. The words do not change. " \
              "To show the number as it changes, write it in the `draw_text` call, as in `\"HP \#{hp}\"`."
          end

          # Where the words come from.
          def source_message(made)
            case made.to_h
            in { method_name: } then "the method `#{method_name}` reads"
            in { handed_to: nil } then "this block goes over"
            in { handed_to: } then "this line hands `#{handed_to}` a value from"
            in { made_on: } then "line #{made_on} can make these words from"
            end
          end
        end
      end
    end
  end
end
