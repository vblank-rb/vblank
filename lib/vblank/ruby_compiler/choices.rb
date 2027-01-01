# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The places that hold one of several objects, of several classes or that no room holds, and the one
    # number each object is kept as there (Kinds::Choice).
    #
    # ### One numbering for the whole game
    #
    # A part setup made has one number, and a room has one for each of its slots, one after another, so
    # any place can be given what any other holds. nil is below nought, the number of none. A number
    # before each room is no object's, which is what nil's slot in a room (Kinds::OrNil::NIL_SLOT) comes to.
    # So which class an object is of is a comparison with a range's end, and which object it is a comparison
    # of two numbers.
    #
    # ### Which places, and what each may hold
    #
    # A build notes each object given to each place (#note_given) and which place's object went into which
    # (#note_flow), and both are read when it ends (#decide!), whatever order the lines were walked in. A
    # place given objects of two classes is a choice, and so is one given several of one class that no
    # room holds. Objects of one class that a room can hold are slots of it, as they are in a place
    # that never holds another class. The game is built again knowing the choices and what each may hold
    # (Places::ChoicePlace, Places::ChoiceMember), since code walked before took the place otherwise.
    #
    # Method: points-to analysis by inclusion (Andersen, 1994), over what the walk notes
    # (docs/research/ruby-compiler-prior-art.md, 3).
    class Choices
      # A part setup made, which any name may reach, and its number.
      Part = Data.define(:object, :first) do
        def kind = object.class
        def room = nil
        def object_at(_handle) = object
        def one_number? = true
      end

      # A room, the number of whose first slot is +first+.
      Slots = Data.define(:room, :first) do
        def kind = room.kind
        def object = nil
        def object_at(handle) = Kinds::Made.in_room(room, slot_at(handle))
        def one_number? = false

        # The number of the slot that +handle+, one of the room's numbers, is of. An object named and asked nothing is
        # no number thrown away.
        def slot_at(handle) = first.zero? ? handle : (handle - first).tap(&:discard!)
      end

      # nil, beside others where a test asks of all a place may hold.
      None = Data.define(:first) do
        def kind = NilClass
        def room = nil
        def one_number? = true
      end

      NONE = None.new(first: Kinds::OrNil::NIL_SLOT)

      # What a place is given, as it is known from one build of the game to the next: a room's object or one kept by
      # value, by the name of its class, or a part, by how it is reached (Places#part_key).
      InRoom = Data.define(:kind_name)
      ByValue = Data.define(:kind_name)
      APart = Data.define(:key)

      def initialize(builder, places)
        @builder = builder
        @places = places
        @given = Hash.new { |hash, site| hash[site] = [] }
        @flows = Hash.new { |hash, site| hash[site] = [] }
        @undecided = []
        @rooms_wanted = []
        @unmade = []
        @unmade_readers = {}
        @found_choices = []
        @read_after_calls = []
        @first_asked = {}
        @found_before = nil
        @loop_rounds = LoopRounds.new
        @given_lines = GivenLines.new(places)
        @line_hashes = {}
        @parts = {}.compare_by_identity
        @slots = {}.compare_by_identity
        @next = 0
      end

      # Is the place at +site+ a choice in this build?
      def choice?(site) = !site.nil? && @places.choice?(site)

      # The place at +site+, no choice in the builds before, is kept as one in this build.
      def note_undecided(site) = @undecided << site

      # The place at +site+ is a choice from the next build on, whatever it is found to hold: this build took it for
      # something else and left a write of it out, or took it as nil before it met what it is given.
      def note_choice_found(site) = @found_choices << site

      # The place +variable+ (Kinds::NilVariable) holds a handle that a routine gave it, and the
      # routine read it after a call it made. What the call gave it is asked once every line is
      # walked (#decide!).
      def note_read_after_call(variable) = @read_after_calls << variable

      # A place is read from here on as one that holds one of several objects, in a build that took it for something else
      # (Kinds::Variable#stand_in!). What the build finds after, beside which places are written and what each is given, may
      # be of lines that no build that knows the place walks so: it is left to the next to find (#found).
      def note_stand_in = @found_before ||= @places.written.dup

      # Of what this build found (Places#written), what the next is to know.
      def found = @found_before ? @found_before | @places.written.select { |key| Places::STANDING_FACTS.any? { |kind| key.is_a?(kind) } } : @places.written

      def stood_in? = !@found_before.nil?

      # The place at +site+ needs the objects of +kind+ in a room, unless it is found to be a choice: it keeps a copy of
      # a part whose fields the game changes by another name, or is given a part beside an object kept by value.
      def note_room_wanted(site, kind) = @rooms_wanted << [site, kind]

      # Is a place one that this build found to be a choice, where it may hold a part of the class +kind+, and none other
      # of its objects?
      def new_choice_of_part?(kind, known)
        @found.any? do |site, held|
          !known.include?(Places::ChoicePlace.new(site: site)) && parts_among(held).any? { |object| object.instance_of?(kind) } &&
            held.none? { |each| !each.is_a?(APart) && each.kind_name == RubyCompiler.class_name(kind) }
        end
      end

      # The member +object+, a part setup made, is.
      def part(object)
        @parts[object] ||= Part.new(object: object, first: @next).tap { @next += 1 }
      end

      # The member the objects of +room+ are.
      def slots(room)
        @slots[room] ||= begin
          first = @next.zero? ? 0 : @next + 1
          @next = first + room.capacity
          Slots.new(room: room, first: first)
        end
      end

      # Runs the block, a walk the build takes back (Rehearsal): what it asked for or found missing
      # is asked again by the walk that stays.
      def while_rehearsing
        asked = @first_asked.dup
        unmade = @unmade.dup
        readers = @unmade_readers.dup
        yield
      ensure
        @first_asked = asked
        @unmade = unmade
        @unmade_readers = readers
      end

      # The members the place at +site+ may hold, by number, as far as the builds before and this
      # one have seen. The block is given the Hashes left out, where there are any.
      def members_at(site, pass_local: false)
        held = held_at(site)
        held.each { |known| make_stand_in(known) if unmade_hash?(known) }
        # A place made in the pass is given its object in the pass: a Hash whose literal the walk
        # has not met yet is not what it holds, unless a loop brings it round (LoopRounds).
        left_out = pass_local ? held.select { |known| unmade_hash?(known) } : []
        yield left_out if block_given? && !left_out.empty?
        members = (held - left_out).filter_map { |known| member(known) }.uniq(&:first).sort_by(&:first)
        @first_asked[site] ||= members if left_out.empty?
        members
      end

      # The lines that give a place what it holds, for a refusal to name.
      attr_reader :given_lines

      # The loops the game plays that the walk is inside.
      attr_reader :loop_rounds

      # A line of a loop read a name without the Hash at +known+, and a line below in the loop may
      # have made it: the next build makes it before the read, with the keys it has here.
      def note_read_before_made(known)
        hash = @places.part_at(known.key) or return
        site = @builder.hash_made_site(hash)
        refuse_missed_hash!(site[2]) unless hash.each_value.all? { |item| plain_item?(item) }

        @places.note_found(Places::LoopHash.new(path: known.key, site: site, items: hash.to_a.map(&:freeze).freeze))
      end

      # The one Hash that stands for what the literal known by +site+ makes, given the items of
      # +hash+. Its variables are those of the literal's line (KnownHashes#start_made_hash_items), so
      # it has one number too: for a walk taken back and done again, and for a line of a loop that
      # reads it above the literal.
      def line_hash(site, hash)
        kept = (@line_hashes[site] ||= hash)
        kept.equal?(hash) ? hash : kept.replace(hash)
      end

      # Is +known+ a Hash a literal makes, which the walk has not reached?
      def unmade_hash?(known) = known.is_a?(APart) && known.key.first.to_s.start_with?("hash_made_on_line_") && @places.part_at(known.key).nil?

      # The members the place at +site+ holds, for a write to count rooms by. A handle that a
      # scene or `func` body makes, and the walk has not reached, is left out where no room is
      # among the others. Nothing is counted for a handle, so the write does not wait for it.
      # The body that reads it later is what asks for it (#note_unmade).
      def members_at_write(site)
        held = held_at(site)
        unmade = held.select { |known| known.is_a?(APart) && unmade_kind?(known.key) && @places.part_at(known.key).nil? }
        return members_at(site) if unmade.empty?

        members = (held - unmade).filter_map { |known| member(known) }.uniq(&:first).sort_by(&:first)
        members.any?(&:room) ? members_at(site) : members
      end

      # Is the part at +key+ one a line makes while the game is walked: a handle a scene or `func`
      # body makes, or a Hash a literal makes (KnownHashes#start_made_hash_items)?
      def unmade_kind?(key) = key.first == :body || key.first.to_s.start_with?("hash_made_on_line_")

      # +value+ is given to the place at +site+, at +place+.
      def note_given(site, value, place)
        case value
        when Kinds::OrNil
          held = value.choice || value.room || value.made
          note_given(site, held, place) if held
          note_flow(site, value.source) if value.source
        when Kinds::Choice
          value.source ? note_flow(site, value.source) : value.members.each { |each| add(site, each.room ? InRoom.new(kind_name: RubyCompiler.class_name(each.kind)) : known_part(each.object, place)) }
        when ObjectRoom then add(site, InRoom.new(kind_name: RubyCompiler.class_name(value.kind)))
        when PoolRoom
          raise Refused.not_built_yet(place, "#{value.kind_words.sub(/\Aa/, 'A')} of an Array drawn as sprites, kept in a place that " \
                                             "lasts past the pass beside other objects,")
        when Kinds::Made
          note_flow(site, value.source) if value.source
          # One of a class with no name is in no room, and so is in no choice.
          return if RubyCompiler.class_name(value.kind).nil?

          add(site, value.in_room? ? InRoom.new(kind_name: RubyCompiler.class_name(value.kind)) : ByValue.new(kind_name: RubyCompiler.class_name(value.kind)))
        when nil then nil
        else
          add(site, held_by_value?(value) ? ByValue.new(kind_name: RubyCompiler.class_name(value.class)) : known_part_or_room(value, place))
        end
      end

      # What the place at +from+ holds goes into the one at +site+.
      def note_flow(site, from)
        @flows[site] << from unless site == from || @flows[site].include?(from)
      end

      # Is +value+ a record setup made, which no line can change (a Data, or a frozen Struct), so
      # that every name for it is the same as a copy of it and the place may keep it as its fields,
      # as it keeps the records read from an Array?
      def held_by_value?(value)
        Kinds::MadeVariable.record_value?(value) && !@builder.room_class?(value.class) && !RubyCompiler.class_name(value.class).nil?
      end

      def known_part_or_room(value, place)
        @builder.room_class?(value.class) ? InRoom.new(kind_name: RubyCompiler.class_name(value.class)) : known_part(value, place)
      end

      # What this build found of every place, for the next: those that are choices, with what each may hold.
      def decide!
        @found = {}
        @read_after_calls.uniq.each(&:become_choice_if_calls_give_another!)
        @unmade.each { |known| (made = @places.part_at(known.key)) && walk_reader_later_or_refuse(known, made) }
        [*@given.keys, *@flows.keys].uniq.each do |site|
          held = held_at(site)
          note_choice(site, held) if choice?(site) || choice_needed?(site, held)
        end
      end

      # The classes whose objects are in a room because a place holds several, noted for the next build. Asked once a
      # build found nothing else: what a build took as a part may be a place the game changes, which keeps its object by
      # value and needs no room.
      def decide_rooms!
        @undecided.each { |site| needs_room(held_at(site)) unless choice?(site) || @found.key?(site) }
        @rooms_wanted.each { |site, kind| note_room_class(RubyCompiler.class_name(kind)) unless (choice?(site) || @found.key?(site)) && @found.fetch(site, []).none?(ByValue) }
      end

      # A build that settles has left out nothing: each write it would have left out, each place it would have taken as
      # nil, and all that each place may hold, is known of from the start by then.
      def refuse_writes_left_out!
        left_out = [*@found_choices.reject { |site| choice?(site) }, *@rooms_wanted, *@first_asked.reject { |site, members| members.size == members_at(site).size }.keys]
        raise IR::InvariantError, "a build settled that did not know of #{left_out.first.inspect}" if left_out.any?
      end

      # --- tests of which member a number is ---

      # Is the number +handle+ holds, one of +members+ (by number), one of +asked+? True or false where every
      # one is or none, and otherwise a test.
      def among(handle, members, asked)
        chosen = members.map { |each| asked.any? { |other| other.first == each.first } }
        return chosen.first if chosen.uniq.size <= 1

        runs = chosen.each_index.chunk_while { |one, other| chosen[one] == chosen[other] }.select { |run| chosen[run.first] }
        node = runs.map { |run| run_node(handle, members, run) }.reduce { |one, other| IR::Build.binop(:or, one, other) }
        DSL::Condition.new(@builder, node)
      end

      # Runs the block for each room among +members+, handed the room and the number of a slot of it, where the
      # number +handle+ is one of its slots'.
      def each_room_slot(handle, members, may_be_nil: false)
        all = may_be_nil ? [NONE, *members] : members
        members.select(&:room).each do |each|
          test = among(handle, all, [each])
          test.open_branch if test.is_a?(DSL::Condition)
          begin
            yield each.room, each.slot_at(handle)
          ensure
            @builder.close_branch if test.is_a?(DSL::Condition)
          end
        end
      end

      # The number a place that holds one of several keeps for +value+.
      def kept_number_of(value)
        number = number_of(value)
        value.is_a?(Kinds::OrNil) && value.room ? number_or_none(value, number) : number
      end

      # +value+, whose number is +number+, is held by one more place that lasts past the pass.
      def hold!(value, number, by:)
        case value
        when Kinds::Made then value.room.hold!(slots(value.room).first.zero? ? number : value.slot_number, by: by)
        when Kinds::Choice then each_room_slot(number, value.members) { |room, slot| room.hold!(slot, by: by) }
        when Kinds::OrNil
          members = value.choice ? value.choice.members : [slots(value.room)]
          each_room_slot(number, members, may_be_nil: true) { |room, slot| room.hold!(slot, by: by) }
        end
      end

      # +number+, that of +value+, an object of a room or nil, as a place that holds one of several keeps it.
      def number_or_none(value, number)
        return number unless number.is_a?(DSL::Value) && !slots(value.room).first.zero?

        kept = @builder.object_step_variable(:number_or_none)
        kept.write_value(number)
        DSL::Condition.new(@builder, IR::Build.binop(:<, value.handle.node, IR::Build.int(0))).record_branch { kept.write_value(Kinds::OrNil::NIL_SLOT) }
        kept
      end

      # The number of the object +value+: nil for what is no object.
      def number_of(value)
        case value
        when nil then Kinds::OrNil::NIL_SLOT
        when Kinds::Choice then value.handle
        when Kinds::OrNil then value.choice ? value.handle : in_room_number(value.room, value.handle)
        when Kinds::Made then in_room_number(value.room, value.slot_number)
        else part(value).first
        end
      end

      private

      # Is +item+ one a build can start a variable as: a number, a name, true, false or nil?
      def plain_item?(item) = [NilClass, TrueClass, FalseClass, Numeric, Symbol].any? { |kind| item.is_a?(kind) }

      def refuse_missed_hash!(place)
        raise Refused.not_built_with_fix(place, "A new Hash that holds more than numbers and names, given to a name in a loop " \
                                                "below a line that reads it,",
                                         why: "In the next round, that line reads the new Hash. The build cannot make this Hash before that line.",
                                         fix: "To fix this, make the Hash above the loop under a name of its own, and give that name in the loop.")
      end

      # Makes the Hash at +known+ before the walk reaches its literal, where a build before found
      # that a loop brings it round to a line above the literal. It has the literal's keys, so a
      # read of it is a read of the variables the literal sets.
      def make_stand_in(known)
        found = @places.known_of(Places::LoopHash).find { |each| each.path == known.key } or return
        stand_in = line_hash(found.site, found.items.to_h)
        @builder.note_hash_made_in_walk(stand_in, found.site)
        @places.note_made_hash(stand_in, found.path)
      end

      def in_room_number(room, slot)
        first = slots(room).first
        first.zero? ? slot : (slot + first).tap { |number| number.discard! if number.is_a?(DSL::Value) }
      end

      # A run of +members+ in a row, as a test of the number +handle+ holds, at least one of them not in it.
      def run_node(handle, members, run)
        low, high = members.values_at(run.first, run.last)
        return compare(:==, handle, low.first) if run.one? && low.one_number?

        above = run.first.zero? ? nil : compare(:>=, handle, low.first)
        below = high.equal?(members.last) ? nil : compare(:<, handle, members[run.last + 1].first)
        above && below ? IR::Build.binop(:and, above, below) : above || below
      end

      def compare(operator, handle, number) = IR::Build.binop(operator, handle.node, IR::Build.int(number))

      def add(site, known)
        @given[site] << known unless @given[site].include?(known)
      end

      def known_part(object, place)
        key = @places.part_key(object)
        unless key
          raise Refused.at(place, "#{Kinds::Variable.class_words(object).sub(/\Aa/, 'A')} in a place that holds one of several objects",
                           why: "No field or local that setup sets reaches this object, so the build cannot name it. " \
                                "A field first made while the game plays, such as `(@memo ||= {})`, is not set in setup.",
                           fix: "To fix this, set the field in `initialize` (`@memo = {}`) and not on first use, " \
                                "or keep the object in a local above the game loop.")
        end
        APart.new(key: key)
      end

      # The member +known+ is in this build, or nil where the build has no such object yet: a part that a line makes once
      # while building, walked later (#decide!).
      def member(known)
        case known
        when APart
          object = @places.part_at(known.key) or return note_unmade(known)
          @builder.room_class?(object.class) ? slots(room_of_part(object)) : part(object)
        when InRoom
          room = @builder.object_room_named(known.kind_name)
          room && slots(room)
        end
      end

      def note_unmade(known)
        unless @unmade.include?(known)
          @unmade << known
          @unmade_readers[known] = []
        end
        @unmade_readers[known] |= [@builder.walking_body&.routine]
        nil
      end

      # +made+, the part +known+ names, was asked for before the walk made it. Where a scene or `func`
      # body made it and another body asked, that body is walked after the others from the next
      # build on, when the part is there. Anything else is a part the place can hold before it
      # is made (Places#note_held_before_made).
      def walk_reader_later_or_refuse(known, made)
        reader, *others = @unmade_readers[known]
        maker = known.key.first == :body ? known.key[1] : nil
        return @places.note_held_before_made(made) unless maker
        reader ||= Places::GAME_LOOP_ROUTINE
        return @places.note_rehearsed_body(maker) if reader == maker && !@places.rehearsed_body?(maker)
        cycle = reader != maker && @places.late_routine?(reader) && !rehearsed_both?(reader, maker)
        return note_rehearsed_cycle(reader, maker) if cycle
        return @places.note_unmade_body_part(known.key) unless reader != maker && !@places.late_routine?(reader)

        @places.note_loop_gates(@builder.scene_gates_now) if reader == Places::GAME_LOOP_ROUTINE
        @places.note_late_routine(reader)
        # The body that makes the part asks for it too, before it makes it. The build after this one
        # would find that out, and a build that plays nil tests has few more readings (HandleTrial).
        @places.note_rehearsed_body(maker) if others.include?(maker) && @places.tested_handle_lines.any?
      end

      # +reader+ was walked after the others and still asked for a part +maker+ makes: the two
      # read each other's parts, and no order walks both after the other. Both are rehearsed from
      # the next build on (Rehearsal).
      def note_rehearsed_cycle(reader, maker)
        @places.note_rehearsed_body(reader)
        @places.note_rehearsed_body(maker)
      end

      def rehearsed_both?(reader, maker) = @places.rehearsed_body?(reader) && @places.rehearsed_body?(maker)

      def room_of_part(object)
        what = object.is_a?(DSL::SpriteHandle) ? "the sprite" : "the #{object.class} object"
        @builder.object_room_holding(object, "#{what} that setup made")
      end

      # All the place at +site+ may hold, through any number of places.
      def held_at(site, seen = {})
        return [] if seen.key?(site)

        seen[site] = true
        [*@places.choice_members(site), *@given.fetch(site, []), *@flows.fetch(site, []).flat_map { |from| held_at(from, seen) }].uniq
      end

      def choice_needed?(site, held)
        kinds = held.filter_map { |known| kind_of(known) }.uniq
        return true if kinds.size > 1
        # Parts of one class are in its room where one can hold them (#decide_rooms!).
        return true if @found_choices.include?(site) && parts_among(held).empty?

        @undecided.include?(site) && parts_among(held).any? { |object| @places.in_no_room?(object) }
      end

      # The class of +known+, or nil for a part that a build stopped part way has not made.
      def kind_of(known) = known.is_a?(APart) ? @places.part_at(known.key)&.class : Object.const_get(known.kind_name)

      def parts_among(held) = held.grep(APart).filter_map { |known| @places.part_at(known.key) }

      def note_choice(site, held)
        @places.note_choice(site)
        @given_lines.carry_over(site)
        @found[site] = held
        held.each do |known|
          if known.is_a?(ByValue)
            note_room_class(known.kind_name)
            known = InRoom.new(kind_name: known.kind_name)
          end
          @places.note_choice_member(site, known)
        end
      end

      def needs_room(held) = parts_among(held).each { |object| note_room_class(RubyCompiler.class_name(object.class)) }

      def note_room_class(name)
        @places.note_room_class(name) unless @builder.room_class?(Object.const_get(name))
      end
    end

    module Kinds
      # One of several objects, of which the game works out which: a place that holds one, read. +handle+ is the
      # number of the object (Choices), and +members+ those it may be, by number. +source+ is the place it
      # was read from (Choices#note_flow), nil where less is known of it than of the place. It is never nil (OrNil), but
      # where a note of it says +or_nil+.
      class Choice
        attr_reader :handle, :members, :source

        def initialize(handle, members, source: nil, or_nil: false)
          @handle = handle
          @members = members
          @source = source
          @or_nil = or_nil
        end

        def or_nil? = @or_nil

        # The same number, one of +members+ alone.
        def among(members, or_nil: false) = Choice.new(@handle, members, or_nil: or_nil)

        def rooms? = @members.any?(&:room)

        # How a message names what it may be: "a Menu or a Play".
        def words = @members.map { |each| Variable.kind_words(each.kind) }.uniq.join(" or ")
      end

      # A place that holds one of several objects, or nil where it may: the number of the object (Choices). A place
      # that lasts past the pass (+counted+) is a holder of a room's object, as an ObjectReference is.
      class ChoiceVariable < Variable
        def self.made(builder, name, value, place, site)
          new(builder, name, site, counted: false).write(value, place)
        end

        # A place setup left holding +start+, a part or nil.
        def self.started(builder, name, start, place, site)
          room = start && builder.object_room_holding(start, place)
          builder.choices.note_given(site, start, place)
          made = nil
          by = -> { [made.handle.name] }
          number = room ? builder.choices.number_of(Made.in_room(room, room.counted_start_slot(start, place, by: by))) : builder.choices.number_of(start)
          made = new(builder, name, site, counted: true, start: number)
          return made unless start.nil?

          builder.choices.given_lines.note_nil_start(site)
          made.tap { made.become_or_nil!(place) }
        end

        def initialize(builder, name, site, counted:, start: OrNil::NIL_SLOT)
          name = builder.compiled_places.name_beside_setup(name) unless counted
          super(builder, builder.var(builder.reserve_free_variable_name(name), start), :choice, site: site, or_nil: builder.or_nil?(site))
          @counted = counted
          note_set_each_pass unless counted
          builder.choices.note_undecided(site) unless builder.choices.choice?(site)
        end

        # nil where no line met so far gives the place an object.
        def read
          members = @builder.choices.members_at(@site, pass_local: !@counted) do |left_out|
            @builder.choices.loop_rounds.note_read_without(self, left_out) { |block| @builder.recording_inside?(block) }
          end
          return nil if members.empty?

          choice = Choice.new(@handle, members, source: @site)
          or_nil? ? OrNil.new(:choice, @handle, choice: choice) : choice
        end

        # What is known of the place once +given+ is written into it.
        def read_after(given)
          held = held_by(given)
          held && Choice.new(@handle, held)
        end

        def write(value, place)
          become_or_nil!(place) if value.nil? || value.is_a?(OrNil)
          return want_room(value, place) if by_value?(value)

          @builder.choices.given_lines.note(@site, value, place)
          value = ChoiceVariable.accepted(@builder, @site, value, place)
          @builder.choices.note_given(@site, value, place)
          @builder.choices.loop_rounds.note_given(self, @builder.recording_container) unless @counted || @builder.recording_earlier?
          number = number_written(value)
          count_write(value, number) if @counted
          @handle.write_value(number)
          self
        end

        def write_increase(_amount) = raise(IR::InvariantError, "an object has no number to increase")
        def write_decrease(_amount) = raise(IR::InvariantError, "an object has no number to decrease")

        # +value+, given to the place at +site+, or its slot where it is an object setup made whose class has a room. Refused
        # where it is no object, or one that no number is given.
        def self.accepted(builder, site, value, place)
          return value if Kinds.read_only_handle?(value)
          return made_hash_given(builder, value) if value.instance_of?(Hash) && builder.hash_made_in_walk?(value)

          if MadeVariable.keepable?(value)
            room = builder.object_room_holding(value, place) or return value
            return Made.in_room(room, room.held_start_slot(value, place))
          end
          return value if value.nil? || value.is_a?(Choice) || (value.is_a?(OrNil) && (value.choice || value.room)) || (value.is_a?(Made) && value.in_room?)

          value = value.made if value.is_a?(OrNil) && value.made
          if value.is_a?(Made)
            MadeVariable.refuse_placed!(value, place, builder) if value.placed?
            MadeVariable.refuse_building!(value, place) if value.building?
            MadeVariable.move_to_room!(value.kind, builder, place)
          end
          given = KIND_WORDS.fetch(value.is_a?(OrNil) ? value.kind : Kinds.of(value)) { Variable.class_words(value) }
          held = builder.choices.members_at(site).map { |each| Variable.kind_words(each.kind) }.uniq.join(" or ")
          raise Refused.not_built_yet(place, "A place that holds #{held}, then is given #{given} (another kind),")
        end

        # +hash+, which a literal in per-frame code made, given to a place. Its items are variables of the
        # literal's line (KnownHashes#start_made_hash_items), so it is a part the place may
        # hold, named by that line. The build that does not know the line yet notes it and goes
        # on holding nothing, and is thrown away.
        def self.made_hash_given(builder, hash)
          site = builder.hash_made_site(hash) or return hash
          key = Places::MadeHashKey.new(site: site)
          return hash if builder.compiled_places.known?(key)

          builder.compiled_places.note_found(key)
          nil
        end

        private

        # Is +value+ an object kept by value, or one or nil?
        def by_value?(value)
          made = value.is_a?(OrNil) ? value.made : value
          made.is_a?(Made) && made.value? && !RubyCompiler.class_name(made.kind).nil? && !@builder.room_class?(made.kind)
        end

        # +value+, an object kept by value, needs a room to have a number. The build that gives it one starts again, so
        # nothing is written here.
        def want_room(value, place)
          @builder.choices.note_given(@site, value, place)
          @builder.choices.note_room_wanted(@site, (value.is_a?(OrNil) ? value.made : value).kind)
          self
        end

        # The number written for +value+, kept first where it is worked out and read more than once.
        def number_written(value)
          number = @builder.choices.kept_number_of(value)
          return number unless @counted && number.is_a?(DSL::Value) && !number.handle?

          @builder.object_step_variable(:number).tap { |kept| kept.write_value(number) }
        end

        # The members of +value+, given to the place, or nil where it may be nil.
        def held_by(value)
          case value
          when Choice then value.members
          when Made then value.in_room? ? [@builder.choices.slots(value.room)] : nil
          when nil, OrNil then nil
          else @builder.room_class?(value.class) ? nil : [@builder.choices.part(value)]
          end
        end

        # The rooms' counts as +value+, whose number is +number+, takes the place of what the place holds: the new one is
        # held first, since they may be one object.
        def count_write(value, number)
          choices = @builder.choices
          choices.hold!(value, number, by: -> { [@handle.name] })
          choices.each_room_slot(@handle, choices.members_at_write(@site), may_be_nil: or_nil?) { |room, slot| room.let_go!(slot) }
        end
      end
    end
  end
end
