# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Ruby's order of evaluation, mixed into Walk: a played value is what it was at the moment Ruby
    # worked it out, however late the game reads it.
    #
    # A read of a played place gives the place's handle, and a handle is read where the statement
    # that uses it runs, not where the walk met it. Ruby reads `x` in `x + (x += 1)` before the
    # right side changes it, and an Array keeps what its items were when it was made. So a played
    # value that waits for a later use is Taken: kept with where the build stood when Ruby worked it
    # out (a statement mark). When it is used (#settled), the statements recorded since are read.
    # If none of them can write what the value reads, the handle is still right and costs nothing
    # more. If one can, the value is copied into a hidden variable at the mark, where Ruby read it,
    # and the use reads the copy.
    #
    # ### How the walk knows nothing wrote it
    #
    # From what it recorded, never from how the line is spelled: the value's tree names the
    # variables it reads, and the lists of rooms of objects (IR::Unchanging.reads), and each
    # statement recorded since the mark is proven to leave them alone, or the copy is made
    # (IR::Unchanging.reads_left_alone_by?). A call of a routine, a wait, or a value that reads
    # anything else (a button, a list of the game's own) has no proof, so it keeps a copy. A use
    # inside a loop the game runs, opened after the value was taken, keeps a copy too: the rounds
    # after the first run statements the walk has not recorded yet. A copy made once is the value's
    # from then on.
    #
    # Method: our own. Marks of when Ruby read a value. A-normal form (Flanagan and others, 1993)
    # names each value as it is made (docs/research/ruby-compiler-prior-art.md, 6).
    module Order
      # A played value as Ruby took it, waiting for its use. +mark+ is where the build stood
      # (Builder#statement_mark), +loops+ the loops open then (Loops::Frame).
      class Taken
        attr_reader :value, :mark, :loops
        attr_accessor :copy

        # What the value is a slot of, so that copies of the slots of two kinds of object read at
        # one line are known apart.
        attr_accessor :slot_kind

        # The pool of Arrays that the value is where a row of starts, or nil (ArrayPool).
        attr_accessor :pool

        def initialize(value, mark, loops)
          @value = value
          @mark = mark
          @loops = loops
          @copy = nil
        end
      end

      private

      # +value+ as Ruby takes it here: Taken where it is played, and as it is otherwise.
      def taken(value)
        return taken_made(value) if value.is_a?(Kinds::Made) && value.value?
        return with_slot_number_taken(value) if value.is_a?(Kinds::Made) && value.in_room?
        return with_base_taken(value) if value.is_a?(PooledArray)
        return value unless played?(value)
        # A variable of a format routine's own is an object to Ruby, as in a local:
        # `item[place].write_value(0)` changes the variable itself, so a copy of it is never what a
        # use reads.
        return value if UnpackingHandles.routine_variable?(value)

        # It waits for a use, so it is no number thrown away, though the line may leave before the
        # use.
        unused_until_asked(value.is_a?(Kinds::State) ? value.handle : value)
        Taken.new(value, @builder.statement_mark, @loops.dup)
      end

      # +made+, an object kept by value, held by this walk: each played field Taken as it is now,
      # where it is not already, and read through this walk (Kinds::Made#value_of). A field Taken
      # by this walk stays as it was taken.
      def taken_made(made)
        fields = made.fields.transform_values { |held| held.is_a?(Taken) ? held : taken(held) }
        made.copied(fields).tap do |held|
          node = @found.node
          held.settle = ->(field) { settled(field, node) }
        end
      end

      # +made+, an object in a room of many slots, held by this walk: the number of its slot Taken
      # as it is now, where it is not already, and read through this walk. A place the number was
      # read from may be given another object before the walk uses this one.
      def with_slot_number_taken(made)
        index = made.index.is_a?(Taken) ? made.index : taken(made.slot_number)
        index.slot_kind ||= RubyCompiler.class_name(made.room.kind) if index.is_a?(Taken)
        made.with_slot_number(index).tap do |held|
          node = @found.node
          held.settle_index = ->(number) { settled(number, node) }
        end
      end

      # +array+, one of a pool's, held by this walk: where its row starts Taken as it is now, as a slot's number is.
      def with_base_taken(array)
        return array if array.base.is_a?(Integer)

        base = array.base.is_a?(Taken) && array.settle_base.nil? ? array.base : taken(array.start)
        base.pool = array.pool if base.is_a?(Taken)
        array.with_base(base).tap do |held|
          node = @found.node
          held.settle_base = ->(number) { settled(number, node) }
        end
      end

      # +made+, an object kept by value, with every field read now: what is handed to another walk,
      # a method's, which takes it as its own (#taken_made).
      def carried(made)
        return made.with_slot_number(made.slot_number) if made.is_a?(Kinds::Made) && made.in_room?
        return made.with_base(made.start) if made.is_a?(PooledArray)
        return made unless made.is_a?(Kinds::Made) && made.value?

        made.copied(made.fields.keys.to_h { |field| [field, carried(made.value_of(field))] })
      end

      # The value +given+ holds for a use here: a Taken's value, or its copy where something since
      # may have written what it reads. Anything else is as it is.
      def settled(given, node)
        return given unless given.is_a?(Taken)
        return given.copy if given.copy
        return given.value if @reading_live
        return given.value if @builder.shortcuts.proved?(:copies_left_out) { !written_since?(given) }

        copy_taken(given, node)
      end

      # +value+ as it is before a change the line at +node+ makes, which writes the variables and
      # lists +names+: where a played +value+ is worked out from one of them, a copy of it made
      # here. Ruby has a call's arguments before the call changes anything, and a played value is
      # worked out where it is written, which here is after the change has begun.
      def read_before_change(node, value, names)
        return value unless played?(value)

        read = played_nodes(value).any? { |tree| tree.variables_read.intersect?(names) || tree.lists_read.intersect?(names) }
        read ? copy_taken(Taken.new(value, @builder.statement_mark, @loops.dup), node) : value
      end

      # The copy of +given+, a Taken, made where the build stood when it was taken.
      def copy_taken(given, node)
        # What is copied for one line may be several kinds, and a place that holds one of several
        # objects is known of by its name.
        name = choice_of(given.value) ? :taken_object : (or_nil?(given.value) && given.value.array ? :taken_array : :taken)
        name = :"#{name}_slot_of_#{given.slot_kind}" if given.slot_kind
        given.copy = @builder.record_at(given.mark) { copy_read(Kinds::Variable.made(@builder, name, given.value, place(node)), given.value) }
        @builder.note_single_write(given.copy.name) if given.copy.is_a?(DSL::Value) && given.copy.node.kind == :var_ref
        # A copy is read as what it was copied from was (Places#mark_promoted).
        @builder.mark_promoted(given.copy, @builder.promoted_sources(given.value))
        given.pool&.note_root(given.copy.name)
        note_copy_below(given)
        note_copy_origin(given)
        given.copy
      end

      # A copy of a number the tree proves is a place in an Array (PerFrameVerbs#place_below) is one
      # too: the copy is only ever set from that number, so it keeps the proof where its tree is out
      # of sight.
      def note_copy_below(given)
        value = given.value
        copy = given.copy
        return unless value.is_a?(DSL::Value) && copy.is_a?(DSL::Value) && copy.node.kind == :var_ref

        below = @builder.place_below(value)
        @builder.note_places_below(copy.node.name, below) if below
      end

      # A copy of a number that may be nil reads the same place as what it was copied from, as far
      # as a test of nil that noted one says of the other (NilCalls#same_place?).
      def note_copy_origin(given)
        return unless given.value.is_a?(Kinds::OrNil) && given.copy.is_a?(Kinds::OrNil) && given.value.handle.handle?

        (@copy_origins ||= {})[given.copy.handle.name] = copy_origin(given.value.handle) || given.value
        (@copies_taken ||= {})[given.copy.handle.name] = given
      end

      # The name of the variable that +handle+ is a copy of, taken as far back as copies go, or its
      # own.
      def copy_origin_name(handle) = copy_origin(handle)&.handle&.name || handle.name

      # What +handle+ is a copy of, taken as far back as copies go: nil where it is no copy.
      def copy_origin(handle) = @copy_origins&.fetch(handle.name, nil)

      # Where the build stood when +handle+, a copy, was read from what it is a copy of.
      def copy_mark(handle) = @copies_taken&.fetch(handle.name, nil)&.mark

      # Is +value+ a copy of a place that may have been written since, so that it holds what the
      # place held before?
      def older_than_origin?(value)
        return false unless value.handle.handle? && (taken = @copies_taken&.fetch(value.handle.name, nil))

        written_since?(taken) || older_than_origin?(taken.value)
      end

      # What +variable+, a copy of +value+, gives: one of several objects, where +value+ is known to
      # be one of fewer than the variable may hold, is one of those.
      def copy_read(variable, value)
        choice = choice_of(value) or return variable.read

        held = Kinds::Choice.new(variable.handle, choice.members, source: choice.source)
        or_nil?(value) ? Kinds::OrNil.new(:choice, variable.handle, choice: held) : held
      end

      # What +block+ gives, with no copy made: a verb that goes on reading its number each frame
      # reads the game's number itself, where a copy made once would show it as it was.
      def reading_live
        was = @reading_live
        @reading_live = true
        yield
      ensure
        @reading_live = was
      end

      # May a statement recorded since +taken+ was taken have changed what it reads? A caller that
      # leaves out no copy for the answer passes a line that places a sprite or a background too
      # (+placing+, IR::Unchanging::PLACING).
      def written_since?(taken, placing: false)
        return true if @loops.any? { |frame| frame.played && taken.loops.none? { |each| each.equal?(frame) } }

        since = @builder.recorded_after(taken.mark)
        return true if since.nil?
        return false if since.empty?

        reads = played_nodes(taken.value).map { |node| IR::Unchanging.reads(node) { |list| @builder.compiled_list?(list) } }
        reads.any?(&:nil?) || @builder.on_way_here(since).any? { |statement| reads.any? { |each_reads| !IR::Unchanging.reads_left_alone_by?(statement, each_reads, placing: placing) } }
      end

      # The IR trees a played value is worked out by.
      def played_nodes(value)
        case value
        when Kinds::OrNil, Kinds::Mixed then value.nodes
        when Kinds::State, Kinds::Choice, Kinds::Words then [value.handle.node]
        else [value.node]
        end
      end

      # What an assignment gives: the place it wrote, read, where +given+ is played (Ruby's answer
      # is what the place holds now, and the written tree may read the place itself), and +given+
      # where it is known. A place that may hold nil does not, from here, where +given+ is not nil.
      def assigned(variable, given)
        note_written(variable, given) unless given.nil? || or_nil?(given)
        played?(given) ? narrowed(variable.read) : given
      end

      # +variable+ was given +given+, a value that is not nil.
      def note_written(variable, given = nil)
        held = variable.read_after(given)
        note_present(held) if held
        variable
      end
    end
  end
end
