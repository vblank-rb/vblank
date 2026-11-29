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
      # The loop's body notes where each pass starts, which is where the rooms' pass number goes
      # up (#room_pass_number).
      def game_loop(&block)
        walked = per_frame_block(&block)
        return super(&walked) if walked.nil?

        super() do |*given|
          mark_pass_start
          walked.call(*given)
        end
      end
      def scene(name, *, **, &) = super(name, *, **, &per_frame_block(routine: name, &))
      def func(name, *, **, &) = super(name, *, **, &per_frame_block(routine: name, &))
      def once_a_frame(*, &) = super(*, &per_frame_block(&))
      def every(*, &) = super(*, &per_frame_block(&))
      def after(*, &) = super(*, &per_frame_block(&))
      def repeat(*, **, &) = super(*, **, &per_frame_block(&))
      def each_pass(*, &) = super(*, &per_frame_block(&))

      # A save record's `keep part:`, noted where it is written: a game whose objects live in a
      # room refuses it (#refuse_parts_with_rooms!), as it refuses `start_over` (#note_part_reset).
      def save_data_keep(name, things)
        @ruby_compiler_part_resets << Messages::AuthorSource.author_file_and_line if things.any?(SaveRecords::KeptPart)
        super
      end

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
      # after they are made, +changing_sites+ (Making::Site), and the names of the classes whose
      # objects live in a room of many slots, +room_classes+ (ObjectRoom).
      def start_compiling(settings, known, played_onces, changing_sites, room_classes = Set.new.freeze)
        @ruby_compiler_settings = settings
        @ruby_compiler_places = Places.new(self, known)
        @ruby_compiler_states = {}
        @ruby_compiler_played_onces = played_onces
        @ruby_compiler_changing_sites = changing_sites
        @ruby_compiler_once = {}
        @ruby_compiler_routine_calls = []
        @ruby_compiler_room_classes = room_classes
        @ruby_compiler_rooms = {}
        @ruby_compiler_pass_starts = []
        @ruby_compiler_pass = nil
        @ruby_compiler_part_resets = []
        @ruby_compiler_object_steps = {}
      end

      # Do the objects made at +site+ (Making::Site) change after they are made, in this build?
      def changing_site?(site) = @ruby_compiler_changing_sites.include?(site)

      # Do the objects of +kind+, a class, live in a room of many slots in this build?
      def room_class?(kind) = !kind.name.nil? && @ruby_compiler_room_classes.include?(kind.name)

      # The room of many slots of +kind+, made the first time it is asked for, with the fields of
      # +samples+ (name to a value of the field's kind). +place+ is the line that needs it.
      def object_room_for(kind, samples, place)
        @ruby_compiler_rooms.fetch(kind) do
          size = @ruby_compiler_settings.rooms.fetch(kind.name, ObjectRoom::DEFAULT_SLOTS)
          @ruby_compiler_rooms[kind] = ObjectRoom.new(self, kind, size, samples, room_pass_number(place), place)
        end
      end

      # The room of +start+'s class, an object setup made, where its class has one in this build,
      # or nil.
      def object_room_holding(start, place)
        return nil unless room_class?(start.class)

        object_room_for(start.class, Kinds::MadeVariable.fields_of(start), place)
      end

      # The room of +kind+, made already.
      def object_room_of(kind) = @ruby_compiler_rooms.fetch(kind)

      # Is +name+ a list of a room's, whose slots are never read past its end?
      def object_room_list?(name) = @ruby_compiler_rooms.each_value.any? { |room| room.list?(name) }

      # A variable for a number one step of a room's keeps and reads back before it ends (the slot a
      # field held, as another is written there), one for each +role+ in the whole game: no step of a
      # room's holds another, and nothing that could stop one part way uses a room
      # (#refuse_rooms_between_lines!).
      def object_step_variable(role) = @ruby_compiler_object_steps[role] ||= hidden_variable(:copy)

      # Declares +name+, a routine of a full room's (RoomSearch), with the body the block records, once.
      def declare_room_routine(name, &) = @functions.key?(name) || declare_func(name, &)

      # Records what the block records in +body+, a branch recorded before, in place of what it holds.
      def record_in_place_of(body)
        body.children.clear
        open_container(body, @shown_while.last)
        yield
        close_branch
      end

      # A `start_over` per-frame code makes, at +place+ (Walk#apply).
      def note_part_reset(place) = @ruby_compiler_part_resets << place

      # Refuses `start_over` and `keep part:` in a game whose objects live in a room of many slots
      # (ObjectRoom). Putting a part back as it was declared would have to put back each slot's
      # fields and holders with the places that hold them, which the room does not do yet.
      def refuse_parts_with_rooms!
        return if @ruby_compiler_rooms.empty? || @ruby_compiler_part_resets.empty?

        raise Refused.not_built_yet(@ruby_compiler_part_resets.compact.first || object_rooms.first.made_at,
                                    "`start_over` or `keep part:` in a game whose objects live in a room (#{object_rooms.first.kind.name} objects " \
                                    "kept after the pass),")
      end

      # The words a refusal names each block by that runs between any two lines of the game.
      BLOCKS_BETWEEN_LINES = { on_timer: "A timer's `on_tick` block", scroll_rows: "A block that bends a background's rows" }.freeze

      # Refuses a block that runs between any two lines of the game, or a routine it calls, that uses
      # an object of a room. It could run in the middle of a line that takes a slot or writes a field,
      # whose steps keep a number between them (#object_step_variable).
      def refuse_rooms_between_lines!
        return if @ruby_compiler_rooms.empty?

        @program.walk do |block|
          words = BLOCKS_BETWEEN_LINES[block.kind] or next
          used = room_used_in(block) or next

          raise Refused.not_built_yet(used.made_at, "#{words} that uses the #{used.kind.name} objects the game keeps in a room,")
        end
      end

      # Each room of many slots this build made (ObjectRoom).
      def object_rooms = @ruby_compiler_rooms.values

      # Each room whose size the game's `rooms:` setting did not give, which the build warns of
      # (IR::Guardrails::Checks::ObjectRoomGuessed).
      def guessed_object_rooms = object_rooms.reject { |room| @ruby_compiler_settings.rooms.key?(room.kind.name) }

      # The number of the pass the game is on, which the rooms keep to tell an object made or let
      # go of in this pass (ObjectRoom): a variable that goes up by one at the top of each pass of
      # the game loop, made the first time a room needs it.
      def room_pass_number(place)
        return @ruby_compiler_pass if @ruby_compiler_pass
        if @ruby_compiler_pass_starts.empty?
          raise Refused.not_built_yet(place, "An object made as the game plays and kept past the pass, in a game whose " \
                                             "per-frame code is outside a `game_loop`,")
        end

        refuse_second_game_loop!(place)
        @ruby_compiler_pass = var(reserve_free_variable_name(:object_room_pass), 0)
        @ruby_compiler_pass_starts.each { |mark| record_at(mark) { @ruby_compiler_pass.increase!(1) } }
        @ruby_compiler_pass
      end

      # Records what the block records before the game starts, once, in the order given: the lists
      # of a room and the objects setup made that start in it.
      def record_at_boot
        mark = statement_mark
        answer = yield
        take_statements_since(mark).each { |statement| at_boot(statement) }
        answer
      end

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

      # The room whose lists +block+, or a routine it calls, reads or writes, or nil.
      def room_used_in(block)
        routines = IR::Reach.routines_called_from(@program, [block])
        bodies = [block, *@program.walk.select { |node| node.kind == :func && routines.include?(node.name) }]
        names = bodies.flat_map { |body| body.walk.select { |node| %i[list_get list_set].include?(node.kind) }.map(&:name) }
        object_rooms.find { |room| names.any? { |name| room.list?(name) } }
      end

      # Builds every routine, and then what a full room does, which reads every room the game's lines
      # made (RoomSearch): its routines are built by the second call.
      def emit_bodies(...)
        super
        super if RoomSearch.emit_full_room_code!(self, object_rooms)
      end

      # Where a pass of the game loop starts: the rooms' pass number goes up there.
      def mark_pass_start
        @ruby_compiler_pass_starts << statement_mark
        return unless @ruby_compiler_pass

        refuse_second_game_loop!(object_rooms.first.made_at)
        @ruby_compiler_pass.increase!(1)
      end

      # Refuses a second `game_loop` in a game whose objects live in a room: the pass number goes up
      # at the top of each pass of the one loop, and a second would count passes of its own while
      # what the first let go of may still be held.
      def refuse_second_game_loop!(place)
        return unless @ruby_compiler_pass_starts.size > 1

        raise Refused.not_built_yet(place, "A second `game_loop` in a game whose objects live in a room")
      end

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
