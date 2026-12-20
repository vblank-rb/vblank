# frozen_string_literal: true

require_relative "whole_folder"

module VBlank
  module Testing
    # A game's tests build the smallest slice that holds what they ask about, and the few
    # end-to-end tests build the whole game. The folder a test is in says which kind it is: a test
    # under `test/whole/` is end to end and declares `whole_game`, and every other test declares the
    # slice it needs. The whole-game tests are the check that a slice and the game still agree.
    #
    # In the game's test helper, once, name where the whole game comes from. It is a block, since a
    # game made by a method (from a data pack, say) is made when the first test class is written:
    #
    #   class Minitest::Test
    #     include VBlank::Testing
    #     sliced_from { PinballGame.from_the_pack }
    #   end
    #
    # A test class names its slice and plays it:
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
    # ### How often the game is made
    #
    # A class's slice (or the whole game) is made where the class is written, which is on the main
    # Ractor, and is shared with every test of the class, in a Ractor each or not: the maker runs
    # once. That needs the maker to be a block that reads only constants and calls methods (a test
    # in a Ractor cannot read a local variable), which `sliced_from` checks, and the game it makes
    # to be shareable (Ractor.shareable?), which a game declared with frozen strings and a block
    # that reads no local variable is. A game that is not shareable is made again by each test that
    # runs in a Ractor, and once for the main Ractor. Each test still builds its own program from
    # the handle (`sliced_game.program`), as it does with any handle: that is the interpreter's,
    # per Ractor.
    #
    # A class keeps its declaration in class instance variables, which hold only shareable values.
    # A declaration is read from the file that writes it (caller_locations), so a test class cannot
    # be in the wrong folder and still pass. Where a game cannot be built, the class is refused
    # where it is written, and not by its first test.
    #++
    module SlicedTests
      # What a test class gets to declare with.
      module ClassMethods
        # Names where the whole game comes from, for this class and the classes that inherit from
        # it. The block is run on the main Ractor when a class first needs the game. It is held
        # shareable, so it reads constants and calls methods and no local variable.
        def sliced_from(&block)
          raise ArgumentError, "sliced_from needs a block that makes the whole game: `sliced_from { MyGame.game }`." unless block

          begin
            Ractor.make_shareable(block)
          rescue Ractor::IsolationError
            raise ArgumentError, "The block given to sliced_from reads a local variable or an object made outside it, " \
                                 "and a test in a Ractor cannot share that. To fix this, read a constant or call a " \
                                 "method inside the block: `sliced_from { MyGame.game }`."
          end
          @sliced_from = block
        end

        # The block `sliced_from` was given, here or in a class above.
        def whole_game_maker
          return @sliced_from if defined?(@sliced_from) && @sliced_from

          superclass.respond_to?(:whole_game_maker) ? superclass.whole_game_maker : nil
        end

        # Names the slice this class plays: slices of the game by name (`slice :red_board`, more
        # than one are built together), or the features to build alone (`slice features:
        # %i[opening]`). Not in test/whole/, where a test builds the whole game. The slice is built
        # here, so a slice the game does not have is refused where it is written.
        def slice(*names, features: nil)
          refuse_in_whole_folder!(caller_locations(1, 1).first)
          if names.empty? == features.nil?
            raise ArgumentError, "slice takes slice names or features:, one of the two, like `slice :red_board` " \
                                 "or `slice features: %i[opening]`."
          end
          refuse_after!(:whole_game)
          @slice_names = names.map(&:to_sym).freeze
          @slice_features = features&.map(&:to_sym)&.freeze
          @shared_game = SlicedTests.shared(self, [:slice, @slice_names, @slice_features])
          nil
        end

        # Declares this class an end-to-end test, which builds the whole game from power-on. Only in
        # a file under test/whole/.
        def whole_game
          where = caller_locations(1, 1).first
          unless WholeFolder.whole?(where.path)
            raise ArgumentError, "whole_game is for the end-to-end tests in test/whole/, and #{where.path} is not in it. " \
                                 "To fix this, move the test to test/whole/. Or play a slice: `slice :name`."
          end
          refuse_after!(:slice)
          @whole_game = true
          @shared_game = SlicedTests.shared(self, [:whole])
          true
        end

        # What this class declared, or what the class above it did: [:slice, names, features],
        # [:whole], or nil.
        def declared_build
          return [:whole] if defined?(@whole_game) && @whole_game
          return [:slice, @slice_names, @slice_features] if defined?(@slice_names) && @slice_names

          superclass.respond_to?(:declared_build) ? superclass.declared_build : nil
        end

        # The game made where the class was written, when it can be shared with the tests in
        # Ractors; nil where it cannot, and each Ractor then makes it (SlicedTests.built).
        def shared_game
          return @shared_game if defined?(@shared_game) && @shared_game

          superclass.respond_to?(:shared_game) ? superclass.shared_game : nil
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

          raise ArgumentError, "#{self} declares #{made} already. A test class builds a slice or the whole game, not both. " \
                               "To fix this, put the end-to-end tests in a class of their own in test/whole/."
        end
      end

      # The slice this test class named, built from the whole game: the same handle for every test
      # of the class (see "How often the game is made").
      def sliced_game
        kind, = self.class.declared_build
        if kind == :whole
          raise ArgumentError, "#{self.class} is a whole-game test, which plays `whole_game`. A slice test is outside test/whole/."
        end
        raise ArgumentError, "#{self.class} plays a slice, and names none. To fix this, name one: `slice :name`." unless kind

        SlicedTests.game_for(self.class)
      end

      # The whole game, for an end-to-end test (`whole_game` in a class under test/whole/). The
      # handle is marked as the whole game, so its builds are kept in the whole game's cache
      # (Game#as_whole_game).
      def whole_game
        unless self.class.declared_build == [:whole]
          raise ArgumentError, "#{self.class} builds a slice, and the whole game is built by the end-to-end tests in " \
                               "test/whole/. To fix this, play `sliced_game`. Or move the test to test/whole/ " \
                               "and write `whole_game` in its class."
        end

        SlicedTests.game_for(self.class)
      end

      # What +klass+ plays: the game made where it was written, or made now in this Ractor where
      # that one cannot be shared.
      def self.game_for(klass)
        klass.shared_game || built(klass, klass.declared_build)
      end

      # The game of +klass+'s +declared+ build, made on the main Ractor where a class is written,
      # and given back when it can be shared with the tests in Ractors, else nil.
      def self.shared(klass, declared)
        game = built(klass, declared)
        Ractor.shareable?(game) ? game : nil
      end

      # The game +declared+ (as ClassMethods#declared_build gives it) names, made from +klass+'s
      # maker and kept for this Ractor. A slice that builds what the maker's game builds is
      # refused, since a slice test is not the whole game's.
      def self.built(klass, declared)
        maker = klass.whole_game_maker
        raise ArgumentError, "The game's tests do not say where the whole game comes from. To fix this, write " \
                             "`sliced_from { MyGame.game }` in the test helper." unless maker

        kept = (Ractor.current[:vblank_sliced_games] ||= {})
        kept[[maker, declared]] ||= game_of(klass, maker.call, declared)
      end

      def self.game_of(klass, whole, declared)
        kind, names, features = declared
        return whole.as_whole_game if kind == :whole

        game = features ? whole.with_features(*features) : whole.slice(*names)
        return game unless game.builds_as?(whole)

        asked = features ? "features #{features.inspect}" : "the slice #{names.map { |name| ":#{name}" }.join(', ')}"
        raise ArgumentError, "#{klass} asks for #{asked}, which builds the whole game. A test builds a slice. " \
                             "To fix this, name a smaller slice. Or move the test to test/whole/ and write `whole_game`."
      end
      private_class_method :game_of
    end
  end
end
