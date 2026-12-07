# frozen_string_literal: true

require "digest"

module VBlank
  module Original
    # Which slots a part of an unpacking routine reads and writes, by name, recorded as the part is
    # built (SlotBytes#record_read, #record_write): what tells UnpackingParts which parts read what
    # another wrote.
    class SlotUses
      attr_reader :read, :written

      def initialize
        @read = Set.new
        @written = Set.new
      end

      def record_read(name) = @read << name
      def record_write(name) = @written << name

      # Forgets every read and write recorded, for a build made again from the start.
      def clear
        @read.clear
        @written.clear
      end
    end

    # An unpacking's program names a game variable that its own build did not make
    # (BuiltNames#refuse_outside_variables!).
    class OutsideVariableError < BuildError; end

    # The variables one build of an unpacking routine made (Builder#unpacking_program records
    # them): every one, which part's block made each, and which the build made unique
    # (Builder#unique_names). +whole+ is the whole routine's BuiltNames, for a build of one part
    # alone: which part made a variable there.
    class BuiltNames
      attr_reader :variables, :unique_names

      def initialize(whole: nil)
        @whole = whole
        @variables = Set.new
        @unique_names = Set.new
        @parts_by_variable = {}
      end

      # The part +part+'s block made the variables +names+ as it ran.
      def record_made_by(part, names) = names.each { |name| @parts_by_variable[name] ||= part }

      # Forgets what every build recorded, for a build made again from the start.
      def clear
        @variables.clear
        @unique_names.clear
        @parts_by_variable.clear
      end

      def record_build(variables:, unique_names:)
        @variables.merge(variables)
        @unique_names.merge(unique_names)
      end

      # The part that made the variable +name+ in this build, or nil where no part's block did.
      def part_that_made(name) = @parts_by_variable[name]

      # Refuses a build that reached a variable another build made. A game variable belongs to the
      # build that made it: an object's instance variable, or a Ruby local, keeps the variable it
      # was first given, and a later build that reaches the same object or local uses that one
      # rather than making its own. Its writes are recorded in the build that made it, and its
      # reads name a variable this build never declared, which every backend reads as nothing. So
      # the unpacking is not the routine the game wrote: an object the game made before its data
      # pack, or one part's object reached from another part built alone, whose cache entry would
      # then keep a stale pack. The reads show in the program, and only a read can change a slot,
      # so they are what is looked for. +program+ is this build's, of the parts +parts+.
      def refuse_outside_variables!(program, parts)
        outside = IR::Reach.variables(program) - IR::Reach::FRAME_VARIABLES - @variables.to_a
        return if outside.empty?

        name = outside.first
        part = (parts.first if parts.length == 1 && @whole)
        maker = @whole&.part_that_made(name)
        raise OutsideVariableError, outside_variable_message(name, part, maker == part ? nil : maker)
      end

      # Refuses +names+, the variables part +part+'s program names, where another part made one. In an unpacking on
      # the plain Ruby compiler, a local or a field of setup that two parts use is a variable of the part that used it
      # first, and the other part made alone would start it from setup's value, not the first part's: the program
      # is the same both ways, so PartPrograms cannot tell. The building blocks' own names, and the copies a step
      # makes and reads back before it ends, carry nothing from one part to the next.
      def refuse_names_of_other_parts!(part, names)
        name = names.find do |each|
          made_by = @parts_by_variable[each]
          made_by && made_by != part && !each.match?(UnpackingParts::BUILDING_BLOCK_NAME) &&
            !each.start_with?(IR::Build::KEPT_VARIABLE_PREFIX)
        end
        raise OutsideVariableError, outside_variable_message(name, part, @parts_by_variable.fetch(name)) if name
      end

      private

      def outside_variable_message(name, part, maker)
        user = part ? "Part :#{part} of the data pack's unpacking" : "The data pack's unpacking"
        reached = "#{user} uses the game variable :#{name}"
        if maker
          "#{reached}, and part :#{maker} made it. The build makes each part on its own, so two parts " \
            "cannot keep a number in one object or one Ruby local. To give a number to a later part, write " \
            "it into a slot in part :#{maker}. Then read that slot in part :#{part}."
        else
          "#{reached}, and an object or a Ruby local from outside the unpacking keeps it. The build makes " \
            "the unpacking on its own, so the unpacking must make the objects and locals that keep its " \
            "numbers. Make that object or local inside the `slots.fill_from_copy` block that uses it."
        end
      end
    end

    # The whole routine's build, which the parts built alone are held to (Builder::DataPacks#unpacking_parts):
    # its Unpacking, its BuiltNames, and its PartPrograms.
    WholeRoutine = Data.define(:unpacking, :names, :programs)

    # A part of an unpacking routine builds another program alone than after the parts before it
    # (PartPrograms#refuse_part_built_apart!).
    class PartBuiltApartError < BuildError; end

    # What each part of an unpacking routine put in one build's program, recorded as the part's
    # block runs (Builder::DataPacks#unpacking_program): the statements it added to the program and
    # the routines it declared. A part's cache entry
    # is keyed on its program built alone (UnpackingParts#key_source), and that is only the part
    # the whole routine plays if the part builds the same both ways.
    #
    # Why it can build another way. A part's block is Ruby, run as the routine is built. Ruby one
    # block leaves for another (an instance variable of the builder, an object both reach) is
    # there when the whole routine is built and not when the part is built alone. The programs
    # are what such Ruby changes, so they are what is compared: Ruby both blocks reach that makes
    # no difference to a program is no fault.
    #
    # The names a build makes unique (Builder#unique_names) start again in each build, so each is
    # written as the order it first comes in, and the building blocks' own declarations
    # (UnpackingParts::BUILDING_BLOCK_NAME) are left out, since the first part to need one makes
    # it, whichever that is. A variable's start is left out too: the whole program sets one at
    # power-on where two parts name it and a part's own program need not, so it is not the part's.
    # So a start chosen by such Ruby is not seen.
    class PartPrograms
      def initialize
        @statements = {}
        @functions = {}
      end

      # The variables the part +part+ names in +program+, once it is finished: in the statements it added, and in the
      # routines it declared.
      def names_of(part, program)
        functions = program.children.select { |node| node.kind == :func && @functions.fetch(part).include?(node.attrs[:name]) }
        [*@statements.fetch(part), *functions].flat_map { |node| IR::Reach.variables(node) }.uniq
      end

      # Forgets what every part put in, for a build made again from the start.
      def clear
        @statements.clear
        @functions.clear
      end

      # The part +part+'s block added +statements+ (IR nodes, in order) to the program's top and
      # declared the routines named +functions+.
      def record_part(part, statements:, functions:)
        @statements[part] = statements
        @functions[part] = functions
      end

      # The text of what the part +part+ put in +program+, once the program is finished, with
      # +unique_names+ those the build made unique.
      def text_of(part, program, unique_names)
        kept = program.children.to_set(&:object_id)
        # A statement the program no longer holds is none of the part's: finishing the program leaves out a copy
        # nothing needed (Builder#drop_unneeded_field_copies), after the part's statements were recorded.
        own = @statements.fetch(part).select { |node| kept.include?(node.object_id) && !building_block_node?(node) }
        own += program.children.select do |node|
          node.kind == :func && @functions.fetch(part).include?(node.attrs[:name]) && !building_block_node?(node)
        end
        in_order_of_first_use(own.map { |node| IR::Dump.source(node) }.join("\n"), unique_names)
      end

      # Refuses a part that builds another program alone (+alone+, the PartPrograms of its build
      # alone, of +alone_program+) than in the whole routine (this, of +whole_program+). Each
      # program comes with the names its build made unique.
      def refuse_part_built_apart!(part, whole_program, whole_unique, alone, alone_program, alone_unique)
        return if text_of(part, whole_program, whole_unique) == alone.text_of(part, alone_program, alone_unique)

        raise PartBuiltApartError,
              "Part :#{part} of the data pack's unpacking is made another way when it is made alone than after " \
              "the parts before it. Ruby that an earlier part leaves as it is made, such as an instance variable, " \
              "changes how part :#{part} is made. The cache keeps each part on its own, so part :#{part} would " \
              "keep stale bytes. To give a number to a later part, write it into a slot in the earlier part. " \
              "Then read that slot in part :#{part}."
      end

      private

      # The kinds of node that declare what their name names, rather than use it.
      DECLARING_KINDS = %i[list_new table func].freeze

      # A declaration of the building blocks' own, which the first part to need it makes.
      def building_block_node?(node)
        name = node.attrs[:name]
        DECLARING_KINDS.include?(node.kind) && name.is_a?(Symbol) && name.match?(UnpackingParts::BUILDING_BLOCK_NAME)
      end

      # +text+ with each of +unique_names+ in it written as the order it first comes in.
      def in_order_of_first_use(text, unique_names)
        order = {}
        text.gsub(/:(\w+)/) do |written|
          name = Regexp.last_match(1).to_sym
          unique_names.include?(name) ? ":unique_#{order[name] ||= order.length}" : written
        end
      end
    end

    # The parts of an unpacking routine (`slots.fill_from_copy :music do ... end`, one block a
    # part), as the pack cache keeps them apart (PackCache#pack). Each part is built once more as
    # a program of its own, the slots copied as they are and that part alone, to learn what it
    # reads and writes; the parts are then played as programs of the parts asked for and nothing
    # else (#unpacking_of), which run in the order the game gave them, as the whole routine does.
    #
    # What a part needs before it (#inputs_of). A part reads only the copy, the slots and the
    # variables, lists and routines it names. So it needs an earlier part played before it when
    # that part writes a slot it reads or writes too (SlotUses), or names a variable, list, table
    # or routine it names too (+names+). The second is conservative: two parts that each set a
    # variable of the same name before reading it need nothing of each other, and are played
    # together all the same.
    #
    # A name means one thing to two parts only where the whole routine would mean one variable by
    # it. Each part is built alone, so names the build makes unique, by a counter or by taking a
    # free name (Builder#unique_names: a `repeat`'s index, the hidden copy of a picked value, the
    # variable of a plain-Ruby local or of an object's instance variable), start again in each
    # part. Two parts that each made one are not sharing it: the whole routine, built together,
    # names the second another way (`ticks_2`). A name one part made unique and another spelled
    # still counts, as the whole routine may mean one variable by it. The console the program is
    # built for, and the building blocks' own names (BUILDING_BLOCK_NAME), are left out too, or
    # every part would need every other.
    #
    # A part is played with all it needs, so the slots it writes are those the whole routine
    # writes, byte for byte. The cost is that a part changed alone plays again what it reads from
    # too, though that part's slots are in the cache.
    #
    # What is refused rather than missed. Only what the program holds is looked at, so a part that
    # hands anything to another must hand it through a slot. Three other ways are refused as the
    # routine is built: a part built alone that reads a game variable another part's object or
    # local keeps (BuiltNames#refuse_outside_variables!); a part whose program built alone is not
    # what it put in the whole routine's, which Ruby the blocks share does (an instance variable set
    # in one block, read in the next: PartPrograms#refuse_part_built_apart!); and the count of bytes
    # done (CopyReader#bytes_done) read after the first part, since it runs on from one part to the
    # next (UnpackingPartBuilding#refuse_bytes_done_in_later_part!). What is still not seen is Ruby
    # that changes only a variable's start, and Ruby kept between builds outside the game's blocks.
    #
    # What a part's cache key is made of (#key_source): the program of the part built alone, for each
    # part played to make it (#played_for), as digests of each one's text as the pack cache keys a
    # program (PackCache.program_source). A part's blocks
    # run as the same DSL calls however many parts are built with them, so the program of a part
    # and those it needs changes only when one of their programs alone does. Building that program
    # for each part's key instead built a port's routine again for every part, and for a port of
    # many parts that cost more than playing it.
    class UnpackingParts
      # A part: its name, the slot names it reads and writes (Sets), the names of variables, lists,
      # tables and routines it names besides the building blocks' (#names_in), which of those its
      # build made unique (Builder#unique_names), and a digest of its program built alone
      # (#key_source).
      Part = Data.define(:name, :read, :written, :names, :unique_names, :program_digest)

      # The building blocks' own names (Messages::MadeNames' :unpacking_part): the same in every
      # part, and carrying nothing from one to the next, since each call sets their state before it
      # reads it.
      BUILDING_BLOCK_NAME = Messages::MadeNames::PATTERNS.fetch(:unpacking_part)

      # +parts+ (each a Part) in the order they run; +make_unpacking+ makes the Unpacking of a
      # list of part names, playing those parts in the order they run and no others. +whole+ is the
      # Unpacking of every part, where the caller has built it already, so it is not built again.
      def initialize(parts:, make_unpacking:, whole: nil)
        @parts = parts
        @make_unpacking = make_unpacking
        @unpackings = whole ? { names => whole } : {}
      end

      # The digest of a part's program built alone (+program+): what its Part keeps for #key_source.
      def self.program_digest(program) = Digest::SHA256.hexdigest(PackCache.program_source(program))

      # Every name +program+ holds of a variable, list, table or routine, but the building blocks'
      # (BUILDING_BLOCK_NAME): the operands its kinds declare as names (IR::Node#named_operands). The
      # program's root is left out: its names are the console and variant the build is for, the
      # same in every part and no state of the game's.
      def self.names_in(program)
        program.walk.each_with_object(Set.new) do |node, names|
          next if node.category == :root

          node.named_operands.each do |field, value|
            next unless node.class.tags[field] == :name && value.is_a?(Symbol) && !value.match?(BUILDING_BLOCK_NAME)

            names << value
          end
        end
      end

      # The names of the parts, in the order they run.
      def names = @parts.map(&:name)

      # The parts that must be played before the part +name+ for it to write what the whole
      # routine writes: those it needs, and all they need, in the order they run.
      def inputs_of(name)
        needed = Set.new
        waiting = [name]
        until waiting.empty?
          part = part_named(waiting.pop)
          earlier_parts(part).each do |earlier|
            waiting << earlier.name if needs?(part, earlier) && needed.add?(earlier.name)
          end
        end
        names.select { |each| needed.include?(each) }
      end

      # The parts played to make the slots of the parts +wanted+: each of them, and every part they
      # need (#inputs_of), in the order they run.
      def played_for(wanted)
        played = wanted.flat_map { |name| [name, *inputs_of(name)] }.to_set
        names.select { |name| played.include?(name) }
      end

      # The Unpacking playing the parts +played+ (names, in the order they run) and no others.
      def unpacking_of(played) = @unpackings[played] ||= @make_unpacking.call(played)

      # The text a part's cache key holds for the programs that make its slots: each part played
      # to make them (#played_for), in the order they run, by name and the digest of its program
      # built alone. A change to any of them changes it.
      def key_source(name)
        played_for([name]).map { |each| "#{each} #{part_named(each).program_digest}\n" }.join
      end

      # The names of the slots whose bytes in the pack are what the part +name+ wrote: those it is
      # the last part to write, in the pack's order of its record. A slot a later part writes too
      # is left out, since a run of both holds only the later part's bytes. Which slots these are
      # depends on the parts after it, so the part's key holds them (PackCache#part_entry_path).
      def slots_of(name) = part_named(name).written.select { |slot| last_writer_of(slot) == name }.sort

      # The name of the last part that writes the slot +slot_name+, or nil where no part does.
      def last_writer_of(slot_name) = @parts.reverse.find { |part| part.written.include?(slot_name) }&.name

      private

      def part_named(name) = @parts.find { |part| part.name == name }

      def earlier_parts(part) = @parts.take(@parts.index(part))

      def needs?(part, earlier)
        earlier.written.intersect?(part.read | part.written) || !shared_names(part, earlier).empty?
      end

      # The names +part+ and +earlier+ mean one thing by: those both name, but those each one's build
      # made unique, which built together would have been two names.
      def shared_names(part, earlier) = (earlier.names & part.names) - (earlier.unique_names & part.unique_names)
    end
  end
end
