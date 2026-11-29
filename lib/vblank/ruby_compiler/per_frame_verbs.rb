# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A block the walk hands a verb, which walks a block of per-frame code inside the walk's own
    # scopes when the verb runs it (Loops#verb_with_block). It is compiled already.
    class WalkedBlock < Proc; end

    # What a builder becomes for a game built on the compiler. Its setup runs as Ruby, and the
    # game verbs whose blocks are per-frame code hand the verb a block that compiles the game's
    # block from its tree (Walk) when the verb runs it, rather than the game's block itself.
    #
    # Mixed into one builder alone (`builder.extend`), so every other game, and every build on
    # the default front end, runs its verbs as before.
    module PerFrameVerbs
      # The verbs whose blocks are per-frame code. A timer's `on_tick`, a menu's `item` and a data
      # pack's `fill_from_copy` are handles' methods, which join them as the compiler grows.
      def game_loop(&) = super(&per_frame_block(&))
      def scene(name, *, **, &) = super(name, *, **, &per_frame_block(routine: name, &))
      def func(name, *, **, &) = super(name, *, **, &per_frame_block(routine: name, &))
      def once_a_frame(*, &) = super(*, &per_frame_block(&))
      def every(*, &) = super(*, &per_frame_block(&))
      def after(*, &) = super(*, &per_frame_block(&))
      def repeat(*, **, &) = super(*, **, &per_frame_block(&))
      def each_pass(*, &) = super(*, &per_frame_block(&))

      # A `call` per-frame code makes: the routine it is written in (+from+, a `func` or `scene`
      # name, or nil outside one), the routines it may run (+to+, names, or ANY_ROUTINE for a name
      # the game works out), whether a local of the pass holds a value the game works out across it
      # (+live+), and where it is.
      RoutineCall = Data.define(:from, :to, :live, :place)

      # What a `call` of a name the game works out may run.
      ANY_ROUTINE = :any

      def note_routine_call(from, to, live, place)
        @ruby_compiler_routine_calls << RoutineCall.new(from: from, to: to, live: live, place: place)
      end

      # Refuses a `call` that can come back to the routine it is written in, through any chain of
      # calls, while a local of that routine holds a value the game works out. The routine's
      # locals are one set of variables for the game, where Ruby gives every call its own, so the
      # inner call would overwrite what the outer one reads after.
      def refuse_recursive_calls!
        edges = Hash.new { |hash, name| hash[name] = Set.new }
        @ruby_compiler_routine_calls.each { |each_call| edges[each_call.from].merge(Array(each_call.to)) if each_call.from }
        @ruby_compiler_routine_calls.each do |each_call|
          next unless each_call.live && each_call.from && routine_reaches?(edges, each_call.to, each_call.from)

          raise Refused.not_built_yet(each_call.place, "A `call` that can come back to the routine it is in, " \
                                                       "while a local of that routine holds a value the game works out,")
        end
      end

      # Starts this builder on the compiler, with the game's +settings+ (Settings), the places
      # +known+ to be played from the start (Places::Key), and the onces made as the game plays,
      # +played_onces+ (a Once::Note by its Once::Site), and the making sites whose objects change
      # after they are made, +changing_sites+ (Making::Site).
      def start_compiling(settings, known, played_onces, changing_sites)
        @ruby_compiler_settings = settings
        @ruby_compiler_places = Places.new(self, known)
        @ruby_compiler_states = {}
        @ruby_compiler_played_onces = played_onces
        @ruby_compiler_changing_sites = changing_sites
        @ruby_compiler_once = {}
        @ruby_compiler_routine_calls = []
      end

      # Do the objects made at +site+ (Making::Site) change after they are made, in this build?
      def changing_site?(site) = @ruby_compiler_changing_sites.include?(site)

      # Makes a part once, in per-frame code: the block runs as setup code the first time the build
      # reaches the line, and every pass gets its answer back (Once). In setup, which runs once,
      # it is the block's answer.
      def once
        raise ArgumentError, "`once` needs a block: write `once { ... }`." unless block_given?

        yield
      end

      # The answer of the once at +key+, made by the block the first time, nil kept too.
      def made_once(key) = @ruby_compiler_once.fetch(key) { @ruby_compiler_once[key] = yield }

      # Is the once at +site+ (Once::Site) made as the game plays in this build?
      def once_played?(site) = @ruby_compiler_played_onces.include?(site)

      # Each once made as the game plays in this build, as a Once::Note: what the build warns of
      # (IR::Guardrails::Checks::OnceMadeAsPlayed).
      def played_once_notes = @ruby_compiler_played_onces.values

      # The places of this build (Places), which RubyCompiler.next_build reads once it is finalized.
      def compiled_places = @ruby_compiler_places

      # The number the Symbol +name+ is kept as in a state (Kinds::State): one numbering for the
      # whole game, each name given the next number the first time a place holds it or a test
      # names it. +place+ is where the line is, for the refusal past the most names a byte holds.
      def state_number(name, place)
        @ruby_compiler_states.fetch(name) do
          if @ruby_compiler_states.size >= Kinds::MOST_STATE_NAMES
            raise Refused.not_built_yet(place, "A game whose states name more than #{Kinds::MOST_STATE_NAMES} Symbols")
          end

          @ruby_compiler_states[name] = @ruby_compiler_states.size
        end
      end

      # Where the build stands, for #undo_to: what is recorded, and the expressions and tests made.
      UndoMark = Data.define(:statements, :expressions, :conditions)

      def undo_mark = UndoMark.new(statement_mark, @expressions.dup, @pending_conditions.dup)

      # Takes back what was recorded and made since +mark+: a known loop the walk went round that
      # turned out to be one the game runs (Loops#known_loop), or a test worked out again.
      #
      # Variables declared in what is taken back stay declared, and places noted as written stay
      # noted. Neither changes what the game does: a variable nothing reads holds its start, and a
      # place noted as written is played, which only costs a variable where it was known; the loop
      # walked again as the game's writes the same places. A copy put at the mark itself (Order: a
      # value taken before the loop and copied while it was walked) belongs before it and stays,
      # since what took it keeps reading the copy.
      def undo_to(mark)
        take_round_since(mark.statements)
        @expressions.replace(mark.expressions)
        @pending_conditions.replace(mark.conditions)
      end

      # The statements recorded since +mark+ (Builder#statement_mark), those still open around the
      # walk among them, or nil where the mark's container is no longer open: a side of a branch
      # closed since, whose statements after it the walk cannot see from here (Order).
      def recorded_after(mark)
        return nil unless @container_stack.any? { |container| container.equal?(mark.container) }

        children = mark.container.children
        start = mark.last ? children.index { |statement| statement.equal?(mark.last) } : -1
        start ? children.drop(start + 1) : nil
      end

      # The game stops here with +message+ (IR::Nodes::Stop): an error Ruby raises as the line runs.
      def record_stop(message) = record(IR::Build.stop(message))

      # The game stops here with +message+, on every pass this path runs: recorded, and the walk
      # leaves the path (Stopped), since nothing after it runs.
      def stop_here!(message)
        record_stop(message)
        raise Stopped
      end

      private

      # Can a call of +targets+ (names, or ANY_ROUTINE) run +routine+, through the calls +edges+
      # holds (each routine's names to the routines its calls may run)?
      def routine_reaches?(edges, targets, routine)
        return true if targets == ANY_ROUTINE

        seen = Set.new
        queue = targets.dup
        until queue.empty?
          name = queue.shift
          next unless seen.add?(name)
          return true if name == routine || edges[name].include?(ANY_ROUTINE)

          queue.concat(edges[name].to_a)
        end
        false
      end

      # A block that compiles +block+ when the verb runs it, or +block+ itself where it is VBlank's
      # own: the library records its game code by hand, and none of it is a game's. +routine+ is
      # the `func` or `scene` the block is the body of.
      def per_frame_block(routine: nil, &block)
        return block if block.nil? || block.is_a?(WalkedBlock) || library_block?(block)

        found = Source.tree_of(block)
        binding = block.binding
        builder = self
        settings = @ruby_compiler_settings
        places = @ruby_compiler_places
        places.note_root(binding)
        proc { |*given| Walk.new(builder, found, binding, places, settings, routine: routine).compile(given) }
      end

      def library_block?(block) = block.source_location&.first.to_s.start_with?(DSL::PlainRuby::BlockChecks.library_folder)
    end
  end
end
