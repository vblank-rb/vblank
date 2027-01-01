# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The loops of per-frame code, mixed into Walk: `while`, `until`, `for`, `loop`, and the
    # counted walks of Integer and Range and of a known Array (`times`, `upto`, `downto`, `step`,
    # `each`, `each_with_index`), with `break` and `next`.
    #
    # A loop whose test and count are known is gone round while building, as Ruby goes round it,
    # each round compiled with its own known values. A loop whose test or count is played is a
    # loop the game runs, compiled once, and the locals it may write are made variables before it
    # (Branches#promote_written!). A known loop with a `break` or `next` under a played test is the
    # game's too: the rounds walked so far are taken back (PerFrameVerbs#undo_to) and it is
    # compiled again as a loop the game runs, from the same start.
    #
    # Method: partial evaluation's unfolding (Jones, Gomard and Sestoft): a loop whose test and
    # count are known is gone round while building.
    module Loops
      # The most rounds of a known count written out one after another. A count above it is a loop
      # the game runs, with its count known, unless a round needs its number while building
      # (#write_out_where_needed).
      MOST_ROUNDS_WRITTEN_OUT = 64

      # The most rounds of a walk with no end the build goes round before it stops. Ruby would go on
      # for ever; a walk that records nothing is worked out while the game is built, so one that no
      # `break` leaves would hang the build. A legal walk whose `break` comes after this many rounds
      # is refused too. It costs a few seconds of counting, about a tenth of a millisecond a round.
      MOST_ROUNDS_OF_ENDLESS_WALK = 25_000

      # The most rounds written out of a walk that a loop the game runs cannot make: one whose items
      # hold Arrays, which no table holds. A longer one is refused.
      MOST_ROUNDS_WRITTEN_OUT_WHOLE = 4096

      # The most lines a walk written out for its colors may record, the walks inside it included
      # (#write_out_where_needed). Each round written out costs lines of the cartridge of its
      # own, some tens of bytes for a pixel, and the DOS build keeps all of a game's code in 64 KB.
      # This leaves most of that to the game, and is well past what a game paints with a color of
      # its own in one walk: a ramp across the screen, a 16 by 16 swatch of 256.
      MOST_STATEMENTS_WRITTEN_OUT_FOR_COLOR = 1024

      # Stops a reading of the game part way, to read it again with what it found
      # (RubyCompiler.block_to_read_again). No error, so no `rescue` of the walk's keeps it.
      class ReadAgain < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
        attr_reader :builder

        def initialize(builder)
          super("the game is read again")
          @builder = builder
        end
      end

      # What a `loop do` the game runs gives where no `break` leaves it and a way out of the method
      # may: nothing, since the lines after it run only where it never ends. A method whose last
      # line it is keeps no answer from it (Exits#keep_exit_answer).
      ENDS_BY_LEAVING = Object.new.freeze

      # The refusal of a `break` with a value out of a loop the game runs that can end on its own.
      NO_LOOP_VALUE = "`break` with a value out of a counted walk the game runs"

      # How many rounds a known loop may go while building before it is taken as one that never
      # stops, as Ruby's would not.
      MOST_BUILD_ROUNDS = 1_000_000

      # The longest loop the game runs on a test: the biggest count the game's numbers hold.
      MOST_PASSES = IR::Guardrails::Checks::LoopNeverWaits::MOST_PASSES

      # A loop being walked: +played+ where the game runs it, and how many played branches and
      # loops were open around it, so a jump under a played test inside a known loop is seen.
      # +answer+ is what a `break` out of it gives (Answer).
      Frame = Data.define(:played, :depth, :answer) do
        def initialize(played:, depth:, answer: Answer.new)
          super
        end
      end

      # What a loop gives through `break`: on a known loop, whether a break left it and the value it
      # gave; on a loop the game runs, the variable each `break` with a value writes, and whether
      # any `break` gave none. +set_at_jump+ is nil until a `break` or `next` is met in a loop the
      # game runs, and then the locals set at the first one, by scope ([scope, names]): the lines
      # after a jump may not run on a round, so only those are set on every round.
      # +refusal+ names a loop the game runs whose `break` with a value is not built yet, since
      # the loop can also end on its own and give nil.
      class Answer
        attr_accessor :given, :broke, :variable, :plain, :set_at_jump

        # Does `next` of an enumerator that ran out leave the loop (StopIteration), so that it gives
        # the enumerator's Array where no `break` gave a value?
        attr_accessor :ends_by_stop

        # What each `next` of an enumerator in the loop walked: how many calls of it, and how many
        # items it has, by the Enumerator. +fresh_each_pass+ is false once one was made before the
        # loop's pass, so that it may already be part way through.
        attr_reader :next_calls
        attr_accessor :fresh_each_pass, :broke_in_first_round

        # Does a `break` that every round reaches come before the enumerators run out? Where it
        # does, `next` never runs past the end, and the loop gives what `break` gave.
        def stop_unreachable?
          @broke_in_first_round && @fresh_each_pass && @next_calls.all? { |_, (calls, items)| calls <= items }
        end

        # What the loop gives where no `break` leaves it (Otherwise), where something uses what it
        # gives.
        attr_accessor :otherwise

        # Is the loop a counted walk, which gives what it walked where it ends on its own?
        attr_accessor :walks

        # Is the "loop" the one round a verb's block is walked in, so that
        # `next` has a place to jump to? A `break` there goes out of the verb, which the game cannot
        # do.
        attr_accessor :block_round

        # Is the region the block of a `repeat` the game runs, which a `break` of its own leaves?
        attr_accessor :repeat_block

        # In the one round of a verb's block (block_round): does a
        # `break` end that round alone (`every`), or set this variable, which the repeat around the
        # round reads to leave itself?
        attr_accessor :break_ends_round, :break_flag

        # Is the loop's test being walked, where a jump is not built?
        attr_accessor :in_test

        attr_reader :refusal

        # Where a `while` the game runs begins, when a `break` with a value may give its answer: the
        # place that holds the value, or nil where the loop ends by its test, is set to nil there.
        attr_accessor :nil_mark

        # Is the loop a `loop do`, which StopIteration leaves?
        attr_accessor :forever

        def initialize(refusal: nil)
          @refusal = refusal
          @given = @variable = @set_at_jump = nil
          @broke = @plain = @in_test = @walks = false
          @next_calls = {}.compare_by_identity
          @fresh_each_pass = true
          @broke_in_first_round = false
        end
      end

      # What a walk the game runs gives where it ends on its own: what it walked, +receiver+, as it
      # was at +mark+, ahead of the loop.
      Otherwise = Data.define(:receiver, :mark)

      # A color mixed from a number the game works out, met in a walk the game runs that can be
      # written out instead. An Exception outside StandardError, as PlayedJump is.
      class PlayedColorMix < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
        # The verb that mixed it, `rgb` or `rgb8`.
        attr_reader :name

        def initialize(name)
          @name = name
          super("a color mixed from a number the game works out")
        end
      end

      # A line that declares a sprite (`sprite`, or words and numbers on a tiled screen, a sprite a
      # letter), met in a walk the game runs that can be written out instead. A sprite is declared
      # once, where its line is written, so a loop would declare one and show it for the last
      # round's number. An Exception outside StandardError, as PlayedJump is.
      class PlayedSprite < Exception # rubocop:disable Lint/InheritException -- the compiler's own
        def initialize(words: false)
          @words = words
          super("a sprite declared in a walk the game runs")
        end

        # Is the line words or a number, rather than `sprite`?
        def words? = @words
      end

      # A wait for the next frame, met in a walk being written out for its words. An Exception
      # outside StandardError, as PlayedJump is.
      class PlayedWait < Exception # rubocop:disable Lint/InheritException -- the compiler's own
        def initialize(message = "a wait in a walk written out for its words") = super
      end

      # A jump under a played test, met while a known loop was gone round: that loop must be the
      # game's. An Exception outside StandardError, so nothing between rescues it by mistake.
      class PlayedJump < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
        attr_reader :frame

        def initialize(frame)
          @frame = frame
          super("a jump under a played test")
        end
      end

      # The counted walks a block can be given, by the class of the receiver.
      COUNTED = Ractor.make_shareable({ Integer => %i[times upto downto step], Range => %i[each step each_with_index],
                  Array => %i[each each_with_index each_index reverse_each] })

      private

      # --- jumps ---

      # `break` or `next` at +node+.
      def jump(node, word)
        return leave_known_block(node, word) if @known_block && @loops.size == @known_block.loops
        return give_answer(node, word) if @next_answers && word == :next && @loops.empty?
        return leave_own_block!(node, :break) if @running && word == :break && @loops.empty?

        given = jump_value(node, word)
        frame = @loops.last
        return break_with_value(node, frame, given) if node.arguments && word == :break && frame && frame.played != :verb
        return leave!(node, word) if frame.nil? && word == :next && @exit.kind == :block
        refuse_not_built!(node, "`#{word}` out of a game block") unless frame
        return leave_repeat_block!(node, frame) if word == :break && frame.answer.repeat_block && !node.arguments

        refuse_not_built!(node, "`#{word}` out of a verb's block") if frame.played == :verb
        if word == :break && frame.answer.block_round && !node.arguments && (frame.answer.break_ends_round || frame.answer.break_flag)
          return leave_round_by_break!(node, frame)
        end
        refuse_not_built!(node, "`break` out of a verb's block") if word == :break && frame.answer.block_round
        return leave_block_round!(node, frame) if word == :next && frame.answer.block_round

        refuse_not_built!(node, "`#{word}` in a block that takes things out of an Array drawn as sprites") if frame.played == :drawn_removal
        if frame.played && word == :break
          frame.answer.plain = true
          keep_nil_left(node, frame.answer) if frame.answer.otherwise
        end
        leave_round!(node, frame, word) if frame.played
        raise PlayedJump, frame if @played_depth > frame.depth

        frame.answer.broke = true if word == :break
        throw frame, word
      end

      # The value a `break` or `next` at +node+ is given, worked out where it is written: one
      # value or none. `next`'s value is a block's answer, which no loop built here reads.
      def jump_value(node, word)
        return nil unless node.arguments

        given = node.arguments.arguments
        refuse_not_built!(node, "`#{word}` with more than one value") unless given.size == 1
        value(given.first)
      end

      # A `break` with no value at +node+ leaves a walk whose value is used: nil, where the walk
      # gives what it walked otherwise. Only a number can be kept in a place beside nil.
      def keep_nil_left(node, answer)
        otherwise = answer.otherwise
        unless Kinds.of(otherwise.receiver)
          refuse_not_built!(node, "`break` out of a walk of #{Kinds::Variable.class_words(otherwise.receiver)}, whose value is kept,")
        end
        keep_left(node, answer, nil)
      end

      # The walk that gives +answer+ gives +given+, where the `break` at +node+ leaves it.
      def keep_left(node, answer, given)
        otherwise = answer.otherwise
        answer.variable ||= @builder.record_at(otherwise.mark) { Kinds::Variable.made(@builder, :answer, otherwise.receiver, place(node)) }
        answer.variable.write(given, place(node))
      end

      # The Answer of a walk of +receiver+ at +node+ the game runs, about to be recorded.
      def walk_answer(node, receiver)
        Answer.new(refusal: NO_LOOP_VALUE).tap do |answer|
          answer.walks = true
          answer.otherwise = Otherwise.new(receiver: receiver, mark: @builder.statement_mark) unless unused?(node)
        end
      end

      # `break value` out of +frame+: on a known loop the value the loop gives; on one the game runs
      # the variable the loop's answer is read from, written here before the jump.
      def break_with_value(node, frame, given)
        answer = frame.answer
        unless frame.played
          raise PlayedJump, frame if @played_depth > frame.depth

          answer.broke = true
          answer.given = given
          throw frame, :break
        end
        break_out_of_walk(node, frame, given) if answer.walks
        refuse_loop_value!(node, answer.refusal) if answer.refusal && !answer.nil_mark
        if answer.nil_mark
          answer.variable ||= @builder.record_at(answer.nil_mark) do
            Kinds::NilVariable.made(@builder, :answer, @builder.variable_site(:answer, place(node)), place(node))
          end
          answer.variable.write(given, place(node))
        elsif answer.variable
          answer.variable.write(given, place(node))
        else
          answer.variable = Kinds::Variable.made(@builder, :answer, given, place(node))
        end
        frame.answer.broke_in_first_round ||= @played_depth == frame.depth + 1
        leave_round!(node, frame, :break)
      end

      # A `break` that gives a value out of a loop the game runs: the loop can also end by its test,
      # and then Ruby gives nil, so the value goes in a variable of the game's own.
      def refuse_loop_value!(node, what)
        raise Refused.at(place(node), what,
                         why: "The loop can also end by its test, and then Ruby gives nil, which a game does not keep here.",
                         fix: "To fix this, set a variable before the `break`, and write `break` alone.")
      end

      # `break` with +given+ out of +frame+, a walk the game runs: what the walk gives, where
      # something uses it and it is of the kind the walk gives where it ends on its own.
      def break_out_of_walk(node, frame, given)
        answer = frame.answer
        if answer.otherwise.nil?
          unused_until_asked(given.is_a?(Kinds::State) ? given.handle : given)
        else
          kind = Kinds.of(answer.otherwise.receiver)
          refuse_loop_value!(node, answer.refusal) unless kind && kind == Kinds.of(given)
          keep_left(node, answer, given)
        end
        leave_round!(node, frame, :break)
      end

      # `next` at +node+ in a verb's block ends that run of the block: the one round it is walked in
      # (#walk_block_played) is left, so no line after the jump is walked as one that runs.
      def leave_block_round!(node, frame)
        note_jump(frame)
        @builder.record_loop_jump(:break)
        raise Stopped
      end

      # `break` at +node+ in a block that also has a `next`: the block's one round is left. In
      # `every` that ends the run of the block, as Ruby's `break` leaves the verb that runs it once.
      # In a `repeat` the round's flag is set first, and the repeat leaves itself where the round
      # ended (#in_one_round_loop).
      def leave_round_by_break!(node, frame)
        frame.answer.break_flag&.write_value(1)
        leave_block_round!(node, frame)
      end

      # `break` at +node+ in the block of a `repeat` leaves that repeat: the IR's own break, which
      # ends the innermost loop recorded, and the block's walk is no loop of its own, so that is the
      # repeat.
      def leave_repeat_block!(node, frame)
        refuse_not_built!(node, "`break` in the test of a loop the game runs") if frame.answer.in_test

        note_jump(frame)
        @builder.record_loop_jump(:break)
        raise Stopped
      end

      # Leaves a round of +frame+, a loop the game runs, by +word+ at +node+: the path ends here, so
      # no line after the jump is walked as one that runs.
      def leave_round!(node, frame, word)
        refuse_not_built!(node, "`#{word}` in the test of a loop the game runs") if frame.answer.in_test

        note_jump(frame)
        @builder.record_loop_jump(word)
        raise Stopped
      end

      # A `break` or `next` met in +frame+, a loop the game runs: the locals set now are noted at
      # the first one (Answer#set_at_jump).
      def note_jump(frame)
        frame.answer.set_at_jump ||= @scopes.map do |scope|
          [scope, scope.filter_map { |name, slot| name unless slot.value.is_a?(Branches::Unset) }]
        end
      end

      # Is the local +name+ of +scope+ set on every round of the loop the game runs that gave
      # +answer+, where it is set at the end of the round's walk: set before the first jump in it,
      # or there was none?
      def set_before_jump?(answer, scope, name)
        return true unless answer.set_at_jump

        _, names = answer.set_at_jump.find { |each_scope, _| each_scope.equal?(scope) }
        names.include?(name)
      end

      # What a loop the game runs that broke through +answer+ gives: the variable its breaks wrote,
      # or nil where none gave a value. Refused where some gave one and others none.
      def played_loop_answer(node, answer)
        return nil unless answer.variable

        if answer.plain && answer.ends_by_stop
          refuse_stop_iteration_value!(node) unless answer.stop_unreachable?
        elsif answer.plain
          refuse_not_built!(node, "A loop whose `break` gives a value on one path and none on another")
        end
        answer.variable.read
      end

      # A `loop do` at +node+ whose `break` gives a value, and that `next` of an enumerator can
      # leave by running past the end: Ruby gives the Array the enumerator walked then.
      def refuse_stop_iteration_value!(node)
        raise Refused.at(place(node), "The value of this `loop do`, which is a number on some passes and an Array on others",
                         why: "A `break` gives the loop a number. Where `next` runs past the end, Ruby gives the Array " \
                              "the enumerator walked. A place in a game holds one kind.",
                         fix: "To fix this, set a variable before the `break` and write `break` alone, " \
                              "or ask the enumerator's size before `next`.")
      end

      # `enumerator.next` at +node+, where +enumerator+ is one setup made over an Array it wrote:
      # the items in turn, one for each call, the place it has reached kept in a variable of the
      # game's. Past the last item Ruby raises StopIteration: that leaves the `loop do` it is in,
      # and stops the game where it is in none.
      def enumerator_next(node, enumerator)
        size = enumerator.size
        refuse_not_built!(node, "`next` on an Enumerator with no end (`cycle`)") if size == Float::INFINITY
        items = size.nil? ? refuse_not_built!(node, "`next` on an Enumerator of unknown size") : enumerator.dup.to_a.freeze
        position = @builder.enumerator_position(enumerator)
        unless position
          position = @builder.noting_lasting_places { @builder.var(@builder.reserve_free_variable_name(:enumerator_at), 0) }
          @builder.note_variable_with_no_var_line(position.name)
          @builder.note_enumerator_position(enumerator, position)
          # Made on each pass that reaches its line, an Enumerator starts at its first item there.
          start_mark = @builder.paired_enumeration_mark(enumerator)
          if start_mark
            @builder.note_set_each_pass(position.name)
            @builder.record_at(start_mark) { position.write_value(0) }
          end
        end
        forever = @loops.reverse.find { |frame| frame.answer.forever }
        done = position >= items.size
        if forever
          forever.answer.ends_by_stop = true
          forever.answer.fresh_each_pass &&= !@builder.paired_enumeration_mark(enumerator).nil?
          calls, = forever.answer.next_calls[enumerator]
          forever.answer.next_calls[enumerator] = [calls.to_i + 1, items.size]
          done.open_branch
          @played_depth += 1
          begin
            jump(node, :break)
          rescue Stopped
            nil
          ensure
            @played_depth -= 1
            @builder.close_branch
          end
        else
          stop_where(done) { "#{place(node)}: iteration reached an end (StopIteration)" }
        end
        at = @builder.hidden_variable(:copy)
        at.write_value(position)
        position.write_value(position + 1)
        return apply(node, items, :[], [at], {}) unless item_rows?(items)

        # Rows of the same size, as `each_with_index` pairs an item with its place: a row of
        # what each column holds at the place reached.
        Array.new(items.first.size) { |column| apply(node, items.map { |row| row[column] }, :[], [at], {}) }
      end

      # Are +items+ rows of the same size, each of whole numbers or nil?
      def item_rows?(items)
        items.any? && items.all?(Array) && items.map(&:size).uniq.one? &&
          items.all? { |row| row.all? { |cell| cell.nil? || cell.is_a?(Integer) } }
      end

      # Takes +frame+ off the loops open. By identity: two loops open at once can be equal Frames,
      # and the outer one stays open.
      def leave_loop(frame)
        @loops.delete_at(@loops.rindex { |each| each.equal?(frame) })
      end

      # Runs +body+ as one round of the known loop +frame+: what a jump in it does to the loop, nil
      # for none.
      def round_of(frame, &body) = catch(frame) { yield && nil }

      # Walks a known loop, its rounds made by the block, which is handed a block to call for each
      # round and stops when that answers :break. Gives what +finished+ makes of the loop's Answer:
      # the value a `break` gave, or nil. Where a jump under a played test is met, the rounds are
      # taken back and +played+ is called instead, and its answer given. +game_while+ is true for a
      # `while`, `until` or `loop` (Builder#writing_out_round).
      def known_loop(played, finished: ->(answer) { answer.given }, forever: false, game_while: forever)
        frame = Frame.new(played: false, depth: @played_depth)
        frame.answer.forever = forever
        mark = @builder.undo_mark
        words = @builder.walk_mark
        saved = @scopes.map(&:dup)
        @loops.push(frame)
        rounds = 0
        begin
          # Each round makes its variables again, and each keeps a bound of its own.
          # The rounds written out make the Hash of a line again each time, as a loop of the game
          # does, so a second name kept over them is watched too.
          _, _, seconds = @builder.choices.loop_rounds.walk do
            yield(lambda do |&body|
              @builder.writing_out_round(game_while: game_while) do
                @builder.making_variables_for(rounds += 1) { round_of(frame, &body) }
              end
            end)
          end
          @builder.refuse_words_in_waiting_walk!(words)
          seconds.each { |second| refuse_stale_second_name!(*second) }
          return finished.call(frame.answer)
        rescue PlayedJump => e
          raise unless e.frame.equal?(frame)
        ensure
          leave_loop(frame)
        end
        @builder.undo_to(mark)
        @scopes.each_with_index { |scope, at| scope.replace(saved[at]) }
        played.call
      end

      # Runs +body+ inside a loop the game runs. A round ends at a stop in it.
      def in_played_loop(answer = Answer.new(refusal: NO_LOOP_VALUE), runs_once: false, played: true)
        in_played_loop_frame(answer, runs_once: runs_once, played: played) do
          yield
        rescue Stopped
          nil
        end
      end

      # Runs +body+ with a loop the game runs open, as in_played_loop does, but a stop in it ends
      # the path around the loop too: for a loop's test, which is worked out on every round, so
      # what it reads must be taken as a round would take it. A local unset before the loop and
      # set in it is unset after, since the game may go round no times or leave before the write,
      # unless the loop +runs_once+ at least and the local was set before any jump in it.
      def in_played_loop_frame(answer = Answer.new(refusal: NO_LOOP_VALUE), runs_once: false, played: true)
        frame = Frame.new(played: played, depth: @played_depth, answer: answer)
        unset = unset_locals
        @loops.push(frame)
        @played_depth += 1
        forget_known_fields!
        walk_round { yield }
      ensure
        @played_depth -= 1
        forget_known_fields!
        leave_loop(frame)
        unset = unset.reject { |local| set_before_jump?(answer, local.scope, local.name) } if runs_once
        unset_again(unset)
      end

      # Walks the lines of a loop the game plays, given as the block, and notes each Hash a line was
      # built without that a line below gives the name it reads (LoopRounds).
      def walk_round
        given, missed, seconds = @builder.choices.loop_rounds.walk { yield }
        missed.each { |known| @builder.choices.note_read_before_made(known) }
        seconds.each { |second| refuse_stale_second_name!(*second) }
        given
      end

      # --- while, until, loop ---

      def while_loop(node, stops_when:)
        if node.begin_modifier?
          refuse_begin_loop_with_jump!(node, stops_when) if jumps_in?(node.statements)

          # The body runs once before the test is asked, then as the rounds of a `while`: written
          # out twice.
          @builder.writing_out_round(game_while: true) { statement(node.statements) } if node.statements
        end

        counted = -> { played_while(node, stops_when) }
        written = -> { known_while(node, stops_when, most: nil, otherwise: counted) }
        known_while(node, stops_when, most: MOST_ROUNDS_WRITTEN_OUT,
                                      otherwise: -> { write_out_where_needed(node, nil, counted, written) })
      end

      def refuse_begin_loop_with_jump!(node, stops_when)
        refuse_not_built_with_fix!(node, "`begin ... end #{stops_when ? 'until' : 'while'}` with a jump in it",
                                   why: "Its first round runs before the test, written apart from the others, where `break` and `next` have no loop to leave.",
                                   fix: "To fix this, write `loop do`, the lines, then `break #{stops_when ? 'if' : 'unless'} #{node.predicate.slice}`. " \
                                        "Where a line uses `next`, put the lines after it inside an `if` in its place.")
      end

      # The rounds of a `while` gone round while building, as Ruby goes round them. +otherwise+ is
      # called where its test is one the game plays, or it goes round more than +most+ times
      # (nil for no most).
      def known_while(node, stops_when, most:, otherwise:)
        calls_before = @builder.routine_calls.size
        known_loop(otherwise, game_while: true) do |round|
          rounds = 0
          loop do
            undo = @builder.undo_mark
            saved = @scopes.map(&:dup)
            test = nil
            @number_taken_as_true = false
            # A jump in the test: `break` ends the loop, and `next` asks the test again.
            jumped = round.call { test = test_of(node.predicate) }
            number_taken_as_true = @number_taken_as_true && bare_name?(node.predicate)
            if jumped
              refuse_endless_build_loop!(node, rounds += 1)
              next if jumped == :next

              break
            end
            if test.is_a?(DSL::Condition)
              @builder.undo_to(undo)
              @scopes.each_with_index { |scope, at| scope.replace(saved[at]) }
              return played_while(node, stops_when)
            end
            break unless stops_when ? !test : test

            make_played_where_nil_ends_it!
            refuse_endless_build_loop!(node, rounds += 1)
            refuse_bare_number_loop!(node) if number_taken_as_true && !ends_loop?(node.statements)
            # Past the most rounds written out the rounds walked are taken back and the loop is the
            # game's, as a counted walk's is.
            if most && rounds > most
              # Inside another loop, a `while` can go round this far again for every round of the
              # one around it, and whiles inside one another take minutes. With what this reading
              # has found, the next one may see at once that the game runs the test.
              if @loops.size > 1
                walk_late_if_calls_unwalked_routine(calls_before)
                read_again_if_found_new!
              end
              raise PlayedJump, @loops.last
            end
            break if round_of_statements(round, node.statements) == :break
          end
        end
      end

      # Does +node+, or anything inside it, `break`, `next` or `return`?
      def jumps_in?(node)
        return false if node.nil?

        [Prism::BreakNode, Prism::NextNode, Prism::ReturnNode].any? { |kind| node.is_a?(kind) } ||
          node.compact_child_nodes.any? { |child| jumps_in?(child) }
      end

      def round_of_statements(round, statements) = round.call { statements && statement(statements) }

      # A `while` the game runs: its test worked out again on every round, before the body.
      def played_while(node, stops_when)
        promote_written!(node, node)
        scope = @scopes.last
        before = scope.keys
        answer = Answer.new(refusal: "`break` with a value out of a `#{stops_when ? 'until' : 'while'}` the game runs")
        answer.nil_mark = @builder.statement_mark
        in_played_loop_frame(answer) do
          mark = @builder.statement_mark
          answer.in_test = true
          test = test_of(node.predicate)
          answer.in_test = false
          statements = @builder.take_statements_since(mark)
          known = known_by(test)
          # A test Ruby answers, as of `while true`, holds no counter to anything.
          counter = (@builder.while_counter(test) if test.respond_to?(:node) && counts_up_at_end?(node, stops_when) && statements.empty?)
          played_stop(test, stops_when).open_repeat(MOST_PASSES, test_statements: statements)
          begin
            begin
              # Asked on every round, so what it says holds at the top of each.
              note_on_side((stops_when ? known.failed : known.held).reject { |asked| written_since?(asked) })
              with_counter(counter) { node.statements && statement(node.statements) }
            rescue Stopped
              nil
            end
          ensure
            @builder.close_repeat
          end
        end
        unset_made_since(scope, before)
        played_loop_answer(node, answer)
      end

      # Is +node+ a `while` whose last line is `name += ...`, so its test may hold a counter
      # (CountedWhiles)? Asked of the source, so a loop that cannot be one is built once.
      private def counts_up_at_end?(node, stops_when)
        last = node.statements&.body&.last
        !stops_when && (last.is_a?(Prism::LocalVariableOperatorWriteNode) || last.is_a?(Prism::InstanceVariableOperatorWriteNode)) &&
          last.binary_operator == :+
      end

      private def with_counter(counter, &body)
        counter ? @builder.counting_while(counter, &body) : yield
      end

      # The test a loop the game runs stops on: +test+ itself for `until`, its opposite for `while`.
      def played_stop(test, stops_when)
        test = DSL::Condition.new(@builder, IR::Build.int(test ? 1 : 0)) unless test.is_a?(DSL::Condition)
        stops_when ? test : !test
      end

      # The locals a loop the game runs made are Ruby's nil after it, where it never went round:
      # all but those +kept+.
      def unset_made_since(scope, before, kept: [])
        (scope.keys - before - kept).each do |name|
          scope[name] = Walk::Slot.new(value: unset_variable(scope[name].value), depth: @played_depth)
        end
      end

      # `loop do ... end`: round after round until a `break`. One that no line can leave
      # (#can_be_left?) is the game's after its first round: that round is taken back, as before a
      # jump under a played test, and only shows the build what a later round can read, as a Hash
      # a lower line makes. Gone round to its end while building, such a loop never ends.
      #
      # ### A `break` that only a later reading can answer
      #
      # An Array given its first object keeps its size of nought for the rest of that reading, so a
      # `break` on the size never comes. So after many rounds, a reading that has found something
      # for the next one is given up. A loop that calls a routine no line has walked yet, which may
      # be what changes the size, has its own routine or game loop walked after the others first. A
      # loop whose round moved nothing the build can count in, neither a local nor a Hash of the
      # walk's own, can never end while building, and is the game's. These are asked again after
      # twice as many rounds, and so on.
      def loop_forever(node, block)
        leavable = can_be_left?(block)
        played = -> { played_forever(node, block) }
        check_after = MOST_ROUNDS_WRITTEN_OUT
        calls_before = @builder.routine_calls.size
        known_loop(played, forever: true) do |round|
          rounds = 0
          locals = hash_changes = nil
          loop do
            make_played_where_nil_ends_it!
            refuse_endless_build_loop!(node, rounds += 1)
            locals, hash_changes = local_values, @builder.walk_made_hash_changes if rounds == check_after
            if rounds > check_after
              walk_late_if_calls_unwalked_routine(calls_before)
              read_again_if_found_new!
              raise PlayedJump, @loops.last if unchanged_locals?(locals) && @builder.walk_made_hash_changes == hash_changes

              check_after *= 2
            end
            break if round.call { in_scope(block_locals(block, [])) { block.body && statement(block.body) } } == :break

            raise PlayedJump, @loops.last unless leavable
          end
        end
      end

      private def read_again_if_found_new!
        raise ReadAgain.new(@builder) if @places.found_new?
      end

      # Where a call made since there were +count+ calls runs a routine that no walk has reached,
      # has the routine the walk is in, or the game loop, walked after the others from the next
      # reading on.
      private def walk_late_if_calls_unwalked_routine(count)
        return unless @builder.calls_unwalked_routine_since?(count)

        routine = @builder.recording_routine_name&.to_s&.delete_prefix("_scene_")&.to_sym || Places::GAME_LOOP_ROUTINE
        @places.note_late_routine(routine) unless @places.late_routine?(routine)
      end

      private def local_values = @scopes.flat_map { |scope| scope.values.map(&:value) }

      # Does each local hold what it held, +before+? Two numbers the game works out count as the
      # same, since no test on them is answered while building. A Hash of the walk's own changes in
      # place, so this says nothing of what is in it (#walk_made_hash_changes counts that). Nothing
      # else a local holds changes while building: an Array or an object the game changes is the
      # game's.
      private def unchanged_locals?(before)
        now = local_values
        now.size == before.size && now.zip(before).all? { |value, was| value.equal?(was) || (played?(value) && played?(was)) }
      end

      def played_forever(node, block)
        promote_written!(node, block)
        DSL::Condition.new(@builder, IR::Build.int(0)).open_repeat(MOST_PASSES)
        answer = Answer.new
        answer.forever = true
        taken = @exit&.taken
        begin
          in_played_loop(answer, runs_once: true) { in_scope(block_locals(block, [])) { block.body && statement(block.body) } }
        ensure
          @builder.close_repeat
        end
        return ENDS_BY_LEAVING if !answer.plain && answer.variable.nil? && @exit && @exit.taken != taken

        played_loop_answer(node, answer)
      end

      # The known loop being gone round is the game's in this build where the build found a read of
      # an Array to give nil that it took as a number: that nil may be what ends the loop. The next
      # build knows it, so this one only goes on to find the others.
      def make_played_where_nil_ends_it!
        raise PlayedJump, @loops.last if @builder.nil_answers_found?
      end

      # Refuses a `while` on one name holding a number, with nothing in its body to leave it: Ruby
      # takes every number as true, 0 too, so it goes round for ever. Said at once, since walking
      # its rounds is only a build that never ends (a loop with a `break` is walked, as every known
      # loop is, up to MOST_BUILD_ROUNDS).
      def refuse_bare_number_loop!(node)
        raise Refused.at(place(node), "A loop on a number with no comparison",
                         why: "This loop's test is a number that the game keeps, with no comparison. In Ruby, every number is true, 0 too. So a `while` on it never stops.",
                         fix: "To fix this, compare the number. For a number that is not 0, write `n != 0` or `n > 0`.")
      end

      # Can the `loop do` given +block+ be left? By a line written in it (#ends_loop?), by the
      # block its method was given, which can `break`, or by a StopIteration that a method it calls
      # raises, which `loop` takes as its end. Nothing else a game builds leaves it: a `raise`
      # elsewhere stops the game, and `rescue` and `catch` are refused.
      def can_be_left?(block)
        block_given_to_method?(@own_block) || ends_loop?(block.body) || GameFiles.stop_iteration_named?(@found.file)
      end

      # Whether a `break`, `return`, `yield` or `raise` written in +node+ can end the loop +node+ is
      # the body of. A `break` in a loop or a block inside ends that one, so it counts only where
      # +breaks+, and a `return` in a lambda ends the lambda.
      def ends_loop?(node, breaks: true, returns: true)
        case node
        when nil then return false
        when Prism::BreakNode then return true if breaks
        when Prism::ReturnNode then return true if returns
        when Prism::YieldNode then return true
        when Prism::CallNode
          return true if node.receiver.nil? && %i[raise fail throw exit abort].include?(node.name)
        when Prism::WhileNode, Prism::UntilNode, Prism::ForNode, Prism::BlockNode then breaks = false
        when Prism::LambdaNode then breaks = returns = false
        end

        node.compact_child_nodes.any? { |child| ends_loop?(child, breaks: breaks, returns: returns) }
      end

      # A test that is one name and nothing more: `while left`.
      def bare_name?(predicate)
        predicate.is_a?(Prism::LocalVariableReadNode) || predicate.is_a?(Prism::InstanceVariableReadNode) ||
          (predicate.is_a?(Prism::CallNode) && predicate.receiver.nil? && predicate.arguments.nil? && predicate.block.nil?)
      end

      # Refuses a loop gone round +rounds+ times while building, that no Ruby would leave.
      def refuse_endless_build_loop!(node, rounds)
        return unless rounds > MOST_BUILD_ROUNDS

        raise Refused.at(place(node), "A loop that never stops", why: "This loop went round a million times while the game was built.",
                                                                  fix: "To fix this, compare a number in its test: write `n != 0` or `n > 0`.")
      end

      # --- counted walks ---

      # A call given a block: a counted walk, or `loop`.
      def call_with_block(node)
        return @builder.array_pools.while_walking { call_with_block_walked(node) } if node.receiver

        call_with_block_walked(node)
      end

      # The call at +node+, given a block, with the walk it opens counted
      # (ArrayPools#while_walking).
      def call_with_block_walked(node)
        return once(node) if once_call?(node)
        return walk_with_index(node) if with_index_call?(node)
        return walk_of_step(node) if step_walk_call?(node)
        return loop_forever(node, node.block) if node.name == :loop && node.receiver.nil? && core_method?(@self, :loop, Kernel)

        iterate(node, node.receiver ? taken(receiver_value(node, node.name)) : @self)
      end

      # Is +node+ `tap` given a block, on an object the game made, a number, a name or a text?
      def tap_of_object?(node, receiver)
        node.name == :tap && (receiver.is_a?(Kinds::Made) || receiver.is_a?(Numeric) || receiver.is_a?(DSL::Value) ||
          receiver.is_a?(Symbol) || receiver.is_a?(String)) && core_method?(receiver, :tap, Kernel)
      end

      # Is +node+ `then` (or `yield_self`) given a block, on a number, a text, an Array or an object
      # of the game's, which Kernel answers?
      def then_of_value?(node, receiver)
        %i[then yield_self].include?(node.name) && node.arguments.nil? && core_method?(receiver, node.name, Kernel)
      end

      # `value.then { |it| ... }` at +node+: the block walked once, handed the value, and what the
      # block gives is the answer.
      def then_of_value(node, value, block)
        given = own_block_at(block, node.name)
        run_block(node, given, [settled(value, node)])
      end

      # `object.tap { |it| ... }` at +node+, on an object the game made or a number: the block
      # walked once, handed the object, which is the answer, so what it changes shows through every
      # name.
      def tapped(node, object, block)
        refuse_not_built!(node, "`tap` given arguments") if node.arguments
        given = own_block_at(block, :tap)
        given.walk.walk_own_block(given, self, [object], node, wanted: false)
        object
      end

      # Is +node+ `each_with_index` with a block, on a part the game wrote that includes
      # Enumerable and has an `each` of its own?
      def each_with_index_of_part?(node, receiver)
        node.name == :each_with_index && node.arguments.nil? && receiver.is_a?(Enumerable) &&
          !own_method(receiver, :each_with_index) && !own_method(receiver, :each).nil?
      end

      # Is +name+ a method Enumerable gives +receiver+, a part the game wrote with an `each` of its
      # own, that the game did not write itself?
      def enumerable_of_part?(receiver, name)
        receiver.is_a?(Enumerable) && Enumerable.method_defined?(name) && name != :each &&
          !own_method(receiver, name) && own_method(receiver, :each) && method_of(receiver, name)&.owner.equal?(Enumerable)
      end

      # The items the `each` of +part+ yields, as an Array: its `each` walked once, handed a block
      # that collects what it yields. The methods of Enumerable are then asked of that Array.
      #
      # Ruby runs the method's block inside `each`, and stops `each` where the method is done
      # (`find`, `first`, `any?`). Collecting first gives the same answer only where `each` writes
      # nothing the game plays, so an `each` that records anything (a count, a field) is refused.
      def collect_part_items(node, part)
        mark = @builder.statement_mark
        collecting = own_block_at(node, :each).with(items: OwnBlocks::YieldedItems.new)
        catch(collecting.broken) { own_method_with_block(node, part, collecting, name: :each, given: [[], {}]) }
        # A line of the `each` that was refused (it yields as the game plays) already says why, and
        # what it left recorded is no write of the `each`'s own.
        if @builder.recorded_since?(mark) && !collecting.items.refused
          refuse_not_built!(node, "`#{node.name}` of a part whose `each` changes something as it runs,")
        end
        collecting.items.to_a
      end

      # `part.each_with_index { |item, at| ... }` at +node+: the part's own `each` walked with the
      # game's block, handed the count after each value.
      def each_with_index_of_part(node, receiver, block)
        given = own_block_at(block, :each_with_index).with(counter: OwnBlocks::Counter.new)
        catch(given.broken) { own_method_with_block(node, receiver, given, name: :each) }
        receiver
      end

      # The call at +node+, given a block, made on +receiver+, Taken.
      def iterate(node, receiver)
        block = node.block
        receiver = scene_or_game(node, receiver, node.name) if receiver.is_a?(DSL::Scene)
        return once(node) if node.receiver && once_on_builder?(node, receiver)
        return tapped(node, receiver, block) if tap_of_object?(node, receiver)
        return then_of_value(node, receiver, block) if then_of_value?(node, receiver)
        return verb_with_block(node, receiver, block) if block_verb?(receiver, node.name)
        return both_now_sides(node, receiver, block) if library_walk? && both_now_sides_asked?(node, receiver)
        if library_walk? && !receiver.equal?(@builder) && !walked_library_method_on?(node, receiver) && known_walk_receiver?(node, receiver)
          return known_with_block(node, receiver, block)
        end
        return image_with_block(node, receiver, block) if receiver.equal?(@builder) && node.name == :image && Calls.verb?(receiver, :image)
        return apply_verb_that_takes_no_block(node, receiver) if receiver.equal?(@builder) && BlockTakers::TAKING_NONE.include?(node.name)

        refuse_in_scene!(node) if receiver.equal?(@builder) && node.name == :in_scene && Calls.verb?(receiver, :in_scene)
        refuse_bend_in_game_code!(node) if receiver.is_a?(DSL::Background) && node.name == :scroll_each_row
        return made_method_with_block(node, settled(receiver, node), own_block_at(block, node.name)) if made_game_method?(settled(receiver, node), node.name)
        return each_with_index_of_part(node, settled(receiver, node), block) if each_with_index_of_part?(node, settled(receiver, node))
        return iterate(node, collect_part_items(node, settled(receiver, node))) if enumerable_of_part?(settled(receiver, node), node.name)
        if own_method(settled(receiver, node), node.name)
          given = own_block_at(block, node.name)
          return catch(given.broken) { own_method_with_block(node, settled(receiver, node), given) }
        end

        return pack_method_with_block(node, own_block_at(block, node.name)) if receiver.equal?(@builder) && game_pack_method?(node.name)
        handle_method = walked_handle_method(settled(receiver, node), node.name)
        return walked_handle_method_with_block(node, settled(receiver, node), handle_method) if handle_method

        arguments, keywords = arguments(node)
        receiver = receiver_or_stop(node, settled(receiver, node), node.name)
        @places.note_array_used(receiver) if receiver.instance_of?(Array)
        if %i[upto downto].include?(node.name) && Kinds.of(receiver) == :number
          arguments = arguments.map { |given| or_stop(given, "#{place(node)}: comparison of Integer with nil failed (ArgumentError)") }
        end
        # `fetch` of an Array tests its own place for nil (#fetch_with_block).
        refuse_not_built!(node, "`#{node.name}` given a value that may be nil") if !array_fetch?(node, receiver, arguments) && arguments.any? { |given| or_nil?(given) }
        if receiver.equal?(Array) && node.name == :new
          return make_array_with_block(node, block, arguments, keywords)
        end
        return struct_each_pair(node, receiver, block) if struct_walk?(receiver, node.name, arguments, keywords) && node.name == :each_pair
        receiver = struct_members_as_array(node, receiver) if struct_walk?(receiver, node.name, arguments, keywords)
        return walk_of_choices(node, receiver, arguments, keywords) if holds_choice?(receiver)

        receiver = room_of_made(receiver) if receiver.is_a?(Walk::PlayedArray) && made_array?(receiver)
        return map_walk(node, receiver, block) if map_walk?(node, receiver, arguments, keywords)
        return walk_written_out(node, receiver, arguments) if written_out_walk?(receiver, node.name, arguments, keywords, block: true)
        return slices_walk(node, receiver, arguments, block) if node.name == :each_slice && (receiver.instance_of?(Array) || receiver.instance_of?(ArrayRoom))
        return drawn_walk(node, receiver, node.name, block) if receiver.is_a?(DrawnArray)
        return reorder_with_block(node, receiver, node.name, block) if arguments.empty? && keywords.empty? && reorder_with_block?(receiver, node.name)
        return flat_map_of_room(node, receiver, block) if receiver.is_a?(ArrayRoom) && node.name == :flat_map && arguments.empty?
        return map_of_room(node, receiver, block) if map_of_room?(receiver, node.name, arguments)

        return fetch_with_block(node, receiver, arguments) if keywords.empty? && array_fetch?(node, receiver, arguments)

        if receiver.is_a?(ArrayRoom)
          refuse_array_call!(node, node.name, receiver) unless COUNTED.fetch(Array).include?(node.name) && arguments.empty?
          return walk_array(node, receiver, node.name, block)
        end
        receiver, name = bytes_walk_of(receiver, node.name, arguments)
        arguments = step_arguments(node, receiver, arguments, keywords) if name == :step
        walked = counted_walk(node, name, receiver, arguments)
        return hash_fetch_with_block(node, receiver, arguments, block) if hash_fetch_with_block?(node, receiver, arguments)
        return hash_block_walk(node, receiver, block) if walked.nil? && hash_block_walk?(node, receiver, arguments, keywords)
        refuse_block_on_hash!(node) if walked.nil? && receiver.instance_of?(Hash)
        return played_range_map(node, receiver, block) if walked.nil? && receiver.is_a?(Walk::PlayedRange) && node.name == :map
        refuse_block_on_played_range!(node, receiver) if walked.nil? && receiver.is_a?(Walk::PlayedRange)
        if walked.nil? && answered_while_building?(receiver, node.name)
          return answered_while_building(node, receiver, block, arguments)
        end
        return uniq_walk(node, receiver, block) if walked.nil? && uniq_walk?(node, receiver, arguments, keywords)

        refuse_verb_of_game!(node, receiver) unless walked
        refuse_not_built!(node, "A block given to `#{node.name}`") unless walked

        known_or_counted(node, block, walked, receiver)
      end

      # Is +node+ `uniq` with a block, on an Array setup made that the game does not change? One of
      # plain values is answered before this (#answered_while_building?), and one of objects here.
      def uniq_walk?(node, receiver, arguments, keywords)
        node.name == :uniq && arguments.empty? && keywords.empty? && receiver.instance_of?(Array) &&
          changing_array_room(receiver, node).nil?
      end

      # `items.uniq { |item| ... }` at +node+: the block walked once for each item, and a new Array
      # of the first item that gave each key. The keys are compared as the game is built, so each
      # must be made of numbers, words and names, and the block can record nothing.
      def uniq_walk(node, receiver, block)
        jump = block.body && leaving_jump(block.body)
        refuse_not_built!(jump, "`#{jump.slice.split.first}` out of the block of `uniq`") if jump
        mark = @builder.statement_mark
        waits = @builder.walk_mark
        firsts = {}
        receiver.size.times do |at|
          given = walked_item(node, receiver, at)
          key = in_written_out_round(block_locals(block, [given])) { block.body && value(block.body) }
          unless CoreEffects.words?(key) && !@builder.recorded_since?(mark)
            refuse_wait_in_answered_block!(node, waits)
            refuse_not_built!(node, "`uniq` given a block that gives a value the game works out, or an object,")
          end
          firsts[key] = taken(given) unless firsts.key?(key)
        end
        make_array(node, firsts.values)
      end
      # The methods that pick, order or fold what an Array holds by a block, and change nothing.
      ANSWERED_WHILE_BUILDING = %i[select filter find_all reject sort_by min_by max_by minmax_by group_by partition find
                                   detect find_index index rindex filter_map inject reduce any? all?
                                   none? one? take_while drop_while sort min max minmax uniq count tally_by
                                   chunk_while slice_when].freeze

      # Is +name+ of +receiver+, an Array or a Range written with plain values only (numbers, words,
      # names, flags, and Arrays of those), a question Ruby can answer while the game is built,
      # given a block?
      def answered_while_building?(receiver, name)
        return false unless ANSWERED_WHILE_BUILDING.include?(name)

        receiver.instance_of?(Range) ? [receiver.begin, receiver.end].all?(Integer) : plain_items?(receiver)
      end

      # Is +value+ an Array holding plain values only, as deep as it goes?
      def plain_items?(value)
        return value.instance_of?(Array) && value.all? { |item| plain_items?(item) } if value.instance_of?(Array)

        [Integer, Float, String, Symbol, TrueClass, FalseClass, NilClass].any? { |kind| value.instance_of?(kind) }
      end

      # +name+ of +receiver+ (#answered_while_building?) at +node+, given the game's block, answered
      # by Ruby once while the game is built. The block is walked for each item Ruby asks it about.
      # It may use nothing the game works out and record nothing, since Ruby cannot ask the console.
      def answered_while_building(node, receiver, block, arguments)
        mark = @builder.statement_mark
        waits = @builder.walk_mark
        asking = WalkedBlock.new do |*given|
          answer = in_written_out_round(block_locals(block, given)) { block.body ? value(block.body) : nil }
          if played?(answer) || @builder.recorded_since?(mark)
            refuse_wait_in_answered_block!(node, waits)
            refuse_not_built!(node, "`#{node.name}` given a block that uses something the game works out,")
          end
          answer
        end
        made = Calls.apply(receiver, node.name, arguments, {}, &asking)
        made.instance_of?(Array) ? make_array(node, made) : made
      end

      # Refuses a wait for a frame since +mark+ (PerFrameVerbs#walk_mark) in the block of the call
      # at +node+, whose answer is worked out while the game is built.
      def refuse_wait_in_answered_block!(node, mark)
        return unless @builder.waited_since?(mark)

        raise Refused.at(place(node), "A wait for the next frame in the block of `#{node.name}`",
                         why: "VBlank works out the answer of this `#{node.name}` when it builds the game, so its block cannot wait.",
                         fix: "To fix this, take the wait out of the block. To wait once for each item, write an `each` " \
                              "with the wait in it, before or after this line.")
      end

      # `(0...n).map { |i| ... }` of a Range that ends at a number the game works out: the Array of
      # what the block gave, made by a loop the game runs as `Array.new(n) { ... }` is, so its room
      # is what that Array's would be.
      def played_range_map(node, range, block)
        jump = block.body && leaving_jump(block.body)
        refuse_not_built!(jump, "`#{jump.slice.split.first}` out of the block of `map`") if jump
        rounds = played_range_walk(node, range)
        room = room_as_played(array_record(node, nil, ArraySettings::NONE), [])
        fill_by_rounds(node, block, rounds, room)
        taken(room)
      end

      # A block given to a Range that ends at a number the game works out, other than
      # `each` or `step`: the game counts through such a Range as it plays and makes no Array.
      def refuse_block_on_played_range!(node, _range)
        raise Refused.at(place(node), "A block given to `#{node.name}` of a Range that ends at a number the game works out",
                         why: "The game counts through such a Range as it plays, so it can go round with `each` or `step` only.",
                         fix: "To fix this, write `(0...n).each do |i|` and do the work in the loop.")
      end

      # The calls that walk their block once for each item of an Array or a Range written out, and
      # give what the blocks gave: `map` an Array of them, `flat_map` an Array of what each block
      # gave, and `to_h` a Hash of the `[key, item]` pairs.
      MAP_WALKS = %i[map flat_map to_h group_by].freeze

      # Is +node+ `map`, `flat_map` or `to_h` with a block, on an Array or a Range that setup made
      # and the game does not change?
      def map_walk?(node, receiver, arguments, keywords)
        MAP_WALKS.include?(node.name) && node.block.is_a?(Prism::BlockNode) && arguments.empty? && keywords.empty? &&
          (receiver.instance_of?(Array) || (receiver.instance_of?(Range) && receiver.begin.is_a?(Integer) && receiver.end.is_a?(Integer)))
      end

      # `items.map { |item| ... }` at +node+: the block walked once for each item, as
      # `each` walks it, and the Array of what it gave, made as `Array.new(count) { ... }` makes
      # one. Each item is a new object, so text the block builds is allowed. `flat_map` joins the
      # Arrays the blocks gave and `to_h` makes a Hash of the pairs.
      def map_walk(node, receiver, block)
        # A `map` whose Array nothing reads is `each`: no Array is made, and a line in it that
        # declares a sprite is written out as in any walk.
        return known_or_counted(node, block, counted_walk(node, :each, receiver, []), receiver) if node.name == :map && unused?(node)

        jump = block.body && leaving_jump(block.body)
        refuse_not_built!(jump, "`#{jump.slice.split.first}` out of the block of `#{node.name}`") if jump && !jump.is_a?(Prism::NextNode)
        return group_walk(node, receiver, block) if node.name == :group_by
        return map_walk_leaving_by_next(node, receiver, block) if jump

        count = receiver.size
        if node.name == :map && count > MOST_ROUNDS_WRITTEN_OUT
          worked = map_worked_out(node, receiver, block) if @builder.walking_unpacking_routine?
          return worked || map_by_loop_keeping_sprites(node, receiver, block)
        end

        mark = @builder.statement_mark
        items = Array.new(count) do |at|
          given = receiver.instance_of?(Range) ? receiver.begin + at : walked_item(node, receiver, at)
          item = in_written_out_round(block_locals(block, [given])) { block.body && value(block.body) }
          refuse_array_item!(node, item, distinct: true, making: "`#{node.name}`") if node.name == :map
          taken(item)
        end
        # A table made by `to_h` or `flat_map` is read while building, so rounds that record nothing
        # cost the console nothing however many there are. The Array `map` gives is read in play.
        too_long = count > MOST_ROUNDS_WRITTEN_OUT && @builder.recorded_since?(mark)
        refuse_not_built!(node, "`#{node.name}` of more than #{MOST_ROUNDS_WRITTEN_OUT} items") if too_long
        case node.name
        when :flat_map then make_array(node, joined_items(node, items))
        when :to_h then hash_of_pairs(node, items)
        else make_array(node, items)
        end
      end

      # A long `map` whose Array is used is a loop the game runs, which shows words that are the
      # same for every item, and cannot show a set of sprites an item.
      def map_by_loop_keeping_sprites(node, receiver, block)
        signal = signal_taken_back(PlayedSprite, PlayedColorMix) do
          return @builder.catching_write_out_signals { map_by_loop(node, receiver, block) }
        end
        return map_by_loop(node, receiver, block) if signal.is_a?(PlayedColorMix)

        raise Refused.at(place(node), "A `map` of more than #{MOST_ROUNDS_WRITTEN_OUT} items that draws a sprite, or words " \
                                      "that change by the item, and whose Array is used",
                         why: "The game makes such an Array in a loop, and one set of sprites cannot show each item.",
                         fix: "To fix this, draw in an `each`, and make the Array with a `map` of its own.")
      end

      # #map_walk of a block that gives its answer with `next` (`next 0 if item.nil?`): each item's block
      # is run as an own block, which `next` leaves with its value, as Ruby's block does. Only
      # for as many items as are written out.
      def map_walk_leaving_by_next(node, receiver, block)
        count = receiver.size
        refuse_not_built!(node, "`#{node.name}` of more than #{MOST_ROUNDS_WRITTEN_OUT} items") if count > MOST_ROUNDS_WRITTEN_OUT
        mark = @builder.statement_mark
        waits = @builder.walk_mark
        items = Array.new(count) do |at|
          given = receiver.instance_of?(Range) ? receiver.begin + at : walked_item(node, receiver, at)
          item = @builder.writing_out_round { run_block(node, own_block_at(block, node.name), [given]) }
          refuse_array_item!(node, item, distinct: true, making: "`#{node.name}`") if node.name == :map
          taken(item)
        end
        if @builder.recorded_since?(mark)
          refuse_wait_in_answered_block!(node, waits)
          refuse_not_built!(node, "`#{node.name}` given a block that uses something the game works out,")
        end
        case node.name
        when :flat_map then make_array(node, joined_items(node, items))
        when :to_h then hash_of_pairs(node, items)
        else make_array(node, items)
        end
      end

      # `items.map { |item| ... }` of more items than are written out, in an unpacking routine: the
      # block walked once for each item all the same, since the routine runs once and a block that
      # records nothing costs the console nothing however many items it walks. Nil, with the walk
      # taken back, where the block records something or cannot be walked.
      def map_worked_out(node, receiver, block)
        undo = @builder.undo_mark
        recorded = @builder.statement_mark
        items = Array.new(receiver.size) do |at|
          given = receiver.instance_of?(Range) ? receiver.begin + at : walked_item(node, receiver, at)
          item = in_written_out_round(block_locals(block, [given])) { block.body && value(block.body) }
          refuse_array_item!(node, item, distinct: true, making: "`map`")
          taken(item)
        end
        return make_array(node, items) unless @builder.recorded_since?(recorded)

        @builder.undo_to(undo)
        nil
      rescue Refused
        @builder.undo_to(undo)
        nil
      end

      # `items.map { |item| ... }` of more items than are written out: the Array of what the block
      # gave, made by a loop the game runs as `Array.new(count) { ... }` is, each round handed the
      # item read from the items the build knows.
      def map_by_loop(node, receiver, block)
        rounds = counted_walk(node, :each, receiver, [])
        room = room_as_played(array_record(node, nil, ArraySettings::NONE), [])
        fill_by_rounds(node, block, rounds, room)
        taken(room)
      end

      # `items.group_by { |item| ... }` at +node+: the block walked once for each item, and the Hash
      # of the items by what the block gave, the keys in the order each first came. What the block
      # gives is a key the build works out, as the Hash `to_h` makes is. It records nothing, so
      # there is no cost to the game in however many items it walks.
      def group_walk(node, receiver, block)
        mark = @builder.statement_mark
        waits = @builder.walk_mark
        groups = {}
        receiver.size.times do |at|
          given = receiver.instance_of?(Range) ? receiver.begin + at : walked_item(node, receiver, at)
          key = in_written_out_round(block_locals(block, [given])) { block.body && value(block.body) }
          if played?(key) || @builder.recorded_since?(mark)
            refuse_wait_in_answered_block!(node, waits)
            refuse_not_built!(node, "`group_by` given a block that gives a value the game works out")
          end
          (groups[key] ||= []) << taken(given)
        end
        groups.transform_values! { |items| make_array(node, items) }.tap { |made| @builder.note_hash_made_in_walk(made) }
      end

      # The items of the Arrays that the blocks of `flat_map` gave, joined. An Array written out
      # with a value the game works out is a PlayedArray, whose items are each Taken as they were.
      def joined_items(node, arrays)
        arrays.flat_map do |each|
          each = each.items if each.is_a?(Walk::PlayedArray)
          refuse_flat_map_block!(node, "that gives an Array the game makes as it plays") if each.respond_to?(:capacity)
          refuse_not_built!(node, "`flat_map` given a block that gives something other than an Array") unless each.instance_of?(Array)
          refuse_not_built!(node, "`flat_map` given a block that gives a value the game works out") if each.any? { |item| played?(item) }
          each
        end
      end

      # The Hash that the pairs the blocks of `to_h` gave make, each `[key, item]` written out.
      def hash_of_pairs(node, pairs)
        pairs.to_h do |pair|
          pair = pair.items if pair.is_a?(Walk::PlayedArray)
          # A slot's field handle reads the slot whenever it is read, so it is kept as it is and
          # never as a copy of what the slot held when the Hash was made.
          pair = pair.map { |item| item.is_a?(Order::Taken) && item.value.is_a?(DSL::FieldRef) ? item.value : item }
          refuse_not_built!(node, "`to_h` given a block that gives something other than a pair") unless pair.instance_of?(Array) && pair.size == 2
          worked_out = pair.any? { |item| played?(item) && !item.is_a?(DSL::FieldRef) }
          refuse_not_built!(node, "`to_h` given a block that gives a value the game works out") if worked_out
          pair
        end.tap { |made| @builder.note_hash_made_in_walk(made) }
      end

      # Is +node+ `hash.fetch(key) { ... }` of a Hash setup made, asked for a key that is known?
      def hash_fetch_with_block?(node, receiver, arguments)
        node.name == :fetch && receiver.instance_of?(Hash) && arguments.one? && known_key?(arguments.first)
      end

      # `hash.fetch(key) { |key| ... }` at +node+: the item at +key+, or what the block gives where
      # the Hash has none, which the block is walked for only then, as Ruby runs it only then.
      def hash_fetch_with_block(node, hash, arguments, block)
        key = arguments.first
        note_hash_read(node, hash, Places::ItemName.new(key: key))
        hash_fetch(node, hash, key, []) do
          in_scope(block_locals(block, [key])) { block.body ? value(block.body) : nil }
        end
      end

      # `image` written where the game plays, given its art as a block. An image is made once, while
      # the game builds, wherever it is written, so the block runs now: its art is a String the
      # build works out, and it must record nothing for the game to play.
      def image_with_block(node, receiver, block)
        arguments, keywords = arguments(node)
        refuse_picked_image_name!(node, arguments.first)
        art = nil
        art_block = WalkedBlock.new do
          mark = @builder.statement_mark
          art = in_scope(block_locals(block, [])) { block.body ? value(block.body) : nil }
          refuse_art_played!(node) if @builder.recorded_since?(mark) || !art.is_a?(String)
          art
        end
        @builder.noting_verb_error { Calls.apply(receiver, :image, arguments, keywords, &art_block) }
      end

      # An image with a block is made as the walk meets it, so a name the game picks is refused
      # here. A name made from the round of a long loop is not picked once the loop is written out.
      private def refuse_picked_image_name!(node, name)
        return unless name.is_a?(Kinds::State)

        @builder.signal_loop_write_out
        raise PickedNames.unknown_name_refusal(place(node), :image, at: 0, in_loop: @builder.recording_in_repeat?)
      end

      def refuse_art_played!(node)
        raise Refused.at(place(node), "An `image` whose art the game works out as it plays",
                         why: "An image is made one time, when the game is built, so its art cannot depend on what the game does as it plays.",
                         fix: "To fix this, write the art as text the block gives, such as a String of rows. Use `blit` to draw it where the game needs it.")
      end

      # A verb that takes no block (BlockTakers::TAKING_NONE), given one at +node+: the verb's own
      # error says so.
      def apply_verb_that_takes_no_block(node, receiver)
        arguments, keywords = arguments(node)
        @builder.noting_verb_error { Calls.apply(receiver, node.name, arguments, keywords) { nil } }
      end

      # A block given to a Hash's method that is not a walk (`transform_keys`, `map`): the game
      # keeps the Hash as it needs it, in a constant above the game verbs, which is plain Ruby, and
      # walks that.
      def refuse_block_on_hash!(node)
        raise Refused.at(place(node), "A block given to `#{node.name}` of a Hash",
                         why: "Game code walks a Hash with `each`, `each_key`, `each_value`, `each_with_index`, " \
                              "`map`, `sum`, `select` or `reject`. It reads the Hash with `[]` and `fetch`.",
                         fix: "To fix this, walk the Hash with one of those, or write the Hash the way the code " \
                              "needs it in a constant above the game verbs.")
      end

      # Is +node+ `items.each.with_index(n) { ... }`: `each` given no block, then walked with its
      # index counted from n?
      def with_index_call?(node)
        return false unless node.name == :with_index && node.receiver.respond_to?(:arguments)
        return slices_enumerator?(node.receiver) if node.receiver.arguments

        enumerator_of?(node.receiver, :each) || enumerator_of?(node.receiver, :each_byte) ||
          enumerator_of?(node.receiver, :each_char) || enumerator_of?(node.receiver, :each_key)
      end

      # Is +node+ `items.each_slice(n)`, given no block, so that `with_index` walks its slices?
      def slices_enumerator?(node)
        enumerator_of?(node, :each_slice) && node.arguments.arguments.one?
      end

      # The slices of +walked+, an Array the build knows, that `each_slice(n)` at +node+ cuts it
      # into, each as the Array Ruby hands the block. The last may be shorter, as in Ruby.
      def slices_of(node, walked)
        per = value(node.arguments.arguments.first)
        refuse_not_built!(node, "`each_slice` given #{per.inspect}") unless per.is_a?(Integer) && per.positive?
        unless walked.instance_of?(Array)
          refuse_not_built!(node, "`each_slice.with_index` on #{Kinds::Variable.class_words(walked)}")
        end

        walked.each_slice(per).map(&:freeze).freeze
      end

      # Is +node+ `range.step(n).each { ... }` or `from.step(to, by).each { ... }`: the walk
      # `step` makes, walked by `each`?
      def step_walk_call?(node) = node.name == :each && node.arguments.nil? && enumerator_of?(node.receiver, :step)

      # Is +node+ a call of +name+ on something, given no block, as a walk that hands one on is
      # written?
      def enumerator_of?(node, name)
        node.is_a?(Prism::CallNode) && node.name == name && node.receiver && node.block.nil? && !node.safe_navigation?
      end

      # `items.each.with_index(n) { |item, at| ... }` at +node+: `each_with_index`, its index
      # counted from n, as Ruby's Enumerator#with_index counts. +n+ is a whole number written in the
      # game, or none for 0.
      def walk_with_index(node)
        receiver = taken(receiver_value(node.receiver, :each))
        given, keywords = arguments(node)
        offset = given.first || 0
        unless keywords.empty? && given.size <= 1 && offset.is_a?(Integer)
          refuse_not_built!(node, "`with_index` given #{played?(offset) ? 'a number the game works out' : Kinds::Variable.class_words(offset)}")
        end

        # An index no name of the block reads is not counted from anything: a number worked out and
        # left unused is refused.
        names = parameter_names(node.block, taking_apart: true)
        offset = 0 unless names.size > 1 && names_taken_apart(names[1]).any? { |name| named_in?(node.block.body, name) }
        walked = receiver_or_stop(node, settled(receiver, node), :each)
        if %i[each_byte each_char].include?(node.receiver.name)
          unless walked.instance_of?(String)
            refuse_not_built!(node, "`#{node.receiver.name}` on #{Kinds::Variable.class_words(walked)}")
          end
          walked = (node.receiver.name == :each_byte ? walked.bytes : walked.chars).freeze
        end
        walked = slices_of(node.receiver, walked) if node.receiver.name == :each_slice
        if node.receiver.name == :each_key
          unless walked.instance_of?(Hash) && known_hash?(walked)
            refuse_not_built!(node, "`each_key` on #{Kinds::Variable.class_words(walked)}")
          end
          note_hash_read(node, walked)
          refuse_gained_keys!(node, walked, "`each_key`")
          walked = walked.keys.freeze
        end
        return walk_array(node, walked, :each_with_index, node.block, index_from: offset) if walked.is_a?(ArrayRoom)

        rounds = [Array, Range].any? { |kind| walked.instance_of?(kind) } && counted_walk(node, :each_with_index, walked, [])
        refuse_not_built!(node, "`#{node.receiver.name}.with_index` on #{Kinds::Variable.class_words(walked)}") unless rounds

        counted_from = rounds.with(values: lambda { |at|
          *walked_values, index = rounds.values.call(at)
          [*walked_values, index_from(node, index, offset)]
        })
        known_or_counted(node, node.block, counted_from, receiver)
      end

      # The index +at+ of a walk, counted from +offset+.
      def index_from(node, at, offset)
        return at if offset.zero?

        played?(at) ? apply(node, at, :+, [offset], {}) : at + offset
      end

      # `range.step(n).each { ... }` or `from.step(to, by).each { ... }` at +node+: the walk
      # `step` given the block. Its answer is the walk `step` made, an object of Ruby's the game
      # cannot keep, so only a line that never uses it is built.
      def walk_of_step(node)
        refuse_not_built!(node, "The answer of `each` on `step`") unless unused?(node)

        inner = node.receiver
        receiver = receiver_or_stop(inner, settled(taken(receiver_value(inner, :step)), inner), :step)
        given, keywords = arguments(inner)
        refuse_not_built!(inner, "`step` given a value that may be nil") if given.any? { |each_given| or_nil?(each_given) }
        given = step_arguments(inner, receiver, given, keywords)
        rounds = (receiver.instance_of?(Range) || receiver.is_a?(Integer)) && counted_walk(inner, :step, receiver, given)
        refuse_not_built!(inner, "`step` on #{Kinds::Variable.class_words(receiver)}, walked by `each`,") unless rounds

        known_or_counted(node, node.block, rounds, receiver)
        nil
      end

      def refuse_in_scene!(node)
        raise Refused.at(place(node), "`in_scene`, which is not a verb any more",
                         why: "A scene that has its own sprites, backgrounds or setup is a class.",
                         fix: "To fix this, write the scene as a class that inherits `VBlank::Scene`. Put the lines of the `in_scene` block in " \
                              "`initialize`, and the code that runs each frame in `update`. Then write `scene YourClass` in the game's block.")
      end

      # A bend's block is asked for every row of every frame, so the bend is declared one time and
      # is not a line the game plays. In code that runs each frame there is no place to keep it.
      def refuse_bend_in_game_code!(node)
        raise Refused.at(place(node), "`scroll_each_row` in code that runs as the game plays",
                         why: "A bend is declared one time. Its block is asked for each row as the screen is drawn, not when this line runs.",
                         fix: "To fix this, write it where the background is made: in the `initialize` of a scene " \
                              "class, or above `game_loop`. The block can read the numbers that the scene changes.")
      end

      # The verbs whose block runs where the verb is written, on some passes or some rounds: their
      # block is walked here, inside the walk's scopes, as a played branch's side is. `inside` runs
      # its block once, at once, drawing in an area of the screen: walked as a played side too,
      # which asks no more of the block than Ruby's single run does, but keeps a local it sets as a
      # variable. `layer` in per-frame code runs its block once, at once, as `inside` does: what it
      # declares is setup and is refused there, and a line the game plays in it is walked where it
      # is written. `menu` runs its block once, at once, handed the rows to add to; a row's own
      # block is walked as game code too (HANDLE_BLOCK_METHODS). `drawing_for_local_player` runs its
      # block once, at once, handed the player number. `func`, `once_a_frame` and `each_pass`
      # written in per-frame code (a scene's block) declare a routine of the game, built after the
      # block that wrote it: its block is walked as game code, in the scene's own screen size.
      BLOCK_VERBS = %i[every after repeat inside layer menu drawing_for_local_player func scene once_a_frame
                       each_pass draw_in_order].freeze

      # Is +name+ a `game_loop` written in per-frame code? That is a loop of its own, which the game
      # goes into and never leaves, as in setup. Where it is written is not asked here: a loop in a
      # routine that runs once a frame or from an interrupt (`once_a_frame`, `each_pass`, a timer's
      # `on_tick`), or in a `func` they call, is refused when the build ends
      # (Builder#refuse_nested_game_loop!), where the calls between routines are
      # known.
      def nested_game_loop?(name) = name == :game_loop

      # Does +name+ on +receiver+ declare a routine, walked after the block that wrote it?
      def routine_verb?(receiver, name) = receiver.equal?(@builder) && ROUTINE_VERBS.include?(name)

      ROUTINE_VERBS = %i[func scene once_a_frame each_pass draw_in_order].freeze

      # The methods of handles whose block runs where the method is written, under the method's own
      # tests.
      HANDLE_BLOCK_METHODS = Ractor.make_shareable({ DSL::List => %i[each each_with_index],
                                                     DSL::Pool => %i[count],
                                                     Effects::Packs::Menus::Items => %i[item],
                                                     DSL::Timer => %i[on_tick] })

      # Is +name+ on +receiver+ a verb that takes a block of per-frame code run where it is written?
      def block_verb?(receiver, name)
        receiver = receiver.value if receiver.is_a?(Order::Taken)
        return UnpackingHandles.block_method?(receiver, name) if UnpackingHandles.handle?(receiver)

        listed = if receiver.equal?(@builder)
                   BLOCK_VERBS.include?(name) || library_walk? || nested_game_loop?(name)
                 else
                   HANDLE_BLOCK_METHODS.any? { |kind, names| receiver.instance_of?(kind) && names.include?(name) }
                 end
        listed && Calls.verb?(receiver, name)
      end

      # Is the method +node+ calls on +receiver+ a module function of VBlank's own that is
      # walked as written (`Packing::GBA.emit_bios_block`)? Ruby never runs it: its tests on
      # what the game works out would all read as true. A method of an object is run by Ruby,
      # the block it is given walked, as the pool's are.
      def walked_library_method_on?(node, receiver)
        receiver = settled(receiver, node)
        return false unless receiver.is_a?(Module)

        method = method_of(receiver, node.name)
        !method.nil? && Calls.walked_library_method?(method)
      end

      # Is +receiver+, taken here for a call with a block in VBlank's own code, a real object with
      # nothing the game works out in the call's arguments? Ruby then walks it, calling the block
      # for each round.
      def known_walk_receiver?(node, receiver)
        receiver = settled(receiver, node)
        arguments, keywords = arguments(node)
        [receiver, *arguments, *keywords.values].none? { |given| unknown_to_ruby?(given) }
      end

      # Is +node+ DSL::Background's `emit_both_now_sides`, given a `now:` flag the game keeps as it
      # plays? It writes a cell once on each side of a test of the flag.
      def both_now_sides_asked?(node, receiver)
        return false unless node.name == :emit_both_now_sides && receiver.is_a?(DSL::Background)

        flag, = arguments(node).first
        played?(flag) && Kinds.of(flag) == :flag
      end

      # `emit_both_now_sides(flag) { |now| ... }` of a played flag: the block walked on the side
      # where the flag holds, handed true, and on the other, handed false, as a game's own `if`
      # around the two writes is.
      def both_now_sides(node, receiver, block)
        flag, = arguments(node).first
        played_branch(node, truth(flag), [block], wanted: false) do |holds|
          in_scope(block_locals(block, [holds])) { block.body && statement(block.body) }
        end
        receiver
      end

      # +receiver+'s method at +node+ given the block of VBlank's own code written there: Ruby's own method runs, and
      # calls a Proc that walks the block each round, in the walk's scopes.
      def known_with_block(node, receiver, block)
        receiver = settled(receiver, node)
        arguments, keywords = arguments(node)
        running = KnownBlock.new(next_tag: Object.new, break_tag: Object.new, loops: @loops.size, played_depth: @played_depth)
        ignored = BLOCK_VALUE_IGNORED.include?(node.name)
        inner = WalkedBlock.new { |*given| walk_known_block(block, given, running, ignored: ignored) }
        catch(running.break_tag) { Calls.apply(receiver, node.name, arguments, keywords, &inner) }
      end

      # The methods of Ruby that run a block for its effect and drop what each round answers.
      BLOCK_VALUE_IGNORED = %i[each each_with_index each_with_object times upto downto step reverse_each
                               each_char each_byte each_key each_value each_pair].freeze

      # What a block of VBlank's own code, run by Ruby's method on a known receiver, leaves by:
      # where a `next` throws to, where a `break` does, and how many loops of the game the walk was
      # in, which a jump inside is not to cross.
      KnownBlock = Data.define(:next_tag, :break_tag, :loops, :played_depth)

      # Walks +block+ for one round Ruby's method makes, handed +given+, and gives what the round
      # answers.
      def walk_known_block(block, given, running, ignored: false)
        outer = @known_block
        @known_block = running
        catch(running.next_tag) do
          in_written_out_round(block_locals(block, given)) do
            next unless block.body

            # A round whose answer Ruby drops is walked as a statement: a test that ends it has no
            # answer to keep in a variable.
            ignored ? statement(block.body) : value(block.body)
          end
        end
      ensure
        @known_block = outer
      end

      # `next` or `break` at +node+ in a block run by Ruby's own method (#known_with_block): it
      # leaves the round, or the call.
      def leave_known_block(node, word)
        if @played_depth > @known_block.played_depth
          refuse_not_built!(node, "`#{word}` under a test the game works out, in a block Ruby runs,")
        end
        given = node.arguments&.arguments&.first
        throw(word == :next ? @known_block.next_tag : @known_block.break_tag, given && value(given))
      end

      # A verb given a block of per-frame code: the block is walked when the verb runs it, with what
      # the verb hands it, the locals it may write made variables first.
      # The verbs whose block is built under the one name they are given.
      NAMED_BLOCK_VERBS = %i[each_pass entry func layer once_a_frame save_data scene].freeze

      private def refuse_picked_block_name!(node, receiver, arguments)
        return unless receiver.equal?(@builder) && NAMED_BLOCK_VERBS.include?(node.name)
        return unless arguments.any?(Kinds::State)

        raise Refused, "#{place(node)}: `#{node.name}` is given a name the game picks. Its block is built one time, under one " \
                       "name. To fix this, write the name in the program."
      end

      def verb_with_block(node, receiver, block)
        promote_written!(node, block)
        arguments, keywords = verb_arguments(node, receiver)
        arguments = arguments.map { |given| verb_argument(node, node.name, given) }
        keywords = keywords.transform_values { |given| verb_argument(node, node.name, given) }
        # A written-out Array of numbers is handed on as its numbers (Walk#verb_argument); one the
        # game changes is refused.
        refuse_not_built!(node, "An Array, handed to `#{node.name}`,") if [*arguments, *keywords.values].any?(ArrayRoom)
        if [*arguments, *keywords.values].any? { |given| or_nil?(given) }
          refuse_not_built!(node, "`#{node.name}` given a value that may be nil") unless stops_given_nil?(receiver, node.name, arguments, keywords)
          arguments = arguments.map { |given| given_or_stop(node, given, node.name) }
          keywords = keywords.transform_values { |given| given_or_stop(node, given, node.name) }
        end
        arguments = arguments.map { |given| number_for_verb(node, node.name, given) } unless library_walk?
        refuse_picked_block_name!(node, receiver, arguments)
        receiver = receiver_changed_by_method(node, receiver)
        inner = walked_block_for(node, receiver, block)
        # A block with no parameter beside take_turns: is `by:` (DrawOrder#draw_in_order), which the
        # walk's Proc cannot show by what it takes.
        if node.name == :draw_in_order && keywords[:take_turns] && keywords[:by].nil? && block.parameters.nil?
          keywords = keywords.merge(by: turn_number_walked_block(node, inner))
          inner = nil
        end
        build = ->(given, words) { verb_around_block(node, receiver, block, inner, given, words) }
        return build.call(arguments, keywords) unless takes_picked_value?(receiver, node.name, arguments, keywords)

        # A count or setting the game picks, such as `every(up ? 10 : 30)`: the line once for each.
        written = -> { written_value_call(node, receiver, node.name, arguments, keywords, &build) }
        return written.call unless receiver.equal?(@builder) && Builder::Text::TIMER_CONTAINERS.include?(node.name)

        @builder.tying_timer_builds(&written)
      end

      private def verb_around_block(node, receiver, block, inner, arguments, keywords)
        depth = @builder.container_depth
        begin
          @builder.noting_verb_error do
            naming_game_line(node, node.name, arguments + keywords.values) { Calls.apply(receiver, node.name, arguments, keywords, &inner) }
          end
        rescue StandardError
          # A block walked inside the verb stopped part way, in a branch or a routine the verb had
          # opened: the line walk that catches this takes the line back, and records into the place
          # the line began in.
          @builder.close_containers_to(depth)
          note_block_writes_played(node, block)
          raise
        end
      end

      # The block +block+ given to the call at +node+ on +receiver+, as a proc that walks it,
      # played, each time the method that runs it hands it values.
      def walked_block_for(node, receiver, block)
        walk = self
        # A menu row's block is run by `menu` after the block that adds the rows is done: the scopes
        # around it are those of the line that wrote it, which Prism's depths of its locals count.
        # A routine block (`func`, `once_a_frame`, `each_pass`) is walked after the block that wrote
        # it has ended, with the same scopes around it.
        holds_scopes = library_walk? || receiver.instance_of?(Effects::Packs::Menus::Items) ||
                       routine_verb?(receiver, node.name) || receiver.instance_of?(DSL::Timer)
        held = ScopesHeld.new(scopes: @scopes.dup, starts: @scope_starts.dup, depths: @scope_depths.dup) if holds_scopes
        opened = verb_blocks_open_in(node, receiver)
        builder = @builder
        WalkedBlock.new do |*given|
          builder.with_open_verb_blocks(opened) do
            walk.with_scopes_held(held) do
              walk.walk_block_played(block, given, repeat: node.name == :repeat && receiver.equal?(builder),
                                                   every: node.name == :every && receiver.equal?(builder),
                                                   read_where_used: node.name == :drawing_for_local_player,
                                                   answer: block_gives_answer?(node, receiver))
            end
          end
        end
      end

      # Does the verb at +node+ ask its block for an answer? `layer` takes the picture the block
      # gives, and a pool's `count` takes the test the block holds for each thing.
      def block_gives_answer?(node, receiver)
        return !unused?(node) if node.name == :layer
        return true if node.name == :draw_in_order && receiver.equal?(@builder)

        node.name == :count && receiver.is_a?(DSL::Pool)
      end

      # Notes each local of setup that +block+ writes as one the game changes, as walking the block
      # would have. A verb that refused what it was handed (a row's `showing:` given a number setup
      # left, not the number the game changes) never ran the block, and nothing else would show the
      # build that the number changes.
      def note_block_writes_played(node, block)
        local_writes(block).each do |depth, name|
          setup_variable(node, depth, name) unless pass_local?(depth)
        end
      rescue Refused
        nil
      end

      # The handle +receiver+, Taken, whose method at +node+ changes the handle itself
      # (`x.write_value`). Ruby reads the receiver before the arguments, and the method changes that
      # object: where an argument changed the handle first, the walk holds only a copy of what Ruby
      # read, which the method would change in its place.
      def receiver_changed_by_method(node, receiver)
        return receiver unless receiver.is_a?(Order::Taken)

        refuse_not_built!(node, "`#{node.name}` on a number its own arguments change") if receiver.copy || written_since?(receiver)
        receiver.value
      end

      public

      # The scopes a walk held where a block was written (Walk#in_scope's stacks).
      ScopesHeld = Data.define(:scopes, :starts, :depths)

      # Runs the block with the scopes of +held+ (a ScopesHeld) in place of the walk's own, or as it
      # is where +held+ is nil.
      def with_scopes_held(held)
        return yield if held.nil?

        scopes, starts, depths = @scopes, @scope_starts, @scope_depths
        @scopes, @scope_starts, @scope_depths = held.scopes.dup, held.starts.dup, held.depths.dup
        yield
      ensure
        @scopes, @scope_starts, @scope_depths = scopes, starts, depths if held
      end

      # Walks +block+ given +given+, as code the game runs on some passes or rounds alone.
      def walk_block_played(block, given, repeat: false, every: false, read_where_used: false, answer: false)
        body = block.body
        nexts = body && jump_of_block?(body, Prism::NextNode)
        breaks = body && jump_of_block?(body, Prism::BreakNode)
        in_played_loop_or_branch(repeat_block: repeat && breaks && !nexts) do
          in_scope(block_locals(block, given, read_where_used: read_where_used)) do
            if nexts || (every && breaks)
              in_one_round_loop(repeat_leaves: repeat && breaks, break_ends_round: every) { statement(body) }
            else
              body && (answer ? value(body) : statement(body))
            end
          end
        end
      end

      private

      # Does +node+ hold a jump of +kind+ (`next` or `break`) that leaves the block it is the body
      # of: not one of a block, a loop or a method inside it, which each have a jump of their own?
      def jump_of_block?(node, kind)
        return true if node.is_a?(kind)
        return false if node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) || node.is_a?(Prism::DefNode)
        return false if node.is_a?(Prism::WhileNode) || node.is_a?(Prism::UntilNode) || node.is_a?(Prism::ForNode)

        node.compact_child_nodes.any? { |child| jump_of_block?(child, kind) }
      end

      # Runs +body+ in a loop of one round that the game runs, which a `next` of the verb's block
      # jumps out of: the block's code ends there, and the game goes on after the verb's block.
      def in_one_round_loop(repeat_leaves: false, break_ends_round: false, &body)
        answer = Answer.new(refusal: NO_LOOP_VALUE)
        answer.block_round = true
        answer.break_ends_round = break_ends_round
        if repeat_leaves
          # A `break` here leaves the repeat the round is in, which the round's own break cannot
          # reach: it sets this flag, and the repeat is left once the round has ended.
          answer.break_flag = @builder.hidden_variable(:copy)
          answer.break_flag.write_value(0)
        end
        @builder.repeat(1) do
          @builder.note_leaving_block
          in_played_loop(answer, runs_once: true, &body)
        end
        return unless repeat_leaves

        (answer.break_flag > 0).open_branch # rubocop:disable Style/NumericPredicate -- the game's test
        @builder.record_loop_jump(:break)
        @builder.close_branch
      end

      # A played region that is no loop of Ruby's: a `break` in it is refused, as Ruby's `break`
      # out of a verb's block goes out of the verb, which the game cannot. A local unset before it
      # and set in it is unset after, as after a played loop.
      def in_played_loop_or_branch(repeat_block: false)
        answer = Answer.new
        answer.repeat_block = repeat_block
        frame = Frame.new(played: :verb, depth: @played_depth, answer: answer)
        unset = unset_locals
        @loops.push(frame)
        @played_depth += 1
        forget_known_fields!
        walk_round { yield }
      rescue Stopped
        nil
      ensure
        @played_depth -= 1
        forget_known_fields!
        leave_loop(frame)
        unset_again(unset)
      end

      # What a counted walk goes round: +count+ rounds, a number or a played one, and +values+,
      # which makes a round's block values from the round's number. +item+ makes the first of them
      # where it is an Array's item, which a block that names it nowhere never reads.
      Rounds = Data.define(:count, :values, :item, :present) do
        # +present+ makes the flag that says whether round +at+ is one the game goes round, or nil where it is.
        def initialize(count:, values:, item: nil, present: nil) = super

        # The values of round +at+: what a block is handed, its item left nil where it is not
        # +item_read+.
        def values_at(at, item_read: true) = item ? [(item.call(at) if item_read), *values.call(at)] : values.call(at)
      end

      # What a counted walk of +receiver+ by +name+ goes round (Rounds), or nil where it is none.
      def counted_walk(node, name, receiver, arguments)
        return played_range_walk(node, receiver, with_index: name == :each_with_index) if receiver.is_a?(Walk::PlayedRange) && %i[each each_with_index].include?(name)
        return hash_walk(node, name, receiver, arguments) if receiver.instance_of?(Hash)
        return string_walk(node, receiver) if receiver.instance_of?(String) && name == :each_char && arguments.empty?
        return nil if receiver.is_a?(DSL::Value) && receiver.fraction?

        kind = receiver.is_a?(DSL::Value) ? Integer : COUNTED.keys.find { |each_kind| receiver.is_a?(each_kind) }
        return nil unless kind && COUNTED[kind].include?(name)

        # The last is Array's `each_with_index`.
        case [kind.name.to_sym, name]
        in [:Integer, :times] then Rounds.new(count: receiver, values: ->(at) { [at] })
        in [:Integer, :upto] then span(node, receiver, arguments.first, 1)
        in [:Integer, :downto] then span(node, receiver, arguments.first, -1)
        in [:Integer, :step] then step_span(node, receiver, *arguments)
        in [:Range, :step] then range_span(node, receiver, arguments.first)
        in [:Range, _] then range_span(node, receiver, 1, with_index: name == :each_with_index)
        in [:Array, :each] then Rounds.new(count: receiver.size, values: ->(_at) { [] }, item: ->(at) { walked_item(node, receiver, at) })
        in [:Array, :each_index] then Rounds.new(count: receiver.size, values: ->(at) { [at] })
        in [:Array, :reverse_each]
          last = receiver.size - 1
          Rounds.new(count: receiver.size, values: ->(_at) { [] }, item: ->(at) { walked_item(node, receiver, (at * -1) + last) })
        else Rounds.new(count: receiver.size, values: ->(at) { [at] }, item: ->(at) { walked_item(node, receiver, at) })
        end
      end

      # `each_byte` of a String known while building is `each` of its bytes, an Array of whole
      # numbers: the same walk, written out for a few and a loop of the game's for many. Gives
      # +receiver+ and +name+ as the walk is to count them.
      def bytes_walk_of(receiver, name, arguments)
        return [receiver, name] unless name == :each_byte && receiver.instance_of?(String) && arguments.empty?

        [receiver.bytes.freeze, :each]
      end

      # `each_slice(per) { |a, b| ... }` of +receiver+, an Array of a size the build knows: a round
      # for each +per+ items, each handed one name. Ruby gives nil to the names of a last slice that
      # is short and the console has no nil there, so the size must be a whole number of slices; a
      # block that takes the slice as one Array is not built either.
      def slices_walk(node, receiver, arguments, block)
        per = arguments.first
        size = receiver.is_a?(ArrayRoom) ? receiver.known_size : receiver.size
        refuse_not_built!(node, "`each_slice` given #{per.inspect}") unless arguments.one? && per.is_a?(Integer) && per.positive?
        refuse_not_built!(node, "`each_slice` of an Array whose size the game changes") if size.nil?
        refuse_not_built!(node, "`each_slice(#{per})` of #{size} items, whose last slice is short,") unless (size % per).zero?
        names = parameter_names(block, taking_apart: false)
        refuse_not_built!(node, "`each_slice(#{per})` given a block that does not take #{per} names,") unless names.size == per

        item = ->(place) { receiver.is_a?(ArrayRoom) ? receiver.read(place) : walked_item(node, receiver, place) }
        rounds = Rounds.new(count: size / per, values: ->(at) { Array.new(per) { |step| item.call(per == 1 ? at : (at * per) + step) } })
        known_or_counted(node, block, rounds, receiver)
      end

      # `each_char` of +string+, a String known while building: a round for each letter, each handed
      # the letter. The rounds are always written out, since a letter cannot be read at a place the
      # game works out.
      def string_walk(node, string)
        letters = string.chars.map(&:freeze)
        refuse_not_built!(node, "`each_char` on a String of more than #{MOST_ROUNDS_WRITTEN_OUT} letters") if letters.size > MOST_ROUNDS_WRITTEN_OUT

        Rounds.new(count: letters.size, values: ->(at) { [letters.fetch(at)] })
      end

      # The limit and the step a `step` is given, by place, as `to:` and `by:`, or one of each.
      def step_arguments(node, receiver, arguments, keywords)
        refuse_step_of_nil!(node) if arguments.size == 2 && arguments[1].nil?
        return arguments if keywords.empty?

        refuse_step_of_range_by_name!(node) if receiver.instance_of?(Range)
        named_twice = keywords.keys.any? { |key| arguments.size > %i[to by].index(key).to_i }
        if (keywords.keys - %i[to by]).any? || named_twice
          raise Refused.at(place(node), "`step` given keywords other than `to:` and `by:` alone",
                           why: "Ruby takes a limit and a step, each once.",
                           fix: "To fix this, give `step` only `to:` and `by:`, or give its two numbers by place.")
        end
        refuse_not_built!(node, "`step` given a value that may be nil") if keywords.values.any? { |given| or_nil?(given) }
        [keywords.fetch(:to) { arguments[0] }, keywords.fetch(:by) { arguments[1] }]
      end

      # A Range has its end already, and Ruby raises a TypeError for a name given to its `step`.
      def refuse_step_of_range_by_name!(node)
        named = node.arguments.arguments.grep(Prism::KeywordHashNode).flat_map(&:elements).grep(Prism::AssocNode)
        by = named.find { |each| each.key.slice == "by:" }&.value&.slice
        raise Refused.at(place(node), "`step` of a Range given a name",
                         why: "A Range takes its step by place, and Ruby raises a TypeError for this.",
                         fix: "To fix this, write `#{node.receiver.slice}.step(#{by || 2})`.")
      end

      # Ruby takes a nil step left out as `by:` and not as the second number.
      def refuse_step_of_nil!(node)
        raise Refused.at(place(node), "`step` given nil as its step", why: "Ruby raises a TypeError for it.",
                         fix: "To fix this, leave the step out to step by 1.")
      end

      # `from.step(to, by)`, either one left out: with no +to+ the walk has no end.
      def step_span(node, from, to = nil, by = nil)
        by ||= 1
        refuse_step_of_no_number!(node, from, to, by)
        to.nil? ? endless_span(node, from, by) : span(node, from, to, by)
      end

      def refuse_step_of_no_number!(node, *given)
        odd = given.compact.find { |each| !(each.is_a?(Numeric) || played?(each) || Fractions.fraction?(each)) }
        return unless odd

        raise Refused.at(place(node), "`step` given #{Kinds::Variable.class_words(odd)}",
                         why: "A step counts in numbers, and Ruby raises an ArgumentError for this.",
                         fix: "To fix this, give `step` whole numbers.")
      end

      def refuse_step_of_fraction!(node)
        raise Refused.at(place(node), "A step of a fraction", why: "The console counts the rounds of a walk in whole numbers.",
                         fix: "To fix this, step by a whole number, and divide in the block.")
      end

      # Stops the game as Ruby's ArgumentError does where the step +by+ is 0.
      def record_stop_on_step_of_zero(node, by)
        message = "#{place(node)}: step can't be 0 (ArgumentError)"
        return (by == 0).record_branch { @builder.record_stop(message) } if played?(by) # rubocop:disable Style/NumericPredicate -- the game's test

        @builder.record_stop(message) if by.zero?
      end

      # A number a walk reads once, as Ruby reads a `step`'s: kept in a variable where the game
      # works it out, so a round that changes what it was read from changes no other round.
      def read_once(node, name, given)
        played?(given) ? Kinds::Variable.made(@builder, name, given, place(node)).read : given
      end

      # From +from+ to +to+ by +by+: the count Ruby's `step` goes round, and each round's value.
      def span(node, from, to, by)
        return span_by_played(node, from, to, by) if played?(by)
        if by.zero?
          raise Refused.at(place(node), "A step of 0", why: "Ruby raises \"step can't be 0\" there.",
                           fix: "To fix this, give `step` a step above or below 0.")
        end
        refuse_step_of_fraction!(node) unless by.is_a?(Integer) && !(from.is_a?(Float) || to.is_a?(Float))
        unless played?(from) || played?(to)
          count = by.positive? ? ((to - from).div(by) + 1) : ((from - to).div(-by) + 1)
          # A walk from 0 by 1 is the loop's own number, which a read of an Array at it needs no
          # check of.
          values = from.zero? && by == 1 ? ->(at) { [at] } : ->(at) { [from + (at * by)] }
          return Rounds.new(count: [count, 0].max, values: values)
        end

        span_played(node, from, to, by)
      end

      # From +from+ to +to+ by +by+, a whole number the game works out: Ruby goes round
      # (to - from).div(by) + 1 times, or none where that is below 1, and a step of 0 stops the
      # game with Ruby's words.
      def span_by_played(node, from, to, by)
        refuse_step_of_fraction!(node) if [from, to, by].any? { |given| Fractions.fraction?(given) || given.is_a?(Float) }
        record_stop_on_step_of_zero(node, by)
        start = read_once(node, :from, from)
        step = read_once(node, :by, by)
        reach = apply(node, to, :-, [start], {})
        goes = apply(node, apply(node, reach, :div, [step], {}), :+, [1], {})
        count = apply(node, goes, :clamp, [0, IR::Int32::MAX], {})
        Rounds.new(count: count, values: ->(at) { [apply(node, start, :+, [apply(node, at, :*, [step], {})], {})] })
      end

      # A span with a played end: its start kept, as Ruby works it out once, and its count.
      def span_played(node, from, to, by)
        start = read_once(node, :from, from)
        reach = by.positive? ? apply(node, to, :-, [start], {}) : apply(node, start, :-, [to], {})
        # The compiler's own sum, so floor division whatever the game set for its `/`.
        count = apply(node, apply(node, reach, :div, [by.abs], {}), :+, [1], {})
        Rounds.new(count: count, values: ->(at) { [apply(node, start, :+, [apply(node, at, :*, [by], {})], {})] })
      end

      # The rounds of a walk with no end from +from+, as many as the game's whole numbers hold: Ruby
      # goes on until the block leaves with `break`, and no game plays that many rounds in a pass.
      # The start is kept as Ruby works it out once, and each round adds its place in the walk.
      def endless_span(node, from, by = 1)
        # Ruby cannot walk from a fraction and stops the game in these words.
        if from.is_a?(Float) || Fractions.fraction?(from)
          @builder.record_stop("#{place(node)}: can't iterate from Float (TypeError)")
          return Rounds.new(count: 0, values: ->(_at) { [0] })
        end

        refuse_step_of_fraction!(node) if Fractions.fraction?(by) || by.is_a?(Float)
        record_stop_on_step_of_zero(node, by)
        return Rounds.new(count: 0, values: ->(_at) { [0] }) if !played?(by) && by.zero?

        start = read_once(node, :from, from)
        step = read_once(node, :by, by)
        values = ->(at) { [apply(node, start, :+, [step.equal?(1) ? at : apply(node, at, :*, [step], {})], {})] }
        Rounds.new(count: IR::Int32::MAX, values: values)
      end

      def refuse_endless_walk_without_break!(node)
        raise Refused.at(place(node), "A walk with no end that the build stopped counting after " \
                                      "#{MOST_ROUNDS_OF_ENDLESS_WALK} rounds",
                         why: "Ruby goes on with such a walk until a `break` leaves it. The build works the walk out, " \
                              "and a walk with no `break` would never end.",
                         fix: "To fix this, give the walk an end, or move the `break` to an earlier round.")
      end

      def range_span(node, range, by, with_index: false)
        refuse_not_built!(node, "A walk of a Range with no end") if range.begin.nil? || (range.end.nil? && by != 1)
        if range.end.nil?
          rounds = endless_span(node, range.begin)
          return with_index ? rounds.with(values: ->(at) { [*rounds.values.call(at), at] }) : rounds
        end

        # The last value an exclusive Range walks is one short of its end, whatever the step's size,
        # on the side the walk comes from: (0...10).step(3) reaches 9, and (10...0).step(-1) reaches
        # 1.
        short_of_end = by.is_a?(Integer) && by.negative? ? range.end + 1 : range.end - 1
        to = range.exclude_end? ? short_of_end : range.end
        rounds = span(node, range.begin, to, by)
        return rounds unless with_index

        rounds.with(values: ->(at) { [*rounds.values.call(at), at] })
      end

      def played_range_walk(node, range, with_index: false)
        range = settled_range(range, node)
        if range.low.nil?
          raise Refused, "#{place(node)}: A walk of a Range with no start. Ruby cannot walk a Range with no start either.\nTo fix this, give the Range a start."
        end
        if range.high.nil?
          rounds = endless_span(node, range.low)
          return with_index ? rounds.with(values: ->(at) { [*rounds.values.call(at), at] }) : rounds
        end
        rounds = rounds_of_own_number(range)
        rounds ||= span(node, range.low, range.exclusive ? apply(node, range.high, :-, [1], {}) : range.high, 1)
        return rounds unless with_index

        rounds.with(values: ->(at) { [*rounds.values.call(at), at] })
      end

      # `(0...n)`, where the game works out +n+, is `n.times`: its number is the loop's own, which a
      # read of an Array at it needs no check of (LoopPlaces). Nil for any other Range.
      def rounds_of_own_number(range)
        high = range.high
        return unless range.exclusive && range.low.is_a?(Integer) && range.low.zero? && high.is_a?(DSL::Value) && !high.fraction? && !high.boolean?

        Rounds.new(count: high, values: ->(at) { [at] })
      end

      # The values a round of +rounds+ hands +block+ on round +at+: none where the block takes
      # none, so a round's value nothing reads is never worked out.
      def round_values(block, rounds, at)
        names = parameter_names(block, taking_apart: true)
        return [] if names.empty?
        return rounds.values_at(at) unless rounds.item

        # `each` hands the item alone, so more names than one are what it is taken apart into. The
        # round's other values are worked out once: one the game works out is a number made, which
        # nothing may leave unused.
        values = rounds.values.call(at)
        item_names = (values.empty? ? names : names.first(1)).flat_map { |name| names_taken_apart(name) }
        [(rounds.item.call(at) if item_names.any? { |name| named_in?(block.body, name) }), *values]
      end

      # Is the local +name+ written or read anywhere in +node+, by whatever block?
      def named_in?(node, name)
        return false if node.nil?
        return true if node.is_a?(Prism::ItLocalVariableReadNode) && name == :it
        return true if node.class.name.start_with?("Prism::LocalVariable") && node.name == name

        node.compact_child_nodes.any? { |child| named_in?(child, name) }
      end

      # The functions that mix a color from red, green and blue amounts.
      COLOR_MIXES = %i[rgb rgb8].freeze

      # Is +name+ asked of +receiver+ a color mixed from a number the game works out, met where a
      # walk around it can be written out instead (#write_out_where_needed)?
      def color_mixed_from_played?(receiver, name, arguments)
        COLOR_MIXES.include?(name) && @builder.catches_write_out_signals? &&
          (receiver.equal?(@builder) || receiver.equal?(Graphics::Color)) && arguments.any? { |given| played?(given) }
      end

      # Runs +counted+, the walk at +node+ as one the game runs, of +count+ rounds (nil for a
      # `while`). Some lines need their round's number while building: a color, which is a number
      # the build must know, and a line that declares a sprite. Where a round meets one, the walk
      # is taken back and +written+ writes it out, each round's number then known.
      #
      # A line that still cannot build while written out depends on a number the game keeps. A walk
      # around this one that still catches it has its turn first, since the number may be its
      # round's. Where none does, the walk is taken back once more and run as +counted+, so it is
      # met once, as in any walk.
      def write_out_where_needed(node, count, counted, written)
        signal = signal_taken_back { return @builder.catching_write_out_signals(&counted) }
        again = signal_taken_back do
          return write_out_sprites(signal, counted, written) if signal.is_a?(PlayedSprite)

          refusal = long_color_walk_refusal(node, count, signal)
          return @builder.writing_out_for_color(refusal) do
            @builder.catching_write_out_signals(&written)
          end
        end
        raise again if @builder.catches_write_out_signals?

        counted.call
      end

      # Writes out the walk +signal+ stopped. Words and numbers in a walk whose rounds wait for a
      # frame are the exception: one round shows at a time, as with a count shown going up, so one
      # set of sprites holds each round's words in turn and the walk stays the game's loop,
      # +counted+. A round that waits only under a test counts too, since any round may be the one
      # that shows a frame. The waits are asked of what the rounds do, so one in a method or in a
      # walk inside the walk is met.
      def write_out_sprites(signal, counted, written)
        return @builder.catching_write_out_signals(&written) unless signal.words?

        signal_taken_back(PlayedWait) do
          mark = @builder.statement_mark
          answer = @builder.stopping_at_waits { @builder.catching_write_out_signals(&written) }
          return answer unless @builder.calls_waiting_routine?(mark)

          raise PlayedWait
        end
        counted.call
      end

      # Runs the block. Where one of +signals+ stops it, what it recorded is taken back and the
      # signal is given.
      def signal_taken_back(*signals)
        signals = [PlayedColorMix, PlayedSprite] if signals.empty?
        mark = @builder.undo_mark
        saved = @scopes.map(&:dup)
        yield
        nil
      rescue *signals => e
        @builder.undo_to(mark)
        @scopes.each_with_index { |scope, at| scope.replace(saved[at]) }
        e
      end

      # The refusal of the walk at +node+, which mixes a color as +mix+ did and is too long to write
      # out (MOST_STATEMENTS_WRITTEN_OUT_FOR_COLOR).
      def long_color_walk_refusal(node, count, mix)
        walk = count ? "A walk of #{count} rounds" : "A `while` loop"
        Refused.at(place(node), "#{walk} that mixes a color with `#{mix.name}`",
                   why: "A color is a number that VBlank knows when it builds, so VBlank writes this walk out round by round. " \
                        "It writes out at most #{MOST_STATEMENTS_WRITTEN_OUT_FOR_COLOR} lines of game code, the walks inside it included.",
                   fix: "To fix this, use fewer rounds, or pick a color name by the number: `%i[red blue][i % 2]`.")
      end

      # Goes round +rounds+ (Rounds): written out where the count is known and small, as a loop
      # the game runs otherwise. Gives what Ruby gives: +receiver+, or what a `break` out of a known
      # walk gave.
      def known_or_counted(node, block, rounds, receiver)
        count = rounds.count
        kept = taken(receiver)
        played = lambda do
          answer = walk_answer(node, receiver)
          counted_loop(node, block, rounds, answer)
          answer.variable ? answer.variable.read : settled(kept, node)
        end
        return played.call if played?(count)
        return rounds_of_one(node, block, rounds, receiver) if rounds_of_one?(block, count)

        long = count > MOST_ROUNDS_WRITTEN_OUT && !array_of_handles?(receiver) && !only_images?(block) &&
               !hash_of_variables?(receiver) &&
               !(reads_walked_item?(node, block) && items_hold_arrays?(node, receiver)) &&
               !slot_named_by_round?(block, count) && !plays_walked_name?(block, count, receiver)
        # A long walk that records nothing is written out: each round is worked out while building
        # (a count over records setup made, asked of constants), so the game runs none of it.
        # The first round that records a line takes the walk back, and the game runs it as a loop.
        # Where that loop mixes a color from its round's number, it is written out after all.
        write_out = lambda do |only_constants, otherwise|
          written = @builder.undo_mark if only_constants
          known_loop(otherwise, finished: ->(answer) { answer.broke ? answer.given : receiver }) do |round|
            count.times do |at|
              refuse_endless_walk_without_break!(node) if count == IR::Int32::MAX && at >= MOST_ROUNDS_OF_ENDLESS_WALK
              raise PlayedJump, @loops.last if only_constants && worked_out_by_game_since?(written)

              given = round_values(block, rounds, at)
              break if round.call { gated_round(rounds, at) { in_scope(block_locals(block, given)) { block.body && statement(block.body) } } } == :break
            end
            raise PlayedJump, @loops.last if only_constants && worked_out_by_game_since?(written)
          end
        end
        return write_out.call(false, played) unless long

        written_out = -> { write_out.call(false, played) }
        write_out.call(true, -> { write_out_where_needed(node, count, played, written_out) })
      end

      # Does the block of a walk of +count+ rounds over the names in +receiver+ hand a name of the
      # round to `play` (`names.each { |name| sfx.play name }`)? `play` takes a name known while
      # building, which a loop the game runs cannot give it, so the walk is written out.
      def plays_walked_name?(block, count, receiver)
        return false unless count <= MOST_ROUNDS_WRITTEN_OUT_WHOLE
        return false unless block.is_a?(Prism::BlockNode) && block.body && block.parameters
        return false unless names_walked?(receiver)

        play_given_any?(block.body, names_in(block.parameters))
      end

      def names_walked?(receiver)
        case receiver
        when Array then receiver.instance_of?(Array) && receiver.all?(Symbol)
        when Hash then receiver.instance_of?(Hash) && receiver.each_key.all?(Symbol)
        else false
        end
      end

      def play_given_any?(node, names)
        if node.is_a?(Prism::CallNode) && node.name == :play &&
           node.arguments&.arguments&.any? { |given| reads_any?(given, names) }
          return true
        end

        node.compact_child_nodes.any? { |child| play_given_any?(child, names) }
      end

      # Does the block of a walk of +count+ rounds, in an unpacking routine, name a slot of the data
      # pack by something from the round (`@pack[:"cell_#{at}"]`)? A loop the game runs cannot,
      # since which slot a line writes is part of the program, so the walk is written out. Read
      # from the block's tree before the walk starts: a loop compiled and taken back would leave
      # the Arrays its lines change as ones the game changes.
      def slot_named_by_round?(block, count)
        return false unless count <= MOST_ROUNDS_WRITTEN_OUT_WHOLE && @builder.walking_unpacking_routine?
        return false unless block.is_a?(Prism::BlockNode) && block.body && block.parameters

        slot_named_in?(block.body, names_in(block.parameters))
      end

      # Is a slot looked up in +node+ by a name made from one of +names+, the locals that hold
      # something of the round?
      def slot_named_in?(node, names)
        if node.is_a?(Prism::CallNode) && slot_lookup?(node) &&
           node.arguments.arguments.any? { |given| reads_any?(given, names) }
          return true
        end

        node.compact_child_nodes.any? { |child| slot_named_in?(child, names) }
      end

      def slot_lookup?(node)
        return false unless node.name == :[] && node.arguments&.arguments&.size == 1

        case node.receiver
        when Prism::InstanceVariableReadNode then value(node.receiver).is_a?(Original::UnpackingSlots)
        when Prism::LocalVariableReadNode
          @scopes.any? { |scope| scope[node.receiver.name]&.value.is_a?(Original::UnpackingSlots) }
        else false
        end
      end

      # Is the walk of +count+ rounds whose block is +block+ one that names a slot by its round and
      # has a `next` and no `break`? A test the game makes can decide the `next`, which a round
      # written out cannot do by itself.
      def rounds_of_one?(block, count)
        count > MOST_ROUNDS_WRITTEN_OUT && slot_named_by_round?(block, count) &&
          jump_in?(block.body, Prism::NextNode) && !jump_in?(block.body, Prism::BreakNode)
      end

      def jump_in?(node, kind) = node.is_a?(kind) || node.compact_child_nodes.any? { |child| jump_in?(child, kind) }

      # Writes out the walk of +rounds+ at +node+ with each round, its item and number known, as a
      # loop the game goes round once, so a `next` in it ends that round. Gives +receiver+, as the
      # walk does.
      def rounds_of_one(node, block, rounds, receiver)
        kept = taken(receiver)
        promote_written!(node, block)
        rounds.count.times do |at|
          @builder.repeat(1) do |_once|
            in_played_loop(Answer.new(refusal: NO_LOOP_VALUE), runs_once: true) do
              gated_round(rounds, at) { in_scope(block_locals(block, round_values(block, rounds, at))) { statement(block.body) } }
            end
          end
        end
        settled(kept, node)
      end

      # The names of the locals that +parameters+, a block's or a method's, declare.
      def names_in(parameters)
        return [:it] if parameters.is_a?(Prism::ItParametersNode)

        found = []
        found << parameters.name if parameters.respond_to?(:name) && parameters.name
        parameters.compact_child_nodes.each { |child| found.concat(names_in(child)) }
        found
      end

      def reads_any?(node, names)
        return true if node.is_a?(Prism::LocalVariableReadNode) && names.include?(node.name)
        return true if node.is_a?(Prism::ItLocalVariableReadNode)

        node.compact_child_nodes.any? { |child| reads_any?(child, names) }
      end

      # Is +receiver+ an Array with an Array among its items, or a Hash with an Array among its keys
      # or values, that the game does not change? A loop the game runs reads each item from a table,
      # which holds numbers, flags and names, so a long walk of one is written out, each round with
      # the item Ruby hands it. One longer than MOST_ROUNDS_WRITTEN_OUT_WHOLE is not, and neither
      # is one holding an Array the game changes, however deep: a round would hand the block that
      # Array as setup made it.
      def items_hold_arrays?(node, receiver)
        items = case receiver
                when Array then receiver if receiver.instance_of?(Array) && changing_array_room(receiver, node).nil?
                when Hash then receiver.to_a.flatten(1) if receiver.instance_of?(Hash) && !hash_changed?(receiver)
                end
        return false unless items && receiver.size <= MOST_ROUNDS_WRITTEN_OUT_WHOLE

        items.any? { |item| item.instance_of?(Array) } && items.none? { |item| holds_changing_array?(node, item) }
      end

      def holds_changing_array?(node, value)
        return false unless value.instance_of?(Array)

        !changing_array_room(value, node).nil? || value.any? { |item| holds_changing_array?(node, item) }
      end

      # Does the block of the walk at +node+ read the item it is handed? `each_with_index` hands
      # the place second, and a block may read that alone.
      def reads_walked_item?(node, block)
        return true unless block.is_a?(Prism::BlockNode)
        return false if block.parameters.nil? || node.name == :each_index

        names = parameter_names(block, taking_apart: true)
        names = names.first(1) if %i[each_with_index with_index].include?(node.name)
        names.flat_map { |name| names_taken_apart(name) }.any? { |name| named_in?(block.body, name) }
      end

      # Did the walk since +mark+ record a line, or build an expression the game works out? Then it
      # is not a walk of constants.
      def worked_out_by_game_since?(mark)
        !(@builder.recorded_after(mark.statements) || [:taken_back]).empty? ||
          @builder.expression_log_lengths.built != mark.expressions.built
      end

      # Does +block+ do nothing but make images (`image(:"pic#{n}", ...) { ... }`)? An image is made
      # once, while the game is built, so each round of such a loop runs then, however many there
      # are, and the game plays none of them. A name worked out from the round's number is known
      # there.
      def only_images?(block)
        body = block.is_a?(Prism::BlockNode) ? block.body : nil
        body.is_a?(Prism::StatementsNode) && body.body.all? do |line|
          line.is_a?(Prism::CallNode) && line.receiver.nil? && line.name == :image
        end
      end

      # Is +receiver+ an Array that setup filled with `var`s or tables? Each round of its walk
      # names a variable or a table of its own, which a loop the game runs cannot, so the walk
      # is written out however long the Array is.
      def array_of_handles?(receiver)
        return false unless receiver.instance_of?(Array) && !receiver.empty?

        receiver.all? { |item| item.is_a?(DSL::Table) || (item.is_a?(DSL::Value) && item.handle?) }
      end

      # Is +receiver+ a Hash whose items the game changes? Each is a variable of its own, which a
      # loop cannot index, so its walk is written out however many keys it has.
      def hash_of_variables?(receiver) = receiver.instance_of?(Hash) && hash_changed?(receiver)

      # Does a counted walk the game runs over +rounds+ go round at least once: is its count known
      # and above nought?
      def known_rounds?(rounds) = !played?(rounds.count) && rounds.count.positive?

      # A loop the game runs, each round's values made from its number. The block, where there is
      # one, is called as the loop opens.
      def counted_loop(node, block, rounds, answer = Answer.new(refusal: NO_LOOP_VALUE))
        promote_written!(node, block)
        body = without_next(block.body)
        @builder.repeat(rounds.count) do |at|
          yield if block_given?
          @builder.with_loop_places(rounds.count, at) do
            in_played_loop(answer, runs_once: known_rounds?(rounds)) do
              gated_round(rounds, at) { in_scope(block_locals(block, round_values(block, rounds, at))) { body && statement(body) } }
            end
          end
        end
        nil
      end

      # Runs the block for round +at+ of +rounds+ where the round is one the game goes round
      # (Rounds#present).
      def gated_round(rounds, at)
        flag = rounds.present&.call(at)
        return yield unless flag

        truth(flag).open_branch
        answer = yield
        @builder.close_branch
        answer
      end

      # The rounds of a walk of +room+, an Array the game keeps: one for each item it holds as the
      # game plays, each handed the item.
      def room_rounds(room)
        return Rounds.new(count: 0, values: ->(_at) { [] }) if room.empty_for_good?

        Rounds.new(count: room.size, values: ->(at) { [room.read(at)] })
      end

      def refuse_for_target!(node, target)
        refuse_not_built_with_fix!(node, "`for` over more than one name", why: "A `for` loop here gives each item to one local name.",
                                   fix: "To fix this, use `each`: write `things.each do |a, b|`.") if target.is_a?(Prism::MultiTargetNode)
        written = target.slice
        refuse_not_built_with_fix!(node, "`for #{written} in`, which gives each item to something other than a local name,",
                                   why: "A `for` loop here gives each item to a local name.",
                                   fix: "To fix this, write `things.each do |item|` and `#{written} = item` in it.")
      end

      # A `for` over what it cannot walk. An Array it cannot walk is one of values the game works
      # out, written where the loop runs, which `each` walks.
      def refuse_for_collection!(node, collection)
        unless Kinds::Variable.class_written(collection) == Array
          raise Refused.at(place(node), "`for` over #{Kinds::Variable.class_words(collection)}",
                           why: "A `for` loop walks an Array or a Range, a count, a String's letters or a Hash.",
                           fix: "To fix this, use `each`: write `things.each do |thing|`.")
        end

        raise Refused.at(place(node), "`for` over an Array of values the game works out",
                         why: "A `for` loop walks an Array the game keeps, or one whose values are all written. `each` walks this one.",
                         fix: "To fix this, write `#{collection_to_call_each_on(node.collection)}.each do |#{node.index.slice}|`.")
      end

      # The collection of a `for`, as it can stand before `.each`.
      private def collection_to_call_each_on(node)
        text = source_on_one_line(node)
        stands_alone?(node) ? text : "(#{text})"
      end

      # `for i in collection`: a counted walk whose value goes into a local of the scope it is in.
      # Where the game's loop goes round no times, a local it made, its index too, is Ruby's nil
      # after it. Where it goes round, a local made after a `break` or `next` is nil after it too,
      # since every round may jump before the write; one made before the first jump, the index
      # among them, is set.
      def for_loop(node)
        target = node.index
        refuse_for_target!(node, target) unless target.is_a?(Prism::LocalVariableTargetNode)
        collection = value(node.collection)
        rounds = collection.is_a?(ArrayRoom) ? room_rounds(collection) : counted_walk(node, :each, collection, [])
        refuse_for_collection!(node, collection) unless rounds

        body = lambda do |at|
          gated_round(rounds, at) do
            write_local(node, target.name, target.depth, rounds.values_at(at).first)
            node.statements && statement(node.statements)
          end
        end
        played = lambda do
          promote_written!(node, node)
          scope = @scopes.last
          before = scope.keys
          answer = walk_answer(node, collection)
          runs_once = known_rounds?(rounds)
          walked = nil
          @builder.repeat(rounds.count) do |at|
            walked = @builder.statement_mark.container
            in_played_loop(answer, runs_once: runs_once) { body.call(at) }
          end
          # Ruby's `for` is `each`, which asks the size again on every round.
          sized_as_it_plays = collection.is_a?(ArrayRoom) && !collection.known_size
          walk_to_size_now(collection, walked) if sized_as_it_plays && !leaves_size_alone?(walked, collection)
          kept = runs_once ? (scope.keys - before).select { |name| set_before_jump?(answer, scope, name) } : []
          unset_made_since(scope, before, kept: kept)
          collection
        end
        long = !played?(rounds.count) && rounds.count > MOST_ROUNDS_WRITTEN_OUT &&
               !hash_of_variables?(collection) && !items_hold_arrays?(node, collection)
        return played.call if played?(rounds.count)

        written = lambda do
          known_loop(played, finished: ->(answer) { answer.broke ? answer.given : collection }) do |round|
            rounds.count.times { |at| break if round.call { body.call(at) } == :break }
          end
        end
        return written.call unless long

        write_out_where_needed(node, rounds.count, played, written)
      end
    end
  end
end
