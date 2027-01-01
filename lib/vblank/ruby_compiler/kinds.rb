# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The kinds of value a played place holds, and the variable that holds each on the console.
    #
    # A place takes its kind from the first value it is given: a whole number is a number, a
    # fraction a fraction, true, false or a test is a flag (1 or 0), and a Symbol is a state, kept
    # as the number the game gave its name while building (State). A place may hold nil beside
    # values of its kind (OrNil), and one that holds nil first takes its kind from the first other
    # value it is given (NilVariable). A place given true or false and then a whole number, or the
    # other way round, is a Mixed: a number and a byte beside it saying which kind it holds
    # (Variable#become_mixed!). A place given any other second kind is refused rather than answered
    # otherwise than Ruby.
    #
    # Method: type inference from what a place is given, widening as RPython joins kinds. Ours keeps
    # a rule for each mix (docs/research/ruby-compiler-prior-art.md, 4).
    module Kinds
      # The most Symbols one game's states may name: a state is kept in a byte.
      MOST_STATE_NAMES = IR::KeptWidths.highest(:byte) + 1

      # A Symbol the game works out as it plays: a place of the state kind, read. Its handle holds
      # the number the game gave the name it holds (PerFrameVerbs#state_number), one numbering for
      # the whole game, so two places holding one name hold one number. To Ruby it is a Symbol and
      # never a number: `==` with a number is false while building, and `when Symbol` matches it.
      State = Data.define(:handle)

      # Does +kind+, a class of the game's own, answer `equal?` in its own way?
      def self.own_identity?(kind)
        Source.remembered(:own_identity, kind) do
          !kind.instance_method(:equal?).owner.equal?(BasicObject) && !kind.name.to_s.start_with?("VBlank::")
        end
      end

      # The kinds one place or one Array may hold together, a byte beside each number saying which
      # it holds (Mixed): true or false, whole numbers, Strings and Symbols (+:flag+, +:number+,
      # +:words+, +:state+).
      MIXABLE_KINDS = Set[:flag, :number, :words, :state].freeze

      # A value the game works out as it plays: a number, a test or a state (DSL::Value,
      # DSL::Condition, State), one that may be nil (OrNil), or one of several objects (Choice).
      def self.played?(value)
        value.is_a?(DSL::Value) || value.is_a?(DSL::Condition) || value.is_a?(State) || value.is_a?(OrNil) ||
          value.is_a?(Choice) || value.is_a?(Mixed) || value.is_a?(Words)
      end

      # Is +value+ a handle of the game's own that setup made and the game never makes again, such
      # as a table in the cartridge or a sprite? A place that holds one of several is a choice
      # (Choices), each a part setup made, and a call on it a branch on which, each side calling the
      # one it is. Is +variable+ a place that several scene bodies set to handles, which +body+ (a
      # Walk) reads without having set it (FixedField#unset_handle_for?)?
      def self.unset_handle_for?(variable, body)
        held = variable.is_a?(NilVariable) ? variable.fixed_field : variable
        held.is_a?(FixedField) && held.unset_handle_for?(body)
      end

      # Notes that +body+ reads +variable+ at +place+, where it is such a place with one writer so
      # far (FixedField#note_unwritten_read).
      def self.note_unwritten_read(variable, body, place)
        held = variable.is_a?(NilVariable) ? variable.fixed_field : variable
        held.note_unwritten_read(body, place) if held.is_a?(FixedField)
      end

      def self.read_only_handle?(value) = value.is_a?(DSL::Table) || value.is_a?(DSL::HardwareSprite) || value.is_a?(DSL::Sprite) || value.is_a?(DSL::PackTilePictureGroup) || value.is_a?(DSL::StatusBar) || value.is_a?(DSL::Mark) || value.is_a?(DSL::Background)

      def self.sprite?(value) = value.is_a?(DSL::SpriteHandle)

      # The kind of +value+ (:number, :fraction, :flag, :state or :choice), or nil for a value no place
      # holds yet. A fraction is a kind of its own: a place holding whole numbers cannot hold one.
      def self.of(value)
        case value
        when DSL::Condition, true, false then :flag
        when DSL::Value
          if value.boolean? then :flag
          elsif value.fraction? then :fraction
          else :number
          end
        when Integer then :number
        when Float then :fraction
        when Symbol, State then :state
        when Choice then :choice
        when Words then :words
        end
      end

      # The variables that +variable+ keeps its value in: where it keeps an object, those of each
      # field, and those of the fields of an object a field holds.
      def self.variable_names(variable)
        return item_variable_names(variable.read) if variable.is_a?(HeldArray)
        return [*variable.handle&.name, *variable.beside_names] unless variable.is_a?(MadeVariable)

        [*variable.fields.each_value.flat_map { |field| variable_names(field) }, *variable.beside_names]
      end

      # The variables of the numbers in +array+, held by a kept object (Making#lasting_field).
      def self.item_variable_names(array)
        return [] unless array.is_a?(Walk::PlayedArray)

        array.items.flat_map { |item| item.is_a?(DSL::Value) ? [*item.name] : item_variable_names(item) }
      end

      # A field of an object an unpacking routine makes, kept in variables, that holds an object or
      # a handle as it is: the game itself (`@b`), a handle of the routine (`@copy`, `@pack`), a
      # table, a list or another made object. None of those is a number the console can keep, so the
      # field is read as it is and cannot be set to another. The piece number a part in pieces is
      # handed is held as it is too, since a slot's `piece(number)` asks for that very value; the
      # first line that sets the field to a different number makes it an ordinary variable
      # (Making#write_made_field).
      class FixedField
        # Is +value+ a handle, or an object kept in variables, which a field holds as it is?
        def self.holds?(value)
          # An object is held as it is: one kept in variables is the one object, and one kept by
          # value is never changed (a line that changes it makes the build start again with its
          # class kept in variables).
          return true if value.is_a?(Made)

          value.is_a?(Builder) || value.is_a?(DSL::Table) || value.is_a?(DSL::List) ||
            value.class.name.to_s.start_with?("VBlank::Original::")
        end

        # +builder+ says which walk is writing or reading now, where the field may be set by
        # several scene bodies (#unset_handle_for?).
        def initialize(held, builder = nil)
          @held = held
          @builder = builder
          @writers = {}.compare_by_identity
          @shared = false
          @unwritten_reads = []
          @seen = [held].compact
        end

        # Every handle the field has held, in the order it was given them.
        attr_reader :seen

        # Would setting the field to +given+ need the game to keep which handle it holds, since
        # Ruby's answer depends on a path the game takes as it plays: a rebind on a side of a test
        # or in a round the game works out, or after a scene body read it before setting it?
        # (NilVariable#become_choice! keeps the number of the handle.)
        def needs_pick?(given)
          return false if given.equal?(@held) || !@builder || !Kinds.read_only_handle?(@held) || !Kinds.read_only_handle?(given)

          (@builder.walking_body&.on_played_side? || !@unwritten_reads.empty?) && nameable_with?(given)
        end

        # Can every handle the field has held, and +given+, be named from one build of the game to
        # the next? One that a method makes for a field of an object no path reaches cannot, so the
        # place cannot keep which of them it holds.
        def nameable_with?(given = nil)
          [*@seen, given].compact.all? { |each| @builder.unmade_handles.nameable?(each) }
        end

        # Is this field set by several bodies to different handles, read now by +body+, a walk that
        # has not set it? Ruby gives the handle the body that ran last set; the walk can only give
        # the last body built. A field set by one body alone is no such case.
        def unset_handle_for?(body) = @shared && set_by_others_only?(body)

        # Notes a read by +body+, which has not set the field, made before a second body sets it:
        # refused when that happens (#write), naming +place+, its line, unless that is nil.
        def note_unwritten_read(body, place)
          @unwritten_reads << place if !@shared && set_by_others_only?(body)
        end

        def set_by_others_only?(body) = !@writers.empty? && !@writers.key?(body)
        private :set_by_others_only?

        def read = @held

        # A thing setup made is held as it is, in no variable of the console: so this place is no
        # number's variable, and no answer to a variable's name.
        def handle = nil

        # Is what the field holds a number (the piece number) and not a handle?
        def number? = !self.class.holds?(@held)

        # What the field holds after a write of +given+: no number, so nothing is noted present.
        def read_after(_given) = nil

        # Setting the field to what it holds already is no change. A handle setup made, given where
        # the field held another (a scene body's `board = background ...` over the one the scene
        # before it made), is the local rebound, as Ruby rebinds it (a field of an object, which has
        # no builder here, stays fixed): the one a body reads is the one
        # that body wrote.
        def write(given, place)
          body = @builder&.walking_body
          played = body&.on_played_side?
          @writers[body] = true if body && !played
          return self if given.equal?(@held)
          return rebind(given, place, played) if @builder && Kinds.read_only_handle?(@held) && Kinds.read_only_handle?(given)

          raise Refused.not_built_yet(place, "A field that holds #{Variable.class_words(@held)}, changed,")
        end

        private

        def rebind(given, place, played)
          # Which side of a test or round the game works out runs is known only as it plays.
          raise Refused.not_built_yet(place, "A local set to a handle on one side of a test the game works out, or in a round it works out,") if played

          if (read_at = @unwritten_reads.compact.first)
            raise Refused.not_built_yet(read_at, "A local that several scene bodies set to a handle of their own, read before its body sets it,")
          end

          @held = given
          @seen << given unless @seen.any? { |each| each.equal?(given) }
          @builder.unmade_handles.note_several(@seen)
          @shared = true
          self
        end
      end

      # An object per-frame code made (`Vec.new(x, y)`, `point.dup`, `reading.with(level: 2)`): an
      # object of a game's own class, held by the walk as its fields, never as a real Ruby object.
      #
      # ### Kept by value
      #
      # Most such objects are small values: a Struct, a Data or a class whose fields only
      # `initialize` sets. One of those is kept by value: it lives as its fields, each a known
      # value or a played one, and a place that holds it holds its fields (MadeVariable). That is
      # what Ruby means as long as nothing tells one object from an equal copy, so the walk refuses
      # what could: a change to one of its fields after it is made, and `equal?` or `object_id`
      # asked of it (Making). A played field is Order::Taken where the walk holds it, with
      # +settle+ the walk's own way to read it, so the object holds what its fields were when it
      # was made, however late the game reads them.
      #
      # ### Kept in variables
      #
      # A `once` made as the game plays that gives a new object keeps that one object, which the
      # game may change after (+placed+): its fields are variables, one set for the game, and a
      # change goes into them. Two names for it are one object, as in Ruby.
      #
      # An object of a making site whose objects change after they are made (Making) is kept the
      # same way, a set of variables for each time the walk meets the site: a slot of that site's
      # room, which the build can see.
      #
      # ### In a room of many slots
      #
      # An object of a class whose objects outlive the pass, or are made in a loop the game runs, is
      # a slot of its class's ObjectRoom (#in_room?): +room+, and +index+, the number of its slot,
      # which the game works out as it plays. Its fields are the room's lists at that number
      # (RoomField), and one that holds another object holds the number of its slot. Two names for it
      # are one object where they hold one number.
      class Made
        attr_reader :kind, :fields, :origin, :room, :index
        # +settle+ reads a field's value for the walk holding the object; +built_in+ is where the
        # build stood (the IR container) when its `initialize` began. +settle_index+ reads the
        # number of a slot of a room for the walk holding the object (Order#taken).
        # +source+ is the place the object was read from (Choices#note_flow).
        attr_accessor :settle, :built_in, :settle_index, :source

        # +kind+ is the object's class, +fields+ each field's value by name (a Struct's or Data's
        # member, `:x`, or an instance variable, `:@x`). +origin+ is the object this one is a copy
        # of, as the walk carries it. +sites+ are the making sites (Making::Site) that may have made
        # it: the one that did, or each that made an object a place holding this one was given.
        # None for a copy the walk carries, which asks its origin, and for the one object of a
        # `once`.
        def initialize(kind, fields, origin: nil, building: false, placed: false, made_here: false, sites: [].freeze)
          @kind = kind
          @fields = fields
          @origin = origin
          @sites = sites
          @building = building
          @placed = placed
          @made_here = made_here
          @escaped = false
          @settle = nil
          fields.each_value { |held| Made.escape_field_value!(held) }
        end

        # +held+, a field's value, is held by that field: a made object there is held by a place,
        # so a `once` may never keep it as its own one object (#fresh?) while this one keeps a copy.
        def self.escape_field_value!(held)
          held.escape! if held.is_a?(Made)
        end

        # Is the object being made: its `initialize` still being walked, which sets its fields?
        def building? = @building

        def built! = @building = false

        # Does the object keep its fields in variables (field name to Variable), as a `once` made
        # as the game plays keeps it?
        def placed? = @placed

        # Is the object kept by value, and made: neither kept in variables nor still being made?
        def value? = !@placed && !@building

        # Was the object made by the line that gave it, and is it held by no place: no copy of it
        # has been put anywhere? Such an object is held by nothing but the walk, so it may be
        # turned into one kept in variables (Making#placed_once_answer) with no other name left
        # holding a copy.
        def fresh?
          root = self
          root = root.origin while root.origin
          root.made_here? && !root.escaped?
        end

        def made_here? = @made_here

        # Was the object, or the one it was copied from, made by a line the walk met, and not one
        # setup made or a place was left holding?
        def made_by_walk?
          root = self
          root = root.origin while root.origin
          root.made_here?
        end

        # The making sites the object, or the one it was copied from, may have been made at.
        def sites = @origin ? @origin.sites : @sites

        # Is the object a slot of a making site's room: kept in variables, for one time the walk
        # met the site, rather than the one object of a `once`?
        def roomed? = @placed && !sites.empty? && !in_room?

        # Is the object a slot of its class's room of many slots (ObjectRoom)?
        def in_room? = !@room.nil?

        # The object in slot +index+ of +room+.
        def self.in_room(room, index)
          Made.new(room.kind, {}).tap { |made| made.put_in_room!(room, index) }
        end

        # The object kept in slot +index+ of +room+ from here on: each field the room's list at
        # that number.
        def put_in_room!(room, index)
          @room = room
          @index = index
          @placed = true
          @building = false
          @fields = room.field_kinds.keys.to_h { |name| [name, RoomField.new(room, name, self)] }
        end

        # The same object, its slot's number held as +number+ (a value Order took): what another
        # walk holds.
        def with_slot_number(number) = Made.in_room(@room, number).tap { |made| made.source = @source }

        # The number of the object's slot, read now.
        def slot_number = @settle_index ? @settle_index.call(@index) : @index

        # The object kept in +variables+ (field name to Variable) from here on.
        def place_in!(variables)
          @fields = variables
          @placed = true
        end

        # The same object held again, with +fields+ in place of its own: a copy the walk carries.
        def copied(fields) = Made.new(@kind, fields, origin: self).tap { |made| made.source = @source }

        # The object, or the one it was copied from, is held by a place now.
        def escape!
          @escaped = true
          @origin&.escape!
        end

        def escaped? = @escaped

        # What field +name+ holds, read now.
        def value_of(name)
          held = @fields.fetch(name)
          @settle && !@placed ? @settle.call(held) : held
        end

        # Is the object a Struct or a Data, whose `==` compares its members?
        def members? = (@kind <= Struct || @kind <= Data) || false

        # Is the object a record read from the tables of a frozen Array (ArrayRecords), or a copy of one?
        def from_records? = @from_records || (@origin&.from_records? || false)

        def read_from_records! = @from_records = true

        # Where the answer of a read that Ruby gives nil for, past the end of an Array, is known by
        # (NilAnswers), or nil for an object that is none such. A copy the walk carries has its
        # origin's.
        def nil_spot = @nil_spot || @origin&.nil_spot

        attr_writer :nil_spot
      end

      # The variables beside a place that may hold words with numbers in them (a Template): one for
      # each number, kept as whole numbers where the text was made. A place that holds one includes
      # this and has +@handle+, +@builder+ and +@set_each_pass+.
      module TemplateSlots
        # The variables made so far, one for each number of a Template.
        def slot_variables = @slots

        # The variables made as far as +count+ of them.
        private def make_slots(count)
          (@slots.size...count).each do |at|
            made = @builder.var(@builder.reserve_free_variable_name(:"#{@handle.name}_slot#{at}"), 0)
            @builder.note_variable_with_no_var_line(made.name)
            @builder.note_pass_local(made.name) if @set_each_pass
            @builder.note_set_each_pass(made.name) if @set_each_pass
            @slots << made
          end
        end

        # The numbers of +slots+, those of a read of another place, go into this one's variables.
        private def copy_slots(slots)
          make_slots(slots.size)
          slots.each_with_index { |slot, at| @slots[at].write_value(slot) unless slot.respond_to?(:name) && slot.name == @slots[at].name }
        end

        # The numbers of a Template made from +text+ go into the variables, and the String's number
        # of the Template into +handle+.
        private def store_template(text, place, handle)
          template, numbers = Template.of_text(text, place)
          make_slots(numbers.size)
          numbers.each_with_index { |number, at| @slots[at].write_value(number) }
          handle.write_value(@builder.words_number(template, place))
          template
        end

        private def note_slots_set_each_pass
          @slots.each do |slot|
            @builder.note_pass_local(slot.name)
            @builder.note_set_each_pass(slot.name)
          end
        end
      end

      # A variable that holds one place's value on the console, of one kind, or nil beside it where
      # the game gives the place nil (#or_nil?, OrNil).
      class Variable
        include TemplateSlots

        attr_reader :kind, :handle

        # The variable beside the number that is 1 where its place holds nil, or nil.
        attr_reader :absent

        # +handle+ is the variable's DSL::Value; +kind+ what it holds (Kinds.of). +site+ is what the
        # place is known by from one build of the game to the next (Places::OrNilPlace), nil for one
        # that may never be given nil. +or_nil+ where it may hold nil, with +absent+ the variable
        # beside a number that says so.
        def initialize(builder, handle, kind, site: nil, or_nil: false, absent: nil, started_fraction: false)
          @started_fraction = started_fraction # whether the first number the place was given is a fraction
          @builder = builder
          @handle = handle
          @kind = kind
          @site = site
          @or_nil = or_nil
          @absent = absent
          @mixed_nil = false
          @words = nil
          @symbol = false
          @fraction = false
          @slots = []
        end

        # Does the place hold a fraction beside true or false or a whole number (Mixed)?
        def mixed_fraction? = @fraction

        # The place was given a fraction beside true or false or a whole number: from here the byte
        # beside the number also says FRACTION, and the number's slot holds the fraction's raw
        # fixed-point number then. Where it was not known to from the start, the game is built again
        # from the start knowing it. +start+ is what the byte holds at power-on, where the place
        # starts as a fraction.
        def become_mixed_fraction!(place, start: nil)
          return if mixed_fraction?

          raise Refused.not_built_yet(place, "A `var` line's number, then given a fraction,") unless @site
          @builder.note_mixed_fraction(@site)
          Messages::BuildStats.current&.note_keeps_both(@site) if start.nil? && @kind == :number
          become_mixed!(place, start: start)
          @fraction = true
        end

        # Is +value+ a fraction, written or worked out, that a place of whole numbers or flags can
        # hold beside them?
        def self.fraction_value?(value) = value.is_a?(Float) || (value.is_a?(DSL::Value) && value.fraction?)

        # Does the place hold a Symbol beside true or false or a whole number (Mixed)?
        def mixed_symbol? = @symbol

        # The place was given a Symbol beside true or false or a whole number: from here the byte
        # beside the number also says SYMBOL, and the number's slot holds the Symbol's number then.
        # Where it was not known to from the start, the game is built again from the start knowing
        # it. +start+ is what the byte holds at power-on, where the place starts as a Symbol.
        def become_mixed_symbol!(place, start: nil)
          return if mixed_symbol?

          raise Refused.not_built_yet(place, "A `var` line's number, then given a Symbol,") unless @site
          @builder.note_mixed_symbol(@site)
          become_mixed!(place, start: start)
          @symbol = true
        end

        # May the place hold nil?
        def or_nil? = @or_nil

        # Does the place hold true or false at one time and a whole number at another (Mixed)?
        def mixed? = !@tag.nil?

        # What a save record keeps for the place: its number, and the byte beside it that says
        # what the number is, so a load gives back false and not 0. A place that also holds text
        # keeps slots a record does not keep yet.
        def kept_handles
          return @handle unless mixed?
          return [@handle, @tag] unless mixed_words?

          raise Refused.not_built_yet("A `keep` line",
                                      "A place that holds text beside true or false or a number, kept in a record,")
        end

        # The place was given true or false and then a whole number, or the other way round: from
        # here it keeps a byte beside the number that says which it holds. Where it was not known to
        # from the start, the game is built again from the start knowing it, since code walked
        # before this took it as one kind.
        def become_mixed!(place, start: nil)
          return if mixed?

          raise Refused.not_built_yet(place, "A `var` line's number, then given true or false,") unless @site
          @builder.note_mixed(@site)
          byte = start || (@kind == :flag ? Mixed::FLAG : Mixed::NUMBER)
          @builder.note_flag_byte if byte == Mixed::FLAG
          @tag = Variable.kind_variable(@builder, @handle.name, byte)
          @builder.note_set_each_pass(@tag.name) if @set_each_pass
        end

        # Does the place hold a String beside true or false or a whole number (Mixed)?
        def mixed_words? = !@words.nil?

        # The place was given a String beside true or false or a whole number: from here the byte
        # beside the number also says WORDS, and the number's slot holds the String's number then.
        # Where it was not known to from the start, the game is built again from the start knowing
        # it, so that every String the place is given is known to each read of it.
        # +start+ is what the byte holds at power-on, where the place starts as a String.
        def become_mixed_words!(place, start: nil)
          return if mixed_words?

          raise Refused.not_built_yet(place, "A `var` line's number, then given text,") unless @site
          @builder.note_mixed_words(@site)
          become_mixed!(place, start: start)
          @words = @builder.words_at(@site).dup
          @being_read = 0
          make_slots(Template.slots_needed(@words))
        end

        # A String the place may hold from power-on: +words+ is the place's start.
        def note_start_words(words)
          return if @words.include?(words)

          @builder.note_words(@site, words)
          @words << words
        end

        # A read of the place has been worked out into a call or a test (Kinds::Words#consume!): a
        # String given later makes the game be built again knowing it (#note_word), so nothing is
        # kept here.
        def note_consumed; end

        # Runs the block, which works out a call from a read of the place: a String the place is
        # given in it is made from itself (WordsVariable#while_read).
        def while_read
          @being_read += 1
          yield
        ensure
          @being_read -= 1
        end

        # Does the place hold nil too, beside true or false and a whole number?
        def mixed_nil? = @mixed_nil

        # The place may hold nil beside true or false and a whole number: nil is a third value
        # of the byte, with 0 in the number. Where it was not known to from the start, the game is
        # built again from the start knowing it, since code walked before this took the place for
        # one that holds no nil.
        # +start_nil+ where it holds nil at power-on, which its byte then starts as: written where
        # the walk is, it would be nil only once the game has reached the line.
        def become_mixed_nil!(place, start_nil: false)
          return if mixed_nil?

          raise Refused.not_built_yet(place, "A `var` line's number, then given true or false and nil,") unless @site
          @builder.note_mixed_nil(@site)
          become_mixed!(place, start: start_nil ? Mixed::NIL : nil)
          @mixed_nil = true
        end

        # The byte beside the number +name+ that says whether its place holds a flag or a number
        # now.
        def self.kind_variable(builder, name, start)
          builder.var(builder.reserve_free_variable_name(:"#{name}_kind"), start, width: :byte).tap do |made|
            builder.note_hidden_variable(made.name, :truth)
          end
        end

        # Can the place hold +value+ beside what it holds, as true or false and a whole number are
        # held together?
        private def mixes_with?(value) = @site && !or_nil? && %i[flag number].include?(@kind) && Variable.mixable?(value)

        # Is +value+ true or false, a whole number, or one that is either (Mixed): what a place
        # holds beside the other of the two?
        def self.mixable?(value) = value.is_a?(Mixed) || (!value.nil? && !value.is_a?(OrNil) && %i[flag number].include?(Kinds.of(value)))

        # Does the place keep +value+, one that may be nil (Mixed.beside_nil?), beside another kind:
        # one it was given already, or the kind it holds?
        private def mixes_beside_nil?(value)
          mixed? || (@site && Mixed.kind_beside_nil(value) != @kind && %i[flag number state fraction].include?(@kind))
        end

        # The place holds every kind that an earlier build found it is given, from its start: a line
        # that reads it before the line that gives it one of them asks for that one too. The byte
        # keeps what it starts as, where the place has one already.
        def mix_as_known!(place)
          return self unless @site

          become_or_nil!(place) if @builder.or_nil?(@site) && !@builder.mixed_nil?(@site) && !mixed?
          become_mixed!(place) if @builder.mixed?(@site)
          become_mixed_words!(place) if @builder.mixed_words?(@site)
          become_mixed_symbol!(place) if @builder.mixed_symbol?(@site)
          become_mixed_fraction!(place) if @builder.mixed_fraction?(@site)
          become_mixed_nil!(place) if @builder.mixed_nil?(@site)
          self
        end

        # Is a new variable at +site+ one that an earlier build gave more kinds than one?
        def self.mixes_at?(builder, site)
          builder.mixed?(site) || builder.mixed_nil?(site) || builder.mixed_words?(site) ||
            builder.mixed_symbol?(site) || builder.mixed_fraction?(site)
        end

        # Can the place hold a String beside what it holds, as true or false and a whole number are
        # held together?
        private def mixes_with_words? = @site && !or_nil? && %i[flag number].include?(@kind)

        # A String, or a picked one (Words), written into a place that holds true or false or a
        # whole number: its number goes in the slot and WORDS in the byte.
        private def write_words(value, place)
          become_mixed_words!(place)
          text = WordsVariable.template_text?(value)
          template = Template.of_text(value, place).first if text
          strings = text ? [template] : (value.is_a?(Words) ? value.strings : [value])
          become_mixed_nil!(place) if strings.include?(nil)
          WordsVariable.refuse_growth_from_itself!(place, value, self, @words)
          strings.compact.each { |each| note_word(each, place) }
          value.consume! if value.is_a?(Words)
          make_slots(Template.slots_needed(@words))
          if text then store_template(value, place, @handle)
          else
            copy_slots(value.slots) if value.is_a?(Words)
            @handle.write_value(value.is_a?(Words) ? value.handle : @builder.words_number(value, place))
          end
          @tag.write_value(Mixed::WORDS)
          store_nil_tag_where_nil(place) if strings.include?(nil)
          self
        end

        # A Symbol, or a state, written into a place that holds true or false or a whole number: its
        # number goes in the slot and SYMBOL in the byte.
        private def write_symbol(value, place)
          become_mixed_symbol!(place)
          @builder.state_names.note(@handle.name, value)
          @handle.write_value(value.is_a?(Symbol) ? @builder.state_number(value, place) : value.handle)
          @tag.write_value(Mixed::SYMBOL)
          self
        end

        # A fraction, written or worked out, written into a place that holds true or false or a
        # whole number: its raw number goes in the slot and FRACTION in the byte.
        private def write_fraction(value, place)
          raw =
            if value.is_a?(Float)
              Fractions.refuse_unkept_place!(value, place)
              DSL::Fraction.scale(value, DSL::Fraction::DEFAULT_BITS)
            else
              refuse_other_fraction_bits!(value, place)
              DSL::Value.new(@builder, value.node)
            end
          report_both_kinds(place) unless @started_fraction
          become_mixed_fraction!(place)
          @handle.write_value(raw)
          @tag.write_value(Mixed::FRACTION)
          self
        end

        private def refuse_other_fraction_bits!(value, place)
          return if value.fraction_bits == DSL::Fraction::DEFAULT_BITS

          raise Refused.not_built_yet(place, "A fraction of #{value.fraction_bits} bits beside a whole number in one place,")
        end

        # A place that holds fractions is given true or false or a whole number: the next build
        # keeps the fraction's raw number beside a byte. This build is thrown away.
        private def become_mixed_fraction_from_fraction!(_place)
          @builder.note_mixed_nil(@site) if or_nil?
          @builder.note_mixed_fraction(@site)
          self
        end

        # A place that holds Symbols is given true or false or a whole number: the next build keeps
        # the Symbol's number beside a byte, and this build, which is thrown away, goes no further.
        private def become_mixed_symbol_from_state!(place)
          @builder.note_mixed_nil(@site) if or_nil?
          @builder.note_mixed_symbol(@site)
          self
        end

        # A picked String that may be nil was written: the byte says nil where the number is the one
        # the game's table gives nil.
        private def store_nil_tag_where_nil(place)
          (@handle == @builder.words_number(nil, place)).open_branch
          @tag.write_value(Mixed::NIL)
          @builder.close_branch
        end

        # A place that holds true or false or a number, and may be nil, is given +value+, a String,
        # a Symbol or a fraction: it keeps nil and that as values of a byte from the next build on,
        # and this build, which is thrown away, writes nothing.
        private def become_mixed_nil_beside!(value, place)
          words = WordsVariable.given?(value)
          raise Refused.not_built_yet(place, "A `var` line's number, given nil and #{words ? 'text' : Variable.class_words(value)},") unless @site

          @builder.note_mixed_nil(@site)
          if words then @builder.note_mixed_words(@site)
          elsif Variable.fraction_value?(value) then @builder.note_mixed_fraction(@site)
          else @builder.note_mixed_symbol(@site)
          end
          self
        end

        # Is +value+ one that a place which may be nil keeps in a byte beside it: a String, a
        # Symbol, or a fraction beside a whole number or true or false?
        private def kept_beside_nil?(value)
          return false unless or_nil? && !mixed? && %i[flag number].include?(@kind)

          WordsVariable.given?(value) || value.is_a?(Symbol) || value.is_a?(State) || Variable.fraction_value?(value)
        end

        # +words+ may be held from here on: the game is built again knowing it, so a read before
        # this line holds it too.
        private def note_word(words, place)
          return if @words.include?(words)

          WordsVariable.refuse_unending!(place) if @being_read.positive?
          @builder.note_words(@site, words)
          @words << words
        end

        # A place that holds both kinds, +value+, is read and written into this one: the number and
        # the byte.
        private def copy_mixed(value, place)
          become_mixed!(place)
          if value.words?
            become_mixed_words!(place)
            value.words.each { |each| note_word(each, place) }
            copy_slots(value.slots)
          end
          become_mixed_symbol!(place) if value.symbol?
          if value.fraction?
            become_mixed_fraction!(place)
            report_both_kinds(place, copied: true)
          end
          @handle.write_value(value.handle)
          @tag.write_value(value.tag)
          become_mixed_nil!(place) if value.nilable? && !mixed_nil?
          self
        end

        # +value+, of the other of the two kinds, written into the place.
        private def write_mixed(value, place)
          become_mixed!(place)
          case value
          when DSL::Condition
            @builder.consume_condition(value)
            @builder.write_value(@handle.name, value.node)
          when true, false then @handle.write_value(value ? 1 : 0)
          else @handle.write_value(value)
          end
          @builder.note_flag_byte if Kinds.of(value) == :flag
          @tag.write_value(Kinds.of(value) == :flag ? Mixed::FLAG : Mixed::NUMBER)
          report_both_kinds(place) if @started_fraction && Kinds.of(value) == :number
          self
        end

        # A build's record names a line of the game that makes a place keep whole numbers and
        # fractions both (Messages::BuildStats): a fraction given to a place that started as a whole
        # number, a whole number given to one that started as a fraction, or, +copied+, another
        # place's number of either kind. A place the compiler made for itself names none.
        private def report_both_kinds(place, copied: false)
          return unless @site && @kind == :number && !MixedCalls.answer_site?(@site)
          return unless (stats = Messages::BuildStats.current)

          stats.note_number_given(@site, place, copied: copied)
          stats.note_keeps_both(@site) if mixed_fraction? || @started_fraction
        end

        # The place may be given nil: where it was not known to from the start, the game is built
        # again from the start knowing it, since code walked before this took it as never nil.
        def become_or_nil!(place)
          return if or_nil?

          raise Refused.not_built_yet(place, "A `var` line's number, then given nil,") unless @site
          @builder.note_or_nil(@site)
          @or_nil = true
          local = @site.is_a?(Array) ? @site[1] : nil
          @absent = Variable.absent_variable(@builder, @handle.name, 0, local: local) if %i[number fraction].include?(@kind)
          @builder.note_set_each_pass(@absent.name) if @absent && @set_each_pass
        end

        # The variable beside the number +name+ that is 1 where its place holds nil.
        # +local+ is the setup local whose place it is, where there is one: the profile names the line of
        # setup that gave it nil.
        def self.absent_variable(builder, name, start, local: nil)
          builder.var(builder.reserve_free_variable_name(:"#{name}_is_nil"), start, width: :byte).tap do |made|
            builder.note_hidden_variable(made.name, :truth, source: builder.setup_nil_source(local))
            builder.note_nil_flag(made.name, name)
          end
        end

        # A new variable named +name+ (or a free name like it), holding values of +value+'s kind,
        # set to +value+ where it is written.
        #
        # +lasting+ is for a place that keeps its value from pass to pass, as a field of an object a
        # `once` keeps does: its variables have names of their own, which a save can keep.
        def self.made(builder, name, value, place, lasting: false)
          builder.making_variables_for(name) { made_at(builder, name, value, place, builder.variable_site(name, place), lasting) }
        end

        def self.made_at(builder, name, value, place, site, lasting)
          return ArrayReference.made(builder, name, value, place, site) if array_reference?(builder, value, site)
          return HeldArray.new(builder, value, site) if builder.made_arrays.array?(value)
          return HeldList.new(builder, value) if value.is_a?(DSL::List)
          value = MadeVariable.as_made(value) if MadeVariable.record_value?(value) && !builder.choices.choice?(site) && !builder.room_class?(value.class)
          return ChoiceVariable.made(builder, name, value, place, site) if choice_made?(builder, value, site)
          if WordsVariable.given?(value) && !builder.mixed_words?(site)
            return WordsVariable.made(builder, name, value, place, site)
          end
          return NilVariable.made(builder, name, site, place) if value.nil?
          value = Mixed.of_or_nil(builder, value) if Mixed.beside_nil?(value) && site && mixes_at?(builder, site)
          return lasting_or_nil(builder, name, value, place) if lasting && number_or_nil?(value)
          return ThingReference.made(builder, name, value, place, site) if ThingReference.holds?(value)
          return made_or_nil(builder, name, value, place, site, lasting: lasting) if value.is_a?(OrNil)
          return ObjectReference.made(builder, name, value, value.room, place, site) if value.is_a?(Made) && value.in_room?
          if value.is_a?(Made)
            return value.roomed? ? HeldObject.new(builder, value) : MadeVariable.made(builder, name, value, place, site: site, lasting: lasting)
          end

          # A value that is either true or false or a number starts a place of the number's kind,
          # which then mixes.
          symbol_beside = (value.is_a?(Symbol) || value.is_a?(State)) && site && builder.mixed_symbol?(site)
          fraction_beside = fraction_value?(value) && site && builder.mixed_fraction?(site)
          kind = value.is_a?(Mixed) || WordsVariable.holds?(value) || symbol_beside || fraction_beside ? :number : (Kinds.of(value) or refuse_unknown_kind!(value, place))
          Fractions.refuse_unkept_place!(value, place)
          refuse_past_32_bits!(value, place) unless fraction_beside
          name = builder.compiled_places.name_beside_setup(name)
          handle =
            case value
            when ->(each) { fraction_beside && each } then builder.var(builder.reserve_free_variable_name(name), 0)
            when DSL::Value then lasting ? lasting_copy(builder, name, value) : builder.local_copy_for(place, value)
            when Mixed, String, Words then builder.declaring_unread_start { builder.var(builder.reserve_free_variable_name(name), 0) }
            when DSL::Condition then builder.var(builder.reserve_free_variable_name(name), false)
            when Symbol, State
              builder.declaring_unread_start do
                symbol_beside ? builder.var(builder.reserve_free_variable_name(name), 0) : state_variable(builder, name, 0, place)
              end
            else builder.var(builder.reserve_free_variable_name(name), value)
            end
          builder.note_variable_with_no_var_line(handle.name) unless value.is_a?(DSL::Value) && !fraction_beside && !lasting
          builder.note_pass_local(handle.name) unless lasting
          made = new(builder, handle, kind, site: site, started_fraction: fraction_beside)
          made.mix_as_known!(place).tap { made.note_set_each_pass unless lasting }.write(value, place)
        end

        # Refuses a variable made holding a known whole number past what the console keeps: it would
        # wrap, where Ruby's number does not.
        def self.refuse_past_32_bits!(value, place)
          return unless value.is_a?(Integer) && !value.between?(IR::Int32::MIN, IR::Int32::MAX)

          raise Refused.at(place, "A place that holds #{value}, a number past the biggest the console keeps,",
                           why: "The console keeps a whole number in 32 bits, so the number would wrap and Ruby's would not.",
                           fix: "To fix this, use a smaller number.")
        end

        # The variable of a place the walk makes, a local of the pass or a parameter, is set again on every pass
        # before it is read, so a load has nothing to put back: it is scratch, as a `var` name starting with _ is,
        # and `saves_keep_everything` passes it over.
        def note_set_each_pass
          @set_each_pass = true
          @builder.note_set_each_pass(@handle.name) if @handle
          @builder.note_set_each_pass(@absent.name) if @absent
          @builder.note_set_each_pass(@tag.name) if @tag
          note_slots_set_each_pass
        end

        # Is a new variable at +site+ given +value+ one that holds one of several Arrays (ArrayPools)?
        def self.array_reference?(builder, value, site)
          return true if builder.array_pools.place?(site) || (value.is_a?(OrNil) && value.array)

          value.is_a?(PooledArray) && !value.base.is_a?(Integer)
        end

        # Is a new variable at +site+ given +value+ a choice (Choices): known to be one, given one, or given a part setup
        # made, which its class's room or a choice holds?
        def self.choice_made?(builder, value, site)
          return true if builder.choices.choice?(site) || value.is_a?(Choice) || (value.is_a?(OrNil) && value.choice)
          return true if value.instance_of?(Hash) && builder.hash_made_in_walk?(value)

          Kinds.read_only_handle?(value) || (MadeVariable.keepable?(value) && !builder.room_class?(value.class))
        end

        # Is +value+ a number, or nil, that is no object, Array or choice of several?
        def self.number_or_nil?(value)
          value.is_a?(OrNil) && %i[number fraction].include?(value.kind) && !value.made && !value.array && !value.choice
        end

        # A variable named +name+ (or a free name like it) for +value+, a number the game works out.
        def self.lasting_copy(builder, name, value)
          start = if value.boolean?
                    false
                  else
                    value.fraction? ? 0.0 : 0
                  end
          builder.var(builder.reserve_free_variable_name(name), start)
        end

        # The variables beside the place's own: whether it is nil, and which kind it holds.
        def beside_names = [@absent, @tag].compact.map(&:name)

        # A new variable holding +value+, a number that may be nil (OrNil), under a name of its
        # own: one made for the pass keeps it under a name that a save passes over.
        def self.lasting_or_nil(builder, name, value, place)
          site = builder.variable_site(name, place)
          name = builder.compiled_places.name_beside_setup(name)
          handle = builder.var(builder.reserve_free_variable_name(name), value.kind == :fraction ? 0.0 : 0)
          builder.note_variable_with_no_var_line(handle.name)
          absent = value.absent && absent_variable(builder, handle.name, 0)
          new(builder, handle, value.kind, site: site, or_nil: true, absent: absent).write(value, place)
        end

        # A new variable holding +value+, which may be nil (OrNil).
        def self.made_or_nil(builder, name, value, place, site, lasting: false)
          return ObjectReference.made(builder, name, value, value.room, place, site, or_nil: true) if value.kind == :object
          return MadeVariable.made_or_nil(builder, name, value, place, site, lasting: lasting) if value.made

          name = builder.compiled_places.name_beside_setup(name)
          handle =
            case value.kind
            when :state then builder.declaring_unread_start { state_variable(builder, name, 0, place) }
            when :flag then builder.var(builder.reserve_free_variable_name(name), 0, width: :byte)
            else builder.hidden_variable(:copy, like: value.handle)
            end
          absent = value.absent && absent_variable(builder, handle.name, 0, local: site.is_a?(Array) ? site[1] : nil)
          new(builder, handle, value.kind, site: site, or_nil: true, absent: absent).tap(&:note_set_each_pass).write(value, place)
        end

        # The variable a place of setup holding +start+ is, starting from +start+ at power-on: the
        # variable itself where +start+ is a `var` handle. +within+ are the objects kept by value
        # that +start+ is in a field of, and +site+ what the place is known by (#initialize).
        def self.started(builder, name, start, place, within: [], site: nil)
          Refused.own_identity!(start.class, place) if Kinds.own_identity?(start.class)
          # A `var` given a Symbol holds a state name; its local is written with Symbols.
          if start.is_a?(DSL::Value) && start.handle?
            # The names its `var` line gave it are names it holds, as one a line writes later is.
            start.names&.names&.each_with_index do |held, at|
              builder.state_names.note(start.name, held)
              # The `var` line numbered its names from 0, as the game's Symbols are numbered, so the
              # number it starts at is the one the compiler gives its name. A Symbol numbered before
              # it would put them out of step, and the game would start in another state than the
              # one the line names.
              next if builder.state_number(held, place) == at

              raise Refused.not_built_yet(
                place, "A `var` line that names states (`var :mode, :title`) after another Symbol is kept"
              )
            end
            return new(builder, start, start.names ? :state : Kinds.of(start))
          end

          return ArrayReference.started(builder, name, start, place, site) if site && within.empty? && (start.instance_of?(Array) || builder.array_pools.place?(site))
          return ChoiceVariable.started(builder, name, start, place, site) if choice_started?(builder, start, site)
          return NilVariable.started(builder, name, site, place) if start.nil? && site
          if start.instance_of?(String)
            return started_mixed_words(builder, name, start, place, site) if site && builder.mixed_words?(site)

            return WordsVariable.started(builder, name, start, place, site)
          end
          if MadeVariable.keepable?(start)
            room = builder.object_room_holding(start, place)
            return ObjectReference.started(builder, name, start, room, place, site) if room

            return MadeVariable.started(builder, name, start, place, within: within, site: site)
          end

          kind = Kinds.of(start) or refuse_unknown_kind!(start, place)
          return started_mixed_symbol(builder, name, start, place, site) if kind == :state && site && builder.mixed_symbol?(site)
          return started_mixed_fraction(builder, name, start, place, site) if kind == :fraction && site && builder.mixed_fraction?(site)

          Fractions.refuse_unkept_place!(start, place)
          handle =
            case kind
            when :state
              state_variable(builder, name, builder.state_number(start, place), place).tap { |made| builder.state_names.note(made.name, start) }
            else builder.var(builder.reserve_free_variable_name(name), start)
            end
          builder.note_variable_with_no_var_line(handle.name)
          new(builder, handle, kind, site: site).mix_as_known!(place)
        end

        # A place of setup holding the fraction +start+ at power-on, given true or false or
        # a whole number: the fraction's raw number, and FRACTION in the byte beside it.
        def self.started_mixed_fraction(builder, name, start, place, site)
          Fractions.refuse_unkept_place!(start, place)
          handle = builder.var(builder.reserve_free_variable_name(name), DSL::Fraction.scale(start, DSL::Fraction::DEFAULT_BITS))
          builder.note_variable_with_no_var_line(handle.name)
          new(builder, handle, :number, site: site, started_fraction: true).tap do |made|
            made.become_mixed_fraction!(place, start: Mixed::FRACTION)
            made.mix_as_known!(place)
          end
        end

        # A place of setup that holds the Symbol +start+ at power-on and was given true or false or
        # a whole number: the Symbol's number, and SYMBOL in the byte beside it.
        def self.started_mixed_symbol(builder, name, start, place, site)
          handle = builder.var(builder.reserve_free_variable_name(name), builder.state_number(start, place))
          builder.note_variable_with_no_var_line(handle.name)
          builder.state_names.note(handle.name, start)
          new(builder, handle, :number, site: site).tap do |made|
            made.become_mixed_symbol!(place, start: Mixed::SYMBOL)
            made.mix_as_known!(place)
          end
        end

        # A place of setup that holds the String +start+ at power-on and was given true or false or
        # a whole number: the String's number, and WORDS in the byte beside it.
        def self.started_mixed_words(builder, name, start, place, site)
          handle = builder.var(builder.reserve_free_variable_name(name), builder.words_number(start, place))
          builder.note_variable_with_no_var_line(handle.name)
          new(builder, handle, :number, site: site).tap do |made|
            made.become_mixed_words!(place, start: Mixed::WORDS)
            made.mix_as_known!(place)
            made.note_start_words(start)
          end
        end

        # Is the place at +site+ that setup left holding +start+ a choice: known to be one, or one that starts holding a
        # part that nothing but a name for it can be kept of?
        def self.choice_started?(builder, start, site)
          return false if site.nil?

          builder.choices.choice?(site) || Kinds.read_only_handle?(start) ||
            (MadeVariable.keepable?(start) && !builder.room_class?(start.class) && builder.compiled_places.in_no_place_by_value?(start))
        end

        # A variable for a state, kept in a byte: it holds the number of a name, never more than
        # MOST_STATE_NAMES of them.
        def self.state_variable(builder, name, start, _place)
          builder.declaring_state_variable { builder.var(builder.reserve_free_variable_name(name), start, width: :byte) }
        end

        # What a read of the place gives: a number's handle, a flag's test, a state's State, or an
        # OrNil where it may hold nil.
        def read
          read_unmarked.tap { |read| @builder.mark_promoted(read, @builder.fed_sources(@site)) if @site }
        end

        private def read_unmarked
          return OrNil.new(@kind, @handle, absent: @absent) if or_nil?
          return Mixed.new(@builder, @handle, @tag, nilable: mixed_nil?, words: @words&.dup&.freeze, source: self, symbol: @symbol, fraction: @fraction, slots: @slots.dup.freeze) if mixed?

          case @kind
          when :flag then DSL::Condition.new(@builder, IR::Build.binop(:!=, @handle.node, IR::Build.int(0)))
          when :state then State.new(handle: @handle)
          else @handle
          end
        end

        # What is known of the place once +given+, which is not nil, is written into it, or nil where it is what it was.
        def read_after(_given) = or_nil? ? read : nil

        # +value+ written into the place, refused where it is of another kind.
        def write(value, place)
          # A value read from a place that holds fractions where whole numbers were given too feeds
          # this one.
          @builder.note_feeds(@site, value) if @site && @builder.marked_any?
          mark = @builder.statement_mark
          written = write_unmarked(value, place)
          @builder.note_written_value(mark, handle, value)
          written
        end

        private def write_unmarked(value, place)
          return write_nil(place) if value.nil?
          value = Mixed.of_or_nil(@builder, value) if Mixed.beside_nil?(value) && mixes_beside_nil?(value)
          return write_or_nil(value, place) if value.is_a?(OrNil)
          return write_words(value, place) if WordsVariable.given?(value) && mixes_with_words?
          return write_symbol(value, place) if (value.is_a?(Symbol) || value.is_a?(State)) && mixes_with_words?
          return become_mixed_symbol_from_state!(place) if @kind == :state && @site && !mixed? && Variable.mixable?(value)
          return write_fraction(value, place) if Variable.fraction_value?(value) && mixes_with_words?
          return become_mixed_fraction_from_fraction!(place) if @kind == :fraction && @site && !mixed? && Variable.mixable?(value)
          return become_mixed_nil_beside!(value, place) if kept_beside_nil?(value)
          return become_mixed_nil_from_or_nil!(place) if or_nil? && !mixed? && mixes_with_nil?(value)

          MadeVariable.refuse_placed!(value, place) if value.is_a?(Made) && value.placed? && !value.in_room?
          return copy_mixed(value, place) if value.is_a?(Mixed) && mixes_with?(value)
          return write_mixed(value, place) if mixed? ? mixes_with?(value) : (Kinds.of(value) != @kind && mixes_with?(value))

          refuse_other_kind!(value, place) unless Kinds.of(value) == @kind
          Fractions.refuse_unkept_place!(value, place)
          note_given(value)
          store(value, place)
          @absent&.write_value(0)
          self
        end

        def write_increase(amount) = @handle.write_increase(amount)
        def write_decrease(amount) = @handle.write_decrease(amount)

        # The kinds whose value is one number in a variable, and nil beside it.
        KINDS_READ_BY_NAME = %i[number fraction flag state words].freeze

        # Where a test that plays the game reads what the place holds by the author's name for it:
        # a place of IR::NamedState, made by +names+ (KeptNames).
        def kept_value(names)
          return mixed_kept_value(names) if mixed?

          case @kind
          when :choice then names.choice_value_place(read, @handle.name)
          when :array then names.array_value_place(read, self)
          else
            return names.unread(@kind == :handle ? :handle : :other) unless KINDS_READ_BY_NAME.include?(@kind)
            return names.unread(:words_with_numbers) unless @slots.empty?

            IR::NamedState::Number.new(kind: @kind, at: @handle.name, absent: @absent&.name,
                                       nil_number: (OrNil::NIL_FLAG if @kind == :flag && or_nil?))
          end
        end

        private def mixed_kept_value(names)
          return names.unread(:words_with_numbers) unless @slots.empty?

          IR::NamedState::Number.new(kind: :mixed, at: @handle.name, tag: @tag.name)
        end

        # +value+ goes into the place (NilAnswers). One that may hold nil tells what it is given.
        private def note_given(value)
          return @builder.state_names.note(@handle.name, value) if @kind == :state

          @builder.nil_answers.flow(value, @handle)
          @builder.nil_answers.note_asked(@handle) if or_nil?
        end

        # A write was left out of this build, of an object of another class: the place is a choice, or its class's
        # objects are in a room, from the next build on.
        private def note_left_out(value, place)
          @builder.choices.note_undecided(@site)
          @builder.choices.note_choice_found(@site)
          stand_in!(value, place)
        end

        # The place is read and written as one that holds one of several objects for what is left of this build, which is
        # built again: so the build meets what the game does with each, and finds all it can of it.
        private def stand_in!(value, place)
          @builder.choices.note_stand_in
          @stand_in ||= ChoiceVariable.new(@builder, :stand_in, @site, counted: false)
          @stand_in.write(value, place)
          self
        end

        private def store(value, place)
          case value
          when DSL::Condition
            @builder.consume_condition(value)
            @builder.write_value(@handle.name, value.node)
          when true, false then @handle.write_value(value ? 1 : 0)
          when Symbol then @handle.write_value(@builder.state_number(value, place))
          when State then @handle.write_value(value.handle)
          else @handle.write_value(value)
          end
        end

        private def write_nil(place)
          return write_mixed_nil(place) if mixed?

          become_or_nil!(place)
          case @kind
          when :flag then @handle.write_value(OrNil::NIL_FLAG)
          when :state then @handle.write_value(@builder.nil_state_number)
          else @absent.write_value(1)
          end
          self
        end

        # nil written into a place that holds true or false and a whole number.
        private def write_mixed_nil(place)
          become_mixed_nil!(place)
          @handle.write_value(0)
          @tag.write_value(Mixed::NIL)
          self
        end

        # Is +value+ true or false or a whole number of the other kind than the place holds, which
        # one that may be nil cannot hold as it is?
        private def mixes_with_nil?(value)
          %i[flag number].include?(@kind) && Variable.mixable?(value) && (value.is_a?(Mixed) || Kinds.of(value) != @kind)
        end

        # A place that may be nil, true or false is given a whole number or the other way round:
        # the game is built again with all three kept in it (#become_mixed_nil!).
        private def become_mixed_nil_from_or_nil!(place)
          raise Refused.not_built_yet(place, "A `var` line's number, given nil and true or false,") unless @site

          @builder.note_mixed_nil(@site)
          self
        end

        # +value+, which may be nil (OrNil), written: the number that stands for it, nil or not.
        private def write_or_nil(value, place)
          refuse_other_kind!(value, place) unless value.kind == @kind
          become_or_nil!(place)
          note_given(@kind == :state ? State.new(handle: value.handle) : value.handle)
          @handle.write_value(value.handle)
          @absent&.write_value(value.absent)
          self
        end

        # Is +value+ an object of a game's own class, known, made or worked out?
        def self.object?(value)
          return value.object_kinds.any? if value.is_a?(OrNil)

          value.is_a?(Made) || value.is_a?(Choice) || MadeVariable.keepable?(value)
        end

        def self.refuse_unknown_kind!(value, place)
          if value.is_a?(String)
            raise Refused.at(place, "A place that holds #{class_words(value)} and that the game changes",
                             why: "A place the game changes keeps a number, a Symbol, `true` or `false`, and not words.",
                             fix: "To fix this, keep a number and pick the words with it.")
          end

          if value.instance_of?(Hash)
            raise Refused.at(place, "A place that holds a Hash and that the game changes",
                             why: "A Hash on the console is one the game wrote, and `dup` or a new Hash makes another while it plays.",
                             fix: "To fix this, keep the numbers in variables, or write the second Hash in setup.")
          end

          raise Refused.not_built_yet(place, "A place that holds #{class_words(value)} and that the game changes")
        end

        # The class of +value+ as the game wrote it, with its article: "an Integer", "a Vec".
        def self.class_words(value)
          return "a value that may be nil" if value.is_a?(OrNil)
          return "one of several objects" if value.is_a?(Choice)
          return "words with a number the game changes" if value.is_a?(DSL::TextWithNumbers)
          return "text the game works out" if value.is_a?(PlayedText)
          return "a value of more than one kind" if value.is_a?(Mixed)

          value.is_a?(Builder) ? "the game" : kind_words(class_written(value))
        end

        # +kind+, a class, with its article.
        def self.kind_words(kind)
          return "an object of a class with no name" if kind.name.nil?
          # A game writes `table`, never the class it hands back.
          return "a table" if kind <= DSL::Table
          return "a list" if kind <= DSL::List
          # A game writes `sprite`, and never chooses which of two classes it is handed.
          return "a sprite" if kind <= DSL::SpriteHandle
          return "a background" if kind <= DSL::Background
          # The compiler's own classes mean nothing to a game's author.
          return "a value the game works out" if kind.name.start_with?("VBlank::RubyCompiler::")

          shown = kind.name.to_s
          # A letter read out by its name takes "an" for F, H, L, M, N, R, S and X too: an NPCBall.
          "#{shown.match?(/\A(?:[AEIOU]|[FHLMNRSX](?=[A-Z0-9](?![a-z])))/) ? 'an' : 'a'} #{shown}"
        end

        # What a refusal writes after "on": the class of +value+ as the game wrote it, or "a sprite"
        # for either of the two sprite classes.
        def self.receiver_class_words(value) = value.is_a?(DSL::SpriteHandle) ? "a sprite" : class_written(value)

        # The class of +value+ as the game wrote it: an Array or a Range holding values the game
        # works out, and a number or a Symbol the game works out, are the compiler's own while it
        # walks, never the class a refusal names.
        def self.class_written(value)
          case value
          when Walk::PlayedArray then Array
          when Walk::PlayedRange then Range
          when ArrayRoom then Array
          when DSL::Value then value.fraction? ? Float : Integer
          when DSL::Condition then TrueClass
          when State then Symbol
          when Made then value.kind
          else value.class
          end
        end

        private

        # How a refusal names each kind of value.
        KIND_WORDS = { number: "whole numbers", fraction: "a fraction", flag: "true or false", state: "a Symbol",
                       choice: "one of several objects", array: "an Array", words: "a String" }.freeze

        def refuse_other_kind!(value, place)
          kind = value.is_a?(OrNil) ? value.kind : Kinds.of(value)
          given = KIND_WORDS.fetch(kind) { Variable.class_words(value) }
          array_and_number = (@kind == :array || given == KIND_WORDS[:array]) && [@kind, kind].intersect?(%i[number fraction])
          fix = if array_and_number
                  Refused::TWO_NAMES_FIX
                else
                  "To fix this, give it the same kind each time. To keep the answer of a test, write the " \
                    "comparison, like `alive = hp > 0`, or pick a number, like `answer = test ? 1 : 0`."
                end
          raise Refused.at(place, "A place that holds #{KIND_WORDS.fetch(@kind)}, then is given #{given} (another kind),",
                           why: "A place the game changes keeps one kind of value, so the console knows how to read it.",
                           fix: fix)
        end
      end

      # A field of an object in a room of many slots (Made#in_room?): the room's list for the field,
      # at the number of the object's slot. Read and written as a variable is.
      class RoomField
        def initialize(room, name, owner)
          @room = room
          @name = name
          @owner = owner
        end

        def kind = @room.field_kinds.fetch(@name)

        # A field is no variable of its own, so no changing word of a variable stands for a write.
        def handle = nil

        def or_nil? = @room.or_nil?(@name)

        # What is known of the field once +given+ is written into it (Variable#read_after).
        def read_after(_given) = or_nil? ? read : nil

        def read = @room.read(@name, @owner.slot_number)

        def write(value, place)
          @room.write(@name, @owner.slot_number, value, place)
          self
        end
      end

      # A place that holds an object of a room of many slots (Made#in_room?): the number of its
      # slot, in a variable of its own. A place that lasts past the pass (+counted+) is one of the
      # object's holders, counted in the room as it is written (ObjectRoom#hold!); a local of the
      # pass is not, since it is gone when the pass ends.
      class ObjectReference < Variable
        attr_reader :room

        # A local of the pass, or a test's answer, holding +value+, an object of +room+ or an OrNil
        # of one.
        def self.made(builder, name, value, room, place, site, or_nil: false)
          new(builder, name, room, counted: false, site: site, or_nil: or_nil || builder.or_nil?(site)).tap { |reference| reference.write(value, place) }
        end

        # A place setup left holding +start+, an object setup made, whose class has +room+: the
        # slot +start+ holds from power-on (ObjectRoom#counted_start_slot).
        def self.started(builder, name, start, room, place, site)
          made = nil
          slot = room.counted_start_slot(start, place, by: -> { [made.handle.name] })
          made = new(builder, name, room, counted: true, start: slot, site: site, or_nil: !site.nil? && builder.or_nil?(site))
        end

        def initialize(builder, name, room, counted:, start: 0, site: nil, or_nil: false)
          super(builder, builder.var(builder.reserve_free_variable_name(name), start), :object, site: site, or_nil: or_nil)
          @room = room
          @counted = counted
          note_set_each_pass unless counted
          return unless counted && room.is_a?(PoolRoom)

          room.note_held_past_pass
          room.hold_copy_of_removed(@handle) if room.keeps_removed?
        end

        def read
          return @stand_in.read if @stand_in
          return OrNil.new(:object, @handle, room: @room, source: @site) if or_nil?

          Made.in_room(@room, @handle).tap { |made| made.source = @site }
        end

        def kept_value(names) = IR::NamedState::InRoom.new(room: names.room_id(@room), slot: @handle.name)

        # +value+, an object of the same room, or nil, written: its slot held one more time, and the
        # slot the place held let go of, where the place is counted.
        def write(value, place)
          return stand_in!(value, place) if @stand_in

          become_or_nil!(place) if value.nil? || value.is_a?(OrNil)
          # An object setup made has a slot of its own from power-on.
          value = Made.in_room(@room, @room.held_start_slot(value, place)) if value.instance_of?(@room.kind) && MadeVariable.keepable?(value)
          unless value.nil? || (value.is_a?(OrNil) && value.room.equal?(@room)) || (value.is_a?(Made) && value.in_room? && value.room.equal?(@room))
            return note_choice(value, place) if @site && Variable.object?(value)

            raise Refused.not_built_yet(place, "A place that holds #{@room.kind_words} made as the game plays, then is given " \
                                               "#{Variable.class_words(value)},")
          end

          @builder.choices.note_given(@site, value, place) if @site
          slot = slot_written(value)
          count_write(value, slot) if @counted && !@room.is_a?(PoolRoom)
          @handle.write_value(slot)
          note_given(value) unless value.nil?
          self
        end

        # +value+, an object of another class, makes the place a choice, from the next build on.
        private def note_choice(value, place)
          @builder.choices.note_given(@site, @room, place)
          note_left_out(value, place)
        end

        # The number written for +value+. Read more than once where the place is counted: a number
        # worked out (a field of another object) is kept first.
        private def slot_written(value)
          slot =
            case value
            when nil then OrNil::NIL_SLOT
            when OrNil then value.handle
            else value.slot_number
            end
          @counted ? @room.stepped(:number, slot) : slot
        end

        # The room's counts as +slot+, +value+'s, takes the place of what the place holds: the new one
        # is held first, since they may be one object. nil is no slot, so it counts for none.
        private def count_write(value, slot)
          @room.branch_if_slot(slot, value.is_a?(OrNil)) { @room.hold!(slot, by: -> { [@handle.name] }) } unless value.nil?
          @room.branch_if_slot(@handle, or_nil?) { @room.let_go!(@handle) }
        end

        def write_increase(_amount) = raise(IR::InvariantError, "an object has no number to increase")
        def write_decrease(_amount) = raise(IR::InvariantError, "an object has no number to decrease")
      end

      # A local of the pass, or a test's answer, that holds one slot of a making site's room
      # (Made#roomed?): a name for that one object. Given another object, its class is in a room of many
      # slots from the next build on.
      class HeldObject < Variable
        attr_reader :object

        def initialize(builder, object)
          super(builder, nil, :object)
          @object = object
        end

        def read = @object

        def kept_value(names) = names.held_object_place(@object)

        # Given nil, a local needs a number to keep for it, which an object's slot in a room of many is.
        def become_or_nil!(place) = MadeVariable.move_to_room!(@object.kind, @builder, place)

        def write(value, place)
          return self if value.equal?(@object)
          return become_or_nil!(place) if value.nil? || value.is_a?(OrNil)
          # Another object: its class needs a room, where each has a number to keep.
          raise Making::NeedsRoom.new(@object.kind, @builder) if Variable.object?(value) && RubyCompiler.class_name(@object.kind)

          raise Refused.not_built_yet(place, "A place that holds #{Variable.kind_words(@object.kind)} made as the game plays, " \
                                             "then is given #{Variable.class_words(value)} as well,")
        end

        def write_increase(_amount) = raise(IR::InvariantError, "an object has no number to increase")
        def write_decrease(_amount) = raise(IR::InvariantError, "an object has no number to decrease")
      end

      # A local that is a name for one list of the library's (DSL::List), as VBlank's own code keeps
      # one (`level = track_list(:level)`). The list has no number to keep, so the local is the
      # list itself; given another list or nil it is a place that holds several, which is refused.
      class HeldList < Variable
        def initialize(builder, list)
          super(builder, nil, :list)
          @list = list
        end

        def read = @list

        def kept_value(_names) = IR::NamedState::ListArray.new(items: @list.name, kind: :number)

        def write(value, place)
          return self if value.equal?(@list)

          raise Refused.not_built_yet(place, "A place that holds a list, then is given another value,")
        end

        def write_increase(_amount) = raise(IR::InvariantError, "a list has no number to increase")
        def write_decrease(_amount) = raise(IR::InvariantError, "a list has no number to decrease")
      end

      # A place that holds an object kept by value (Made): a variable for each of its fields.
      class MadeVariable < Variable
        # The kinds of value no object kept by value is: Ruby's own, and what VBlank hands a game.
        UNKEPT_CLASSES = [Numeric, Symbol, String, NilClass, TrueClass, FalseClass, Array, Hash, Range, Module, Proc,
                          Method, DSL::Value, DSL::Condition, State, Made].freeze

        # The build starts again with the objects of +kind+ in a room of many slots, where a place that
        # may hold nil keeps the number of a slot. One a room cannot hold is refused.
        def self.move_to_room!(kind, builder, place)
          raise Making::NeedsRoom.new(kind, builder) if RubyCompiler.class_name(kind) && !builder.room_class?(kind)

          raise Refused.not_built_yet(place, "A place that holds nil or #{Variable.kind_words(kind)} that no room holds")
        end

        # The most fields an object kept beside a flag for nil has: one more is cheaper as the number of a slot.
        MOST_FIELDS_BESIDE_NIL = 4

        # The kinds of value a field of one holds.
        PLAIN_KINDS = %i[number fraction flag state].freeze

        # Can a place keep +made+, an object kept by value, or nil in a flag beside its fields? One whose fields hold
        # objects would hold them while it is nil.
        def self.flaggable?(made)
          return false unless made.value? && RubyCompiler.class_name(made.kind) && made.fields.size.between?(1, MOST_FIELDS_BESIDE_NIL)

          made.fields.keys.all? { |name| PLAIN_KINDS.include?(plain_kind(made.value_of(name))) }
        end

        # The kind of +held+, what a field holds: that of one that may be nil is its kind where it is not.
        def self.plain_kind(held) = held.is_a?(OrNil) ? held.kind : Kinds.of(held)

        # The place may hold nil from here on, kept in a flag beside its fields, or as the number of a slot in a room where
        # a field is no plain value.
        def become_or_nil!(place)
          return if or_nil?
          return MadeVariable.move_to_room!(@made_kind, @builder, place) unless @site && beside_nil?

          @builder.note_or_nil(@site)
          keep_nil_beside!(0)
        end

        # Can the place keep nil in a flag beside its fields?
        def beside_nil?
          !RubyCompiler.class_name(@made_kind).nil? && @fields.size.between?(1, MOST_FIELDS_BESIDE_NIL) && @fields.each_value.all? { |variable| PLAIN_KINDS.include?(variable.kind) }
        end

        # A flag beside the fields, 1 where the place holds nil, starting at +start+.
        def keep_nil_beside!(start)
          @or_nil = true
          @absent = Variable.absent_variable(@builder, MadeVariable.field_label(@name, :value), start)
          @builder.note_set_each_pass(@absent.name) if @set_each_pass
          self
        end

        # A place that starts holding nil, and is given objects of +kind+ (MadeKind) kept by value; nil where the build
        # keeps the objects of that class in a room no line has made yet.
        def self.absent(builder, name, kind, site)
          fields = kind.fields.to_h do |field, field_kind|
            [field, plain_variable(builder, builder.reserve_free_variable_name(field_label(name, field)), field_kind, [*site, field].freeze)]
          end
          new(builder, kind.kind, fields, site: site, name: name).keep_nil_beside!(1)
        end

        def self.plain_variable(builder, name, kind, site)
          handle =
            case kind
            when :number then builder.var(name, 0)
            when :fraction then builder.var(name, 0.0)
            when :flag then builder.var(name, false)
            else builder.declaring_unread_start { state_variable(builder, name, 0, nil) }
            end
          Variable.new(builder, handle, kind, site: site).tap { |made| made.become_or_nil!(nil) if builder.or_nil?(site) }
        end

        # A new place holding +value+, an object kept by value or nil.
        def self.made_or_nil(builder, name, value, place, site, lasting: false)
          made(builder, name, value.made, place, site: site, lasting: lasting).tap do |variable|
            variable.keep_nil_beside!(0) unless variable.or_nil?
            variable.write_absent(value.absent)
          end
        end

        attr_reader :made_kind, :fields

        def kept_value(names)
          fields = @fields.transform_values { |variable| names.variable_place(variable) }
          shape = names.shape_of(@made_kind)
          IR::NamedState::ByValue.new(shape: shape, class_name: RubyCompiler.class_name(@made_kind), fields: fields,
                                      absent: @absent&.name)
        end

        # +sites+ are the making sites of the objects the place may hold now (Made#sites).
        # +start+ is the object setup left in it, where it has been given no other.
        def initialize(builder, made_kind, fields, sites = [], site: nil, start: nil, name: :made)
          super(builder, nil, :object, site: site)
          @start = start
          @name = name
          @made_kind = made_kind
          @fields = fields
          @sites = sites.dup
          @made_in = builder.statement_mark.container
        end

        # A new place holding +made+, each field a variable of its own named after +name+.
        def self.made(builder, name, made, place, site: nil, lasting: false)
          refuse_placed!(made, place, builder) if made.placed?
          refuse_building!(made, place) if made.building?
          made.escape!
          fields = made.fields.keys.to_h do |field|
            [field, Variable.made(builder, field_label(name, field), made.value_of(field), place, lasting: lasting)]
          end
          new(builder, made.kind, fields, made.sites, site: site, name: name).tap do |variable|
            variable.start_beside_nil!(place)
            builder.nil_answers.flow_to_made_place(made, variable.nil_spot)
            variable.note_set_each_pass unless lasting
          end
        end

        # An object has no variable of its own: its fields have, and its flag for nil.
        def note_set_each_pass
          @set_each_pass = true
          @fields.each_value(&:note_set_each_pass)
          @builder.note_set_each_pass(@absent.name) if @absent
        end

        # Keeps a flag for nil where the place was found to hold nil.
        def start_beside_nil!(place)
          return unless @site && @builder.or_nil?(@site)

          beside_nil? ? keep_nil_beside!(0).write_absent(0) : MadeVariable.move_to_room!(@made_kind, @builder, place)
        end

        # What the flag holds from here on.
        def write_absent(given) = @absent.write_value(given)

        # The place setup left holding +start+, an object setup made (#keepable?), each field
        # starting from what setup left in it: an object setup left in one is a place of its own
        # there. One that holds itself, at any depth, has no end to keep by value, so it needs a room.
        def self.started(builder, name, start, place, within: [], site: nil)
          raise Making::NeedsRoom.new(start.class, builder) if within.any? { |outer| outer.equal?(start) }

          fields = fields_of(start).to_h do |field, value|
            if value.is_a?(DSL::Value)
              raise Refused.not_built_yet(place, "A place the game changes that starts as #{Variable.kind_words(start.class)} holding #{Variable.class_words(value)}")
            end

            builder.compiled_places.note_field_use(start, field, place)
            builder.compiled_places.note_unmade_read(start, field, place)
            [field, Variable.started(builder, field_label(name, field), value, place, within: [*within, start], site: site && [*site, field].freeze)]
          end
          new(builder, start.class, fields, site: site, start: start, name: name).tap do |variable|
            next unless site && builder.or_nil?(site)

            variable.beside_nil? ? variable.keep_nil_beside!(0) : move_to_room!(start.class, builder, place)
          end
        end

        # Is +start+ an object setup made whose place may keep it by value: one of a game's own
        # classes, with no methods of its own beside its class's.
        def self.keepable?(start)
          return false if UNKEPT_CLASSES.any? { |kind| start.is_a?(kind) } || start.class.name.to_s.start_with?("VBlank::")

          start.singleton_methods.empty?
        end

        # Is +value+ a record setup made (a Data, or a Struct frozen in setup) whose fields are
        # plain values? Nothing can change one, so every name for it is as good as a copy, and a
        # place keeps its fields as it keeps a record read from an Array (ArrayRecords). One that
        # holds an Array or an object keeps its identity through them, so it is no record.
        def self.record_value?(value)
          return false unless (value.is_a?(Data) || (value.is_a?(Struct) && value.frozen?)) && keepable?(value)

          fields_of(value).each_value.all? { |held| held.nil? || ArrayTable::KINDS.key?(Kinds.of(held)) }
        end

        # +record+, a record setup made, as an object kept by value.
        def self.as_made(record) = Made.new(record.class, fields_of(record))

        # Each field of +object+, a real object setup made, and what it holds.
        def self.fields_of(object)
          names = object.is_a?(Struct) || object.is_a?(Data) ? object.class.members : object.instance_variables
          names.to_h { |field| [field, Places.field_start(object, field)] }
        end

        def self.refuse_building!(made, place)
          raise Refused.not_built_yet(place, "#{Variable.kind_words(made.kind).sub(/\Aa/, "A")} kept in a place while its `initialize` runs")
        end

        def self.field_label(name, field) = :"#{name}_#{field.to_s.delete('@')}"

        # +made+, an object kept in variables, given to a place that keeps its objects by value. An
        # object of a room the build can see needs a room of many slots, which the build starts
        # again to make (Making::NeedsRoom).
        def self.refuse_placed!(made, place, builder = nil)
          kind = Variable.kind_words(made.kind).sub(/\Aa/, "A")
          raise Making::NeedsRoom.new(made.kind, builder) if made.roomed? && builder
          if made.roomed?
            raise Refused.not_built_yet(place, "#{kind} made as the game plays and changed after it is made, " \
                                               "kept in a place that lasts past the pass, a local set under a test, or an object kept by value,")
          end

          raise Refused.not_built_yet(place, "#{kind} that a `once` makes as the game plays, kept in a second place,")
        end

        # What the answer of a read past the end of an Array, kept in this place, is known by
        # (NilAnswers): asking the place for nil asks the reads that gave it.
        def nil_spot = [:made_place, __id__].freeze

        # What a read of the place gives: the object, its fields read from their variables.
        def read
          return @stand_in.read if @stand_in

          made = Made.new(@made_kind, @fields.transform_values(&:read), sites: @sites.dup.freeze).tap do |held|
            held.source = @site
            held.nil_spot = nil_spot
          end
          or_nil? ? OrNil.new(:made, @absent, absent: @absent, made: made, source: @site) : made
        end

        # +value+, an object kept by value of the place's class, written field by field.
        def write(value, place)
          return stand_in!(value, place) if @stand_in
          return note_choice(value, place) if @site && another_class?(value)
          return write_nil(place) if value.nil?
          return write_made_or_nil(value, place) if value.is_a?(OrNil) && value.made
          return become_or_nil!(place) if value.is_a?(OrNil) && value.room

          value = MadeVariable.as_made(value) if value.instance_of?(@made_kind) && MadeVariable.record_value?(value)
          MadeVariable.refuse_placed!(value, place, @builder) if value.is_a?(Made) && value.placed? && value.kind.equal?(@made_kind)
          MadeVariable.refuse_placed!(value, place) if value.is_a?(Made) && value.placed?
          # Another object setup made, which another name may change: the class needs a room.
          return want_room(value, place) if value.instance_of?(@made_kind) && MadeVariable.keepable?(value) && RubyCompiler.class_name(@made_kind)
          refuse_other_class!(value, place) unless value.is_a?(Made) && value.kind.equal?(@made_kind) && value.fields.keys == @fields.keys
          MadeVariable.refuse_building!(value, place) if value.building?

          write_fields(value, place)
          @absent&.write_value(0)
          self
        end

        def write_increase(_amount) = raise(IR::InvariantError, "an object has no number to increase")
        def write_decrease(_amount) = raise(IR::InvariantError, "an object has no number to decrease")

        private

        # nil written: the fields are left as they are.
        def write_nil(place)
          become_or_nil!(place)
          @absent&.write_value(1)
          self
        end

        # +value+, an object of the place's class kept by value or nil, written. Whether it is nil is read first, since
        # the fields may be its own.
        def write_made_or_nil(value, place)
          become_or_nil!(place)
          write_fields(value.made, place)
          @absent&.write_value(value.absent)
          self
        end

        def write_fields(value, place)
          value.escape!
          @builder.nil_answers.flow_to_made_place(value, nil_spot)
          @start = nil
          @builder.choices.note_given(@site, value, place) if @site
          note_sites(value.sites)
          @fields.each { |field, variable| variable.write(value.value_of(field), place) }
        end

        # Is +value+ an object that is none of the place's class, or may be none?
        def another_class?(value)
          case value
          when Choice then true
          when OrNil then value.choice || value.object_kinds.any? { |kind| !kind.equal?(@made_kind) }
          when Made then !value.kind.equal?(@made_kind)
          else MadeVariable.keepable?(value) && !value.instance_of?(@made_kind)
          end
        end

        # +value+, a part setup made, needs a room for its place to hold it, where the place holds objects kept by value.
        # The build that gives the class one starts again, so nothing is written here.
        def want_room(value, place)
          raise Making::NeedsRoom.new(@made_kind, @builder) unless @site

          @builder.choices.note_given(@site, @start, place) if @start
          @builder.choices.note_room_wanted(@site, @made_kind)
          stand_in!(value, place)
        end

        # +value+, an object of another class, makes the place a choice, from the next build on.
        def note_choice(value, place)
          refuse_other_class!(value, place) if @start.nil? && RubyCompiler.class_name(@made_kind).nil?

          @builder.choices.note_given(@site, @start || Made.new(@made_kind, {}), place)
          note_left_out(value, place)
        end

        # +sites+, those of an object written into the place now. A write where the place was
        # made, outside any test or loop the game makes since, runs on every path that reaches the
        # place, so the place holds that object alone after it; a write under one may be skipped,
        # so the place may hold what it held before too.
        def note_sites(sites)
          @sites = @builder.statement_mark.container.equal?(@made_in) ? sites.dup : @sites | sites
        end

        def refuse_other_class!(value, place)
          raise Refused.not_built_yet(place, "A place that holds #{Variable.kind_words(@made_kind)} made as the game plays, then is given #{written(value)},")
        end

        def written(value)
          return "#{Variable.class_words(value)} with other fields" if value.is_a?(Made) && value.kind.equal?(@made_kind)
          return "#{Variable.class_words(value)} that setup made" if MadeVariable.keepable?(value)

          Variable.class_words(value)
        end
      end
    end
  end
end
