# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A call from per-frame code to a method of a part that only setup fills: `guards.kinds`, a
    # list of what a level holds, `level.each_cell`, the most pieces a floor has. Its answer is
    # fixed once setup is done, so the call is run as plain Ruby while the game builds and the
    # answer it gives is used as a known value, which is what Ruby gives on every pass.
    #
    # Walking such a method as game code refuses what Ruby does inside it that the walk does not
    # build (`enum_for`, `select` over an Array setup made). Running it builds all of Ruby.
    #
    # ### When a call is run, and when it is walked
    #
    # A call is run only where all of these hold, and walked as before where one does not:
    #
    # - it is given no block, and its arguments are numbers, names, strings, nil, true or false;
    # - its receiver is an object setup made, not a part made as the game plays;
    # - the method, and every method of the game's it calls, names no field, local, constant or
    #   global that holds or reaches a place the game changes as it plays (SetupWatch, held to the
    #   places this build knows to be played);
    # - it changes nothing and records no line of the game: a part it changed is put back;
    # - it gives the same answer twice, so no counter or random number is in it.
    #
    # A place the game changes is known to the build only as the walk finds it. A place found
    # played after a call was run starts the build again (RubyCompiler.next_build), as it does for
    # a `once`, and the call is held to it in that build: the build stops only when no place is
    # found again, so the call that stays run is one no place it read is played in.
    #
    # ### What the call gives
    #
    # An answer that is an Enumerator (`enum_for`) is the Array of what it yields, taken now. An
    # Array or a Hash is a new one for each call, as the one a literal makes is, so a write into it
    # by per-frame code changes that copy and never an object setup holds. A call whose answer is an
    # Array or Hash that setup holds (a getter) is not run: that object is the place, and is walked.
    module SetupHelpers
      # What a call gives where it is not run while building.
      NOT_FIXED = Object.new.freeze

      # The classes of the framework itself, by name: VBlank and what is inside it, never a game's
      # class that only starts with the same letters.
      VBLANK_CLASS = /\AVBlank(::|\z)/

      # The values a call may be given.
      PLAIN_ARGUMENTS = [Numeric, Symbol, String, NilClass, TrueClass, FalseClass].freeze

      private

      # The answer of +method+ called at +node+ on +receiver+ with +arguments+ and +keywords+, run
      # as plain Ruby now, or NOT_FIXED.
      def fixed_helper_answer(node, receiver, method, arguments, keywords)
        return NOT_FIXED unless fixed_helper_call?(node, receiver, method, arguments, keywords)

        # Positional values and keyword pairs are kept apart, so `pick(a: 1)` and `pick(b: 1)`, or
        # `pick(1)` and `pick(a: 1)`, are two calls.
        key = [receiver.__id__, method.owner, method.name,
               arguments.map { |given| given_key(given) },
               keywords.map { |name, given| [name, given_key(given)] }]
        answer = @builder.cached_helper_answer(key) do
          run_helper_as_setup(node, receiver, method, arguments, keywords)
        end
        answer.equal?(NOT_FIXED) ? NOT_FIXED : walk_value(node, answer)
      end

      # +answer+ as a value of this walk, a new Array or Hash for each call as Ruby makes one for a
      # literal: a copy whose items are what Ruby gave, so the game can change it without changing
      # an object setup holds.
      def walk_value(node, answer)
        case answer
        when Array then make_array(node, answer.map { |item| walk_value(node, item) })
        when Hash then made_by_line(node, answer.transform_values { |item| walk_value(node, item) })
        when String then answer.dup.freeze
        else answer
        end
      end

      def fixed_helper_call?(node, receiver, method, arguments, keywords)
        node.is_a?(Prism::CallNode) && node.block.nil? && !library_walk? &&
          game_helper_receiver?(receiver) &&
          !method.source_location.first.start_with?(VBlank::LIBRARY_FOLDER) &&
          [*arguments, *keywords.values].all? do |given|
            plain_argument?(given) || setup_argument?(given)
          end
      end

      # Is +receiver+ an object setup made or a class of the game's, and none of VBlank's?
      def game_helper_receiver?(receiver) = !framework_object?(receiver)

      # Is +object+ the builder, a value or part the build makes, or an object of VBlank's own
      # classes? The one test for a receiver, an argument and what a call reaches.
      def framework_object?(object)
        return true if object.is_a?(Kinds::Made) || object.is_a?(DSL::Value)
        return true if object.equal?(@builder)

        VBLANK_CLASS.match?((object.is_a?(Module) ? object.name : object.class.name).to_s)
      end

      def plain_argument?(given) = PLAIN_ARGUMENTS.any? { |kind| given.is_a?(kind) }

      # Is +given+ an object that setup holds and the game never changes?
      def setup_argument?(given)
        !played?(given) && !given.is_a?(Proc) &&
          !given.is_a?(Module) && !framework_object?(given) && !@places.path_of(given).nil?
      end

      # A value that is the same call from one line to the next: a plain value, or the object it is.
      def given_key(given) = plain_argument?(given) ? given : given.__id__

      # Runs +method+ twice under SetupWatch, answering what it gave where it gave the same, or
      # NOT_FIXED where it reached a played place, changed a part, recorded a line or gave another
      # answer.
      def run_helper_as_setup(node, receiver, method, arguments, keywords)
        objects = [*arguments, *keywords.values].reject { |given| plain_argument?(given) }
        # A part or argument with a field the game changes: its readers and members are no help to
        # the watch.
        return NOT_FIXED if [receiver, *objects].any? { |object| @places.played_field_of?(object) }

        before = @places.reach([[receiver, [:self]], *objects.map { |given| [given, [:argument]] }])
        # A part that holds the game's own handles (a pool, a variable, a table) can read and change
        # what the cartridge holds, which is the walk's to follow.
        return NOT_FIXED if before.each_key.any? { |held| framework_object?(held) }

        mark = @builder.undo_mark
        answers = Array.new(2) { helper_answer(node, receiver, method, arguments, keywords) }
        fixed = answers.first == answers.last && !answers.first.equal?(NOT_FIXED)
        fixed &&= @places.changed_part(before).nil?
        fixed &&= @builder.recorded_after(mark.statements).to_a.empty?
        # A getter that hands out an object setup holds is no worked-out answer: the object is the
        # place.
        fixed &&= !aliasing?(answers.first, before)
        return answers.first if fixed

        @places.put_back(before)
        @builder.undo_to(mark)
        NOT_FIXED
      end

      # What one run of +method+ gives, an Enumerator as the Array of what it yields, or NOT_FIXED
      # where a place the game plays is reached or Ruby raises an error (it is raised again where
      # the call is walked).
      def helper_answer(node, receiver, method, arguments, keywords)
        @builder.noting_verb_error do
          SetupWatch.new(@places, place(node), [], pure: true).watching do
            @builder.keeping_array_settings do
              answer = method.call(*arguments, **keywords)
              answer.is_a?(Enumerator) ? answer.to_a : answer
            end
          end
        end
      rescue Once::ReachesPlayed, VBlank::BuildError
        # A verb of the game's that refuses the call (a block given to `each` of a pool) is no
        # setup-only helper.
        NOT_FIXED
      rescue SystemStackError
        # A method that calls itself without end is refused where it is walked.
        NOT_FIXED
      rescue StandardError => e
        # Ruby's own error, of a line of the game's: the call is walked, and stops the game where it
        # runs. One that VBlank's code raises is a fault here. This file's own frames are not: a
        # method called through `method.call` that Ruby refuses (a wrong argument count) fails at
        # the call, whose first frame is here, and is the game's error too.
        origin = e.backtrace_locations&.first&.path.to_s
        raise if origin.start_with?(VBlank::LIBRARY_FOLDER) && !origin.end_with?("setup_helpers.rb")

        NOT_FIXED
      end

      # Is +answer+, or an Array, Hash or String inside it, an object +snapshot+ (Places#reach)
      # holds? Such an answer is the place itself, as a getter gives, and is not copied.
      def aliasing?(answer, snapshot)
        case answer
        when Array then snapshot.key?(answer) || answer.any? { |item| aliasing?(item, snapshot) }
        when Hash then snapshot.key?(answer) || answer.each_value.any? { aliasing?(_1, snapshot) }
        when String then snapshot.key?(answer)
        else false
        end
      end
    end
  end
end
