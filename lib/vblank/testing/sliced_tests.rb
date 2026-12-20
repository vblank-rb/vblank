# frozen_string_literal: true

require_relative "whole_folder"

module VBlank
  module Testing
    # A game's tests build the smallest slice that holds what they ask about, and the few
    # end-to-end tests build the whole game. The folder a test is in says which kind it is: a test
    # under `test/whole/` is end to end and declares `whole_game`, and every other test declares the
    # slice it needs. The whole-game tests are the check that a slice and the game still agree.
    #
    # In the game's test helper, once, say where the whole game comes from. It is a block, since a
    # game made by a method (from a data pack, say) is made when the first test asks:
    #
    #   class Minitest::Test
    #     include VBlank::Testing
    #     sliced_from { PinballGame.from_the_pack }
    #   end
    #
    # A test class names its slice and plays it, and its tests share one build of it:
    #
    #   class TestRedFieldSpinner < Minitest::Test
    #     slice :red_board                    # or: slice features: %i[opening red_field]
    #     def test_a_spin_charges_the_spinner
    #       run = game_player.run(sliced_game.program(console: game_console), frames: 600)
    #       assert_equal 1, run[:spinner_charge]
    #     end
    #   end
    #
    # An end-to-end test, in test/whole/, builds the game with nothing cut:
    #
    #   class TestWholeGameTape < Minitest::Test
    #     whole_game
    #     def test_three_balls_lost_reach_the_high_score_table
    #       run = game_player.run(whole_game.program(console: game_console), tape: WHOLE_GAME_TAPE)
    #     end
    #   end
    #
    # The declarations check each other: `whole_game` outside test/whole/ is refused, `slice` inside
    # it is refused, a class takes one of the two, the whole game is refused from a test that
    # named a slice, and a slice that comes to the whole game is refused as a slice. A slice is
    # `Cartridge::Game#slice`, so it builds what `with_features`, `with_settings` and
    # `starting_with` build, and a cache that keys on the handle keeps it apart from the whole game
    # (CartridgeCache; `rake test` leaves test/whole/ out, `rake test:whole` plays it).
    #--
    # A class keeps its declaration in class instance variables, which hold only symbols and so read
    # from any Ractor. The built handles are kept for each Ractor, since a handle made from a
    # block is not shared. A declaration is read from the file that writes it (caller_locations), so
    # a test class cannot be in the wrong folder and still pass.
    #++
    module SlicedTests
      # What a test class gets to declare with.
      module ClassMethods
        # Says where the whole game comes from, for this class and the classes that inherit from it.
        # The block is run when a test first asks for a game, once for each Ractor.
        def sliced_from(&block)
          raise ArgumentError, "sliced_from needs a block that makes the whole game: `sliced_from { MyGame.game }`." unless block

          @sliced_from = shareable_if_possible(block)
        end

        # The block `sliced_from` was given, here or in a class above.
        def whole_game_maker
          return @sliced_from if defined?(@sliced_from) && @sliced_from

          superclass.respond_to?(:whole_game_maker) ? superclass.whole_game_maker : nil
        end

        # Names the slice this class plays: slices of the game by name (`slice :red_board`, more
        # than one are built together), or the features to build alone (`slice features:
        # %i[opening]`). Not in test/whole/, where a test builds the whole game.
        def slice(*names, features: nil)
          refuse_in_whole_folder!(caller_locations(1, 1).first)
          if names.empty? == features.nil?
            raise ArgumentError, "slice takes slice names or features:, one of the two, like `slice :red_board` " \
                                 "or `slice features: %i[opening]`."
          end
          refuse_after!(:whole_game)
          @slice_names = names.map(&:to_sym).freeze
          @slice_features = features&.map(&:to_sym)&.freeze
          nil
        end

        # Says this class is an end-to-end test, which builds the whole game from power-on. Only in
        # a file under test/whole/.
        def whole_game
          where = caller_locations(1, 1).first
          unless WholeFolder.whole?(where.path)
            raise ArgumentError, "whole_game is for the end-to-end tests in test/whole/, and #{where.path} is not in it. " \
                                 "To fix this, move the test to test/whole/. Or play a slice: `slice :name`."
          end
          refuse_after!(:slice)
          @whole_game = true
        end

        # What this class declared, or what the class above it did: [:slice, names, features],
        # [:whole], or nil.
        def declared_build
          return [:whole] if defined?(@whole_game) && @whole_game
          return [:slice, @slice_names, @slice_features] if defined?(@slice_names) && @slice_names

          superclass.respond_to?(:declared_build) ? superclass.declared_build : nil
        end

        private

        def refuse_in_whole_folder!(where)
          return unless WholeFolder.whole?(where.path)

          raise ArgumentError, "slice is for tests outside test/whole/, and #{where.path} is in it. A test in test/whole/ " \
                               "builds the whole game: write `whole_game`. Or move the test out of test/whole/."
        end

        # Refuses the declaration +other+ in a class that made the other one.
        def refuse_after!(other)
          made = defined?(@whole_game) && @whole_game ? :whole_game : (:slice if defined?(@slice_names) && @slice_names)
          return unless made == other

          raise ArgumentError, "#{self} says #{made} already. A test class builds a slice or the whole game, not both. " \
                               "To fix this, put the end-to-end tests in a class of their own in test/whole/."
        end

        def shareable_if_possible(block)
          Ractor.make_shareable(block)
        rescue Ractor::IsolationError
          block
        end
      end

      # The slice this test class named, built from the whole game: the same handle for every test
      # of the class, and for every class naming the same.
      def sliced_game
        kind, names, features = self.class.declared_build
        if kind == :whole
          raise ArgumentError, "#{self.class} is a whole-game test, which plays `whole_game`. A slice test is outside test/whole/."
        end
        raise ArgumentError, "#{self.class} plays a slice, and names none. To fix this, name one: `slice :name`." unless kind

        SlicedTests.built(self.class.whole_game_maker, [names, features]) do |whole|
          game = features ? whole.with_features(*features) : whole.slice(*names)
          refuse_whole_game!(game, names, features)
          game
        end
      end

      # The whole game, for an end-to-end test (`whole_game` in a class under test/whole/).
      def whole_game
        unless self.class.declared_build == [:whole]
          raise ArgumentError, "#{self.class} builds a slice, and the whole game is built by the end-to-end tests in " \
                               "test/whole/. To fix this, play `sliced_game`. Or move the test to test/whole/ " \
                               "and write `whole_game` in its class."
        end

        SlicedTests.built(self.class.whole_game_maker, :whole) { |whole| whole }
      end

      # +maker+'s whole game (built for the Ractor this runs in), or what +block+ makes of it, kept
      # for +key+. A game made once for each Ractor, since a block may make it from a data pack.
      def self.built(maker, key)
        raise ArgumentError, "The game's tests have not said where the whole game comes from. To fix this, write " \
                             "`sliced_from { MyGame.game }` in the test helper." unless maker

        kept = (Ractor.current[:vblank_sliced_games] ||= {})
        whole = (kept[[maker, :game]] ||= maker.call)
        kept[[maker, key]] ||= yield(whole)
      end

      private def refuse_whole_game!(game, names, features)
        return unless game.whole_game?

        asked = features ? "features #{features.inspect}" : "the slice #{names.map { |name| ":#{name}" }.join(', ')}"
        raise ArgumentError, "#{self.class} asks for #{asked}, which builds the whole game. A test builds a slice. " \
                             "To fix this, name a smaller slice. Or move the test to test/whole/ and write `whole_game`."
      end
    end
  end
end
