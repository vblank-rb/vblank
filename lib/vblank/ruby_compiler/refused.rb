# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The one compiler error: per-frame code that the console cannot run. Its message has three
    # lines. The first names the file and line, the construct, and says it cannot run on the
    # console. The second says why, in one sentence about the console. The third says what to do,
    # and starts "To fix this".
    #
    # A constant outside the subset is the one exception: it keeps the words it has always had,
    # with its `allow:` way out (Constants).
    # Raised where Ruby would run a method of a library file the walk reads
    # (Calls.refuse_run_over_walked_method!). A fault of the library, never of a game.
    class WalkedMethodRunAsRuby < StandardError; end

    # What a refusal says before it has a line of the game: +what+ cannot run on the console,
    # +why+, and the +fix+.
    RefusalWords = Data.define(:what, :why, :fix)

    class Refused < BuildError
      # Say where this refusal was reached from: +place+ ("game.rb:42") is the line of a call, the innermost call first.
      # The words then end with the lines that called the method it is in, so a person can find the line of the game that
      # made the call, not only the line of the method that is refused.
      def reached_from(place)
        (@reached_from ||= []) << place
        self
      end

      # The call that was refused, a Prism node of the file +file+ (full path), set where the
      # refusal is for Ruby the compiler does not build.
      attr_reader :node, :file

      # Names which line was refused: +node+, a node of the file +file+, for a Ruby construct the
      # compiler does not build. Returns the refusal.
      def pointed_at(node, file)
        @node = node
        @file = file
        @not_built = true
        self
      end

      # Is this a refusal for Ruby the compiler does not build, with the line it refused?
      def not_built? = @not_built == true

      # Is this refusal, or the refusal it was written again from (#replaced_by), for Ruby the
      # compiler does not build?
      def unbuilt_ruby? = not_built? || @written_from_unbuilt == true

      # The words a refusal with printed code gives where that code must be left out, and what is
      # known of the helper: +without_code+ for a listing of several refusals, +cut_short_head+ to
      # start the words for a walk that stopped before later code, +writes_nothing+ whether the
      # code reached writes nothing, and +level+ the index in #calls_left of the call the fix is
      # printed at.
      FixNotes = Data.define(:without_code, :cut_short_head, :writes_nothing, :level, :reads_fields,
                             :with_objects)

      # A call the refusal left on its way out of a walk: +call+ (a Prism node) in the walk of
      # +root+ (the node of the method or block it is written in, in +file+), of the method
      # +definition+ (a Prism::DefNode, or nil) of +receiver+.
      # +caller_self+ is the object whose code made the call, and +definition_file+ the file
      # +definition+ is written in (+file+ is the one the call is written in).
      Left = Data.define(:root, :call, :definition, :receiver, :file, :caller_self,
                         :definition_file)

      # Keeps the notes for a refusal that prints code. Returns the refusal.
      def printing_no_code_as(without_code, cut_short_head:, writes_nothing:, level: 0,
                              reads_fields: [], with_objects: false)
        @fix_notes = FixNotes.new(without_code: without_code, cut_short_head: cut_short_head,
                                  writes_nothing: writes_nothing, level: level,
                                  reads_fields: reads_fields, with_objects: with_objects)
        self
      end

      # Notes that the refusal left +left+, a Left, and so did not walk what follows the call there.
      def left_call(left)
        (@calls_left ||= []) << left
        self
      end

      # The calls the refusal left, as Lefts, the innermost first.
      def calls_left = @calls_left || []

      # Does this refusal have code in its words?
      def prints_code? = !@fix_notes&.cut_short_head.nil?

      # The index in #calls_left of the call that the code is printed at.
      def fix_level = @fix_notes&.level || 0

      # The fields the printed fix reads.
      def fix_reads = @fix_notes&.reads_fields || []

      # The first line of the refusal that began the chain: the line that cannot run.
      def first_cause = @first_cause ||= message.lines.first.strip

      # This refusal, but with +words+ (a RefusalRewrite::Words) in place of its own, printed at the
      # call just left. The calls left so far count as named: the words name that call themselves.
      def replaced_by(words, chain = calls_left, level = chain.size - 1)
        replacement = Refused.new(words.message)
        replacement.carry_over(self, words, chain.first(level + 1))
        replacement
      end

      # Notes that this refusal is +error+ written again (#unbuilt_ruby? answers as +error+ did).
      def written_from(error)
        @written_from_unbuilt = error.unbuilt_ruby?
        self
      end

      # Takes the first line and the chain of calls of +from+, and the notes of +words+.
      def carry_over(from, words, chain)
        @first_cause = from.first_cause
        @written_from_unbuilt = from.unbuilt_ruby?
        @named_before = chain.size
        @held_back = from.held_back_reason
        chain.each { |left| left_call(left) }
        printing_no_code_as(words.message_without_code, cut_short_head: words.cut_short_head,
                                                        writes_nothing: words.writes_nothing,
                                                        level: chain.size - 1,
                                                        reads_fields: words.reads_fields,
                                                        with_objects: words.with_objects)
      end

      # This refusal as it reads in a listing of several: with no code where it has code to leave
      # out, else itself.
      def without_code
        return self unless prints_code?

        with_words_of_own(@fix_notes.without_code)
      end

      # This refusal as it reads where the walk stopped at the call at +place+ ("game.rb:42", its
      # text +call_text+) and did not walk +after_text+, which comes after it: with no code.
      # +before_text+ is the line of the game that the call is in, which the call can be put ahead
      # of, or nil where the call is not on a line of that game.
      def cut_short(place:, call_text:, after_text:, before_text:, hoistable: true)
        return self unless prints_code?

        advice = if !hoistable
                   "The call is inside `#{before_text}`, where it may not run, so it cannot be " \
                     "moved onto a line of its own. Fix the refused line named first, and build " \
                     "again to get the exact rewrite."
                 elsif before_text && before_text != call_text
                   "To fix this, put `#{call_text}` on a line of its own before `#{before_text}`, " \
                     "and build again to get the exact rewrite."
                 else
                   "To fix this, make the line that is refused above run first, since the build " \
                     "stops there, and build again to get the exact rewrite."
                 end
        with_words_of_own("#{@fix_notes.cut_short_head}\n" \
                          "At #{place} the build stopped at `#{call_text}` and did not walk " \
                          "`#{after_text}`, which comes after it, so what the game changes there " \
                          "is not known and no code is printed.\n#{advice}")
      end

      # This refusal as it reads where it stopped the walk of a whole routine: with no code.
      def cut_short_routine
        return self unless prints_code?

        with_words_of_own("#{@fix_notes.cut_short_head}\n" \
                          "The build stopped at this call and did not walk the rest of the " \
                          "routine it is in, so what the game changes there is not known and no " \
                          "code is printed.\n" \
                          "To fix this, make the line that is refused above run, and build again " \
                          "to get the exact rewrite.")
      end

      def with_words_of_own(words)
        plain = Refused.new(words)
        plain.carry_over_plain(self)
        plain.extend(Messages::WrittenMistake) if respond_to?(:written_mistake?)
        plain
      end

      # Takes the chain and the first line of +from+, with no code to print.
      def carry_over_plain(from)
        @first_cause = from.first_cause
        @written_from_unbuilt = from.unbuilt_ruby?
        @proof = from.proof
        @held_back = from.held_back_reason
        @named_before = from.named_before
        @reached_from = from.reached_from_places&.dup
        from.calls_left.each { |left| left_call(left) }
      end

      # none to print. A fix proved correct stays proved where the words no longer print it, which
      # is what lets the build work the call out itself (Methods#kept_answer).
      # lets the build work the call out itself (Methods#kept_answer).
      def proof
        notes = @proof || @fix_notes
        notes if notes&.cut_short_head || notes&.with_objects
      end

      # The places #reached_from has named, or nil.
      def reached_from_places = @reached_from

      # Is this the refusal of a helper whose code writes nothing, so that its line cannot hide a
      # place the game changes?
      def writes_nothing? = @fix_notes&.writes_nothing == true

      # The method called at the refused node, or nil where it is not a call.
      def verb = node.is_a?(Prism::CallNode) ? node.name : nil

      # How many calls #reached_from has named.
      # How many calls were named before the first line of #reached_from.
      def named_before = @named_before || 0

      def calls_named = named_before + (@reached_from&.length || 0)

      # Adds +reason+, why the build did not work the call out itself: it goes after the lines that
      # say what and why, ahead of the way out. The first one given stays.
      def held_back_by(reason)
        @held_back ||= reason
      end

      # The reason #held_back_by was given, or nil.
      def held_back_reason = @held_back

      def message
        words = @held_back ? super.lines.insert(2, "#{@held_back}\n").join : super
        return words if @reached_from.nil?

        "#{words}\nCalled from #{@reached_from.chunk_while { |line, next_line| line == next_line }.map(&:first).join(', from ')}."
      end

      # The error for +what+ (a phrase, with code in backticks) at +place+ ("game.rb:42").
      def self.at(place, what, why:, fix:) = new("#{place}: #{what} cannot run on the console.\n#{why}\n#{fix}")

      # The way out where one name holds a number and an Array.
      TWO_NAMES_FIX = "To fix this, use two names, one for the number and one for the Array."

      # Like #at, for Ruby the compiler does not build yet, though no console lacks what it needs:
      # the words say it is not built, never that the console cannot run it.
      def self.not_built_with_fix(place, what, why:, fix:) = new("#{place}: #{what} is not built yet on the plain Ruby compiler.\n#{why}\n#{fix}")

      # What a var handle answered that a plain Integer or Float does not: a game moving to the
      # compiler meets these where its code still treats a number as a handle.
      HANDLE_METHODS = %i[name value node source owner_name flip approach negate_abs store! increase! decrease!
                          boolean? fraction?].freeze

      # The refusal for +error+, a NoMethodError of a line of the game's, where it asks a number
      # for one of HANDLE_METHODS and +places+ (Places) say a place of setup holds that number; nil
      # for any other error, which stays Ruby's. The line is the first one in the game's own
      # files, so a method of a part the game wrote is named where it asks, and the line that
      # called it follows where that is another line of the game's.
      def self.refusal_for_handle_method_on_number(error, library_folder, places)
        number = error.receiver
        return unless number.is_a?(Numeric) && HANDLE_METHODS.include?(error.name) && places.setup_holds_number?(number)

        lines = (error.backtrace_locations || []).reject { |line| line.path.start_with?(library_folder) }
        return if lines.empty? || lines.first.path != error.backtrace_locations.first.path

        words = ["On the compiler, a game number is a plain Ruby number. A plain number has no `#{error.name}`."]
        caller_line = lines[1]
        if caller_line && game_file?(caller_line) && game_line(caller_line) != game_line(lines.first)
          words << "The method that has this line was called at #{game_line(caller_line)}."
        end
        words << "To fix this, use the number directly. Or give the method the object that holds the number."
        new("#{game_line(lines.first)}: This line calls `#{error.name}` on the number #{number}.\n#{words.join("\n")}")
      end

      def self.game_line(line) = "#{File.basename(line.path)}:#{line.lineno}"

      # The folders of Ruby's own files and of gems, whose lines are not the game's.
      NOT_GAME_FOLDERS = Ractor.make_shareable([RbConfig::CONFIG["rubylibdir"], *VBlank::EMULATOR_LIBRARIES, *Gem.path].map(&:dup))

      # Is +line+ in a file of the game's, not one of Ruby's own or of a gem?
      def self.game_file?(line) = NOT_GAME_FOLDERS.none? { |folder| line.path.start_with?(folder) }

      # Part of Ruby the compiler does not build yet, though the design says it will.
      def self.not_built_yet(place, what)
        new("#{place}: #{what} cannot run on the console yet.\n" \
            "The plain Ruby compiler builds only part of Ruby so far, and this is not in that part.\n" \
            "To fix this, write that part of the game another way, with what the compiler builds.")
      end

      # An object of the class +kind+, met at +place+, which answers `equal?` in its own way. The compiler tells objects
      # apart by which object each is, and Ruby's own `==` and `!=` do too, whatever `equal?` says.
      def self.own_identity!(kind, place)
        raise at(place, "#{Kinds::Variable.kind_words(kind).sub(/\Aa/, 'A')}, which has its own `equal?`,",
                 why: "The console tells two objects apart by which object each is, and a method of the game cannot change that.",
                 fix: "To fix this, give the method another name, such as `same_as?`.")
      end

      # The one error for +errors+, those that stopped lines of one build, each named once: the error itself where it
      # is the only one, so a build with one refused line reads as it did. Several are listed in the order of their
      # files and lines, after a line that counts them; one whose words name no line comes last.
      def self.listing(errors)
        return errors.first if errors.one?

        placed, unplaced = errors.partition { |error| error.message.match?(PLACE) }
        ordered = placed.each_with_index.sort_by do |error, met|
          _, file, line = error.message.match(PLACE).to_a
          [file, line.to_i, met]
        end
        Several.new("#{errors.size} lines of game code cannot run on the console. Each line is below.\n\n" \
                    "#{(ordered.map(&:first) + unplaced).map(&:message).join("\n\n")}", errors)
      end

      # The file and line a refusal's words start with.
      PLACE = /\A(.+?):(\d+): /

      # Several lines of one build refused, listed in one error (Refused.listing). +errors+ are the errors of each.
      class Several < Refused
        attr_reader :errors

        def initialize(message, errors)
          super(message)
          @errors = errors.freeze
        end
      end

      # A line refused only because it reads a local that a line left out before it sets (Exits#refuse_local_left_out!).
      # Once that line is named, this one is not: it can run where that line can.
      class LeftOut < Refused; end

      # A line that reads the machine it runs on, or asks about the build that is running. What it
      # gives while the game builds is this machine's answer or this build's, so no refusal made
      # from it offers to work the call out once, and no call is worked out over it. Each is a
      # class of its own for that: a fix is offered, and proved, for a plain Refused only.
      class MachineRead < Refused; end

      # A refusal that is the error of the build, alone: the walk has no value to go on with past
      # it, so what it would refuse after it would follow from it.
      class EndsWalk < Refused; end

      # A method that calls itself, or calls too deep. A walk that takes back what another refusal stopped, and walks it
      # another way, lets this one through: tried twice at every depth, it would never end.
      class TooDeep < Refused; end
    end

    # The walk met a stop on the path it is walking (PerFrameVerbs#stop_here!): nothing after it on
    # that path runs, so the walk leaves the path for the nearest place a path of the game's own
    # ends, a side of a played test or a round of a played loop, or the block. An Exception outside
    # StandardError, so nothing between rescues it by mistake.
    class Stopped < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
    end
  end
end
