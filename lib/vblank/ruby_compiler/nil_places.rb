# frozen_string_literal: true

module VBlank
  module RubyCompiler
    module Kinds
      # A value the game works out that may be nil: a place that holds values of one kind, or nil,
      # read. nil takes no room of its own where the kind has a number to spare for it:
      #
      # * an object of a room: the number of no slot, below nought;
      # * a Symbol: a number of its own beside the names' (PerFrameVerbs#nil_state_number);
      # * true or false: a third number (NIL_FLAG) beside 1 and 0.
      #
      # A whole number or a fraction may be any number a variable holds, so it has none to spare, and
      # +absent+ is a variable beside it: 1 where the place holds nil, 0 otherwise.
      #
      # Not a Data: two are compared only by which object they are, since `==` of the handles they
      # hold would make a test of the game's.
      #
      # Method: a tagged union, with nil kept as a value no kind uses where one is free.
      class OrNil
        # What a place of true, false or nil holds for nil.
        NIL_FLAG = 2

        # What a place of an object of a room or nil holds for nil: the number of no slot.
        NIL_SLOT = -1

        attr_reader :kind, :handle, :absent, :room, :choice, :made, :array, :source, :pool

        # +choice+ is the Choice it is where it is not nil, +made+ the object kept by value, and +source+ the place it
        # was read from. +array+ is the Array it is where it is not nil (PooledArray).
        def initialize(kind, handle, absent: nil, room: nil, choice: nil, made: nil, array: nil, source: nil, pool: nil) # rubocop:disable Metrics/ParameterLists -- what a place may hold
          @kind = kind
          @handle = handle
          @absent = absent
          @room = room
          @choice = choice
          @made = made
          @array = array
          @source = source
          @pool = pool
        end

        # Is the value kept as the number of a slot, or where a row starts, or may it be?
        def slots? = !@room.nil? || !@array.nil? || !@pool.nil? || (!@choice.nil? && @choice.rooms?)

        # The classes of the objects it may be.
        def object_kinds = @choice ? @choice.members.map(&:kind).uniq : [@room&.kind || @made&.kind].compact

        # The nodes of the IR that reading the value reads.
        def nodes = [@handle.node, *@absent&.node, *(@made ? OrNil.made_nodes(@made) : [])]

        # ...and those that reading +made+, an object kept by value, does.
        def self.made_nodes(made)
          made.fields.each_value.flat_map do |held|
            case held
            when Made then made_nodes(held)
            when OrNil then held.nodes
            when State, Choice then [held.handle.node]
            when DSL::Value, DSL::Condition then [held.node]
            else []
            end
          end
        end

        # A test of whether the value is nil.
        def nil_test(builder) = test(builder, holds_nil: true)

        # A test of whether the value is not nil.
        def present_test(builder) = test(builder, holds_nil: false)

        # Ruby's truth of the value.
        def truth(builder)
          return present_test(builder) unless @kind == :flag

          condition(builder, :==, @handle, 1)
        end

        # The value, where it is known not to be nil.
        def held(builder)
          case @kind
          when :flag then condition(builder, :!=, @handle, 0)
          when :state then State.new(handle: @handle)
          when :object then Made.in_room(@room, @handle).tap { |made| made.source = @source }
          when :thing then DSL::Pool::Instance.new(@pool, @handle)
          when :choice then @choice
          when :made then @made
          when :array then @array
          else @handle
          end
        end

        private

        def test(builder, holds_nil:)
          case @kind
          when :flag then condition(builder, holds_nil ? :== : :!=, @handle, NIL_FLAG)
          when :state then condition(builder, holds_nil ? :== : :!=, @handle, builder.nil_state_number)
          when :object, :choice, :array, :thing then condition(builder, holds_nil ? :< : :>=, @handle, 0)
          else condition(builder, holds_nil ? :!= : :==, @absent, 0)
          end
        end

        def condition(builder, operator, handle, number)
          DSL::Condition.new(builder, IR::Build.binop(operator, handle.node, IR::Build.int(number)))
        end
      end

      # An object kept by value that a place which holds nil first was found to be given (Places::HeldKind): the name of
      # its class, and each field with its kind.
      MadeKind = Data.define(:kind_name, :fields) do
        def self.of(made)
          new(kind_name: made.kind.name, fields: made.fields.keys.map { |name| [name, MadeVariable.plain_kind(made.value_of(name))].freeze }.freeze)
        end

        def kind = Object.const_get(kind_name)
      end

      # The pool whose thing a place that holds nil was found to be given (ThingReference), by its
      # name.
      ThingKind = Data.define(:pool_name)

      # The pool of an Array drawn as sprites (PoolRoom) whose thing a place that holds nil was
      # found to be given, by its name: the place keeps the number of the thing's slot
      # (ObjectReference).
      PoolThingKind = Data.define(:pool_name)

      # Which routine gives a place which handle, or nil, and the calls each makes between its own
      # line that gives the place one and a line of it that reads the place. The walk reads the
      # handle the routine gave (FixedField), and Ruby the one that the call left there.
      class HandleGivers
        # A read by +routine+ of the place, which it gave +handle+, after +call+
        # (PerFrameVerbs::RoutineCall).
        Read = Data.define(:routine, :handle, :call)

        # How many calls the build had met: those of a routine by its name, and those of a name the
        # game picks (PerFrameVerbs::SceneByName).
        CallsMet = Data.define(:named, :picked)

        # The last line of the game that gave a handle or nil, for a refusal to name.
        attr_reader :place

        def initialize(builder)
          @builder = builder
          @given = Hash.new { |hash, routine| hash[routine] = [] }
          @calls_before = {}
          @reads = []
        end

        # The routine walked now gives the place +value+ at +place+.
        def note_given(value, place)
          return unless value.nil? || Kinds.read_only_handle?(value)

          body = @builder.walking_body
          @place = place
          @given[body&.routine] << value
          return if body&.on_played_side?

          @calls_before[body&.routine] = CallsMet.new(named: @builder.routine_calls.size, picked: @builder.scenes_by_name.size)
        end

        # The routine walked now reads +handle+ from the place. Did it make a call since it gave the
        # place a handle on every way to here?
        def note_read(handle)
          routine = @builder.walking_body&.routine
          before = @calls_before[routine] or return false

          calls = [*@builder.routine_calls.drop(before.named), *@builder.scenes_by_name.drop(before.picked).map(&:call)].select { |call| call.from == routine }
          calls.each { |call| @reads << Read.new(routine: routine, handle: handle, call: call) }
          calls.any?
        end

        # The names of the routines that +call+ may run. A `call` of a name the game picks has none
        # of its own.
        def routines_of(call) = call.to || @builder.routines_of_name_call(call)

        # What the calls before those reads can give the place, and is not what the read gave.
        def given_by_calls
          edges = @builder.routine_call_edges
          @reads.uniq.flat_map do |read|
            others = @given.reject { |routine, _| routine == read.routine }
            others.select { |routine, _| @builder.routine_reaches?(edges, routines_of(read.call), routine) }.values.flatten.reject { |value| value.equal?(read.handle) }
          end
        end
      end

      # A place that has been given nil and nothing else, as far as this build has seen. It takes its
      # kind from the first other value it is given, and the game is built again from the start
      # knowing that kind (Places::HeldKind), since code walked before that read it as nil.
      class NilVariable < Variable
        # A new place holding nil where it is written.
        def self.made(builder, name, site, place)
          new(builder, name, site, place, counted: false).write(nil, place)
        end

        # A place setup left holding nil.
        def self.started(builder, name, site, place)
          builder.choices.given_lines.note_nil_start(site)
          new(builder, name, site, place, counted: true)
        end

        def initialize(builder, name, site, place, counted:)
          super(builder, nil, nil, site: site)
          @name = name
          @counted = counted
          @givers = (HandleGivers.new(builder) if counted)
          kind = builder.held_kind(site, place)
          @held = kind && held_variable(kind)
          note_held_set_each_pass
        end

        # The place of the value it holds beside nil, or nil where it has only held nil.
        attr_reader :held

        def kind = @held&.kind

        # The variables beside the one the place keeps what it holds in.
        def beside_names = @held ? @held.beside_names : []
        def handle = @held&.handle

        # The place's FixedField, or nil where it holds anything else.
        def fixed_field = @held.is_a?(FixedField) ? @held : nil
        def or_nil? = true

        def kept_value(names) = @held ? names.variable_place(@held) : IR::NamedState::Constant.new(value: nil)

        def read
          @read_while_empty = true if @held.nil?
          @builder.unmade_handles.note_read_from(@site, @held) if @nil_after_made && @held.is_a?(FixedField)
          @builder.choices.note_read_after_call(self) if @givers && @held.is_a?(FixedField) && @givers.note_read(@held.read)
          @held&.read
        end
        def read_after(given) = @held&.read_after(given)

        def write(value, place)
          @givers&.note_given(value, place)
          @builder.choices.given_lines.note(@site, value, place) if value.nil? || one_of_several?(value) || Kinds.read_only_handle?(value)
          if @held.nil?
            @nil_after_made = @counted if value.nil?
            return self if value.nil?

            learn(value, place)
          end
          if @held.is_a?(FixedField) && (@held.needs_pick?(value) || (value.nil? && @held.nameable_apart?) || (one_of_several?(value) && @held.nameable_with?))
            become_choice!([*@held.seen, value].compact, place)
            return self
          end
          @held.write(value, place)
          note_handle_given(value) if @counted && @held.is_a?(FixedField)
          self
        end

        # The place is set to several handles setup made as the game plays: from the next build on
        # it keeps the number of the handle it holds (ChoiceVariable), as a place that holds one of
        # several objects does. +handles+ are those it has held or is given.
        def become_choice!(handles, place)
          handles.each { |each| @builder.choices.note_given(@site, each, place) }
          @builder.choices.note_undecided(@site)
          @builder.choices.note_choice_found(@site)
          @builder.note_or_nil(@site)
        end

        # Keeps which handle the place holds from the next build on, where a call between the line
        # that gave it one and a line that reads it can give it another, or nil (HandleGivers).
        def become_choice_if_calls_give_another!
          return unless @held.is_a?(FixedField) && @held.nameable_with?

          given = @givers.given_by_calls
          return if given.empty? || (given.include?(nil) && !@held.nameable_apart?)

          become_choice!(@held.seen, @givers.place)
        end

        # A handle (a sprite, a table) is about to be written inside a branch or loop played.
        # Until that line has run the place holds nil, so it keeps which handle it holds and nil
        # (ChoiceVariable), and a test of it answers as Ruby does, from the next build on.
        def note_handle_written_in_branch(value, place)
          return unless Kinds.read_only_handle?(value) && (@held.nil? || @held.is_a?(FixedField))

          become_choice!([*@held&.seen, value].uniq, place)
        end

        def write_increase(amount) = @held.write_increase(amount)
        def write_decrease(amount) = @held.write_decrease(amount)

        private

        # Is +value+ read from a place that keeps which of several it holds?
        def one_of_several?(value) = value.is_a?(Choice) || (value.is_a?(OrNil) && !value.choice.nil?)

        # The place is given +handle+. Where the line that makes the handle gives it here, the place
        # holds nil until that line runs, and no longer. Given by any other line, or where a line
        # sets the place back to nil, the place can hold nil after the handle is made, and only the
        # place can say so (UnmadeHandles::HeldPlace).
        def note_handle_given(handle)
          @nil_after_made ||= !@builder.unmade_handles.just_made?(handle)
          @builder.unmade_handles.note_given(@site)
        end

        def learn(value, place)
          return learn_thing(value, place) if value.is_a?(DSL::Pool::Instance) || (value.is_a?(OrNil) && value.kind == :thing)
          return learn_handle(value, place) if Kinds.read_only_handle?(value)
          return learn_array(value, place) if @builder.made_arrays.array?(value) || (value.is_a?(OrNil) && value.array)

          kind = kind_given(value, place)
          kind == :choice ? @builder.choices.note_choice_found(@site) : @builder.note_held_kind(@site, kind)
          @held = held_variable(kind)
          note_held_set_each_pass
          # It held nil before, as code walked again will read it.
          @held.become_or_nil!(place) if kind == :choice
        end

        # A place given a thing of a pool (ThingReference): it keeps the number of the thing's slot.
        # One kept past the pass would hold the number of a slot that another thing may take, so it
        # is refused.
        def learn_thing(value, place)
          raise Refused.not_built_yet(place, "A thing drawn as a sprite, kept in a place that lasts past the pass,") if @counted

          kind = ThingKind.new(pool_name: pool_of(value).name)
          @builder.note_held_kind(@site, kind)
          @held = held_variable(kind)
          note_held_set_each_pass
        end

        # A place the walk makes (a local of the pass, a test's answer) is set on every pass before
        # it is read, so a load has nothing to put back in the variable it keeps. One of setup's
        # (+counted+) lasts.
        def note_held_set_each_pass
          @held.note_set_each_pass if !@counted && @held.is_a?(Variable)
        end

        # The pool of the thing +value+ is, or of the thing it may be.
        def pool_of(value) = value.is_a?(OrNil) ? value.pool : Places.field_start(value, :@pool)

        # A place given a handle setup made (a status bar a routine declares and another moves)
        # holds that one handle from here on: it is made once, where its line is built, and no pass
        # makes another. Where a line walked before this one read the place as nil, and Ruby may
        # have it set by then, the place keeps which handle it holds from the next build on.
        def learn_handle(value, place)
          @held = FixedField.new(value, @builder)
          @builder.unmade_handles.note_beside_nil(value) if @counted
          become_choice!([value], place) if @read_while_empty
        end

        # A place given an Array holds one of several or nil (ArrayPools) from the next build on.
        def learn_array(value, _place)
          @builder.note_or_nil(@site)
          @builder.array_pools.note_counted(@site) if @counted
          @held = ArrayReference.new(@builder, @name, @site, nil, counted: @counted)
        end

        # The kind of +value+, or the name of its class where it is an object.
        def kind_given(value, place)
          value = value.room if value.is_a?(OrNil) && value.room
          value = value.choice if value.is_a?(OrNil) && value.choice
          case value
          when Choice then :choice
          when OrNil
            return kind_given(value.made, place) if value.made

            value.kind
          when ObjectRoom then value.kind.name
          when PoolRoom then PoolThingKind.new(pool_name: value.pool.name)
          when String then :words
          when Mixed then :number
          when Made
            return PoolThingKind.new(pool_name: value.room.pool.name) if value.in_room? && value.room.is_a?(PoolRoom)

            return MadeKind.of(value) if MadeVariable.flaggable?(value)

            MadeVariable.move_to_room!(value.kind, @builder, place) unless value.in_room?
            value.kind.name
          else
            # A Hash a literal made is one of a choice too (ChoiceVariable.made_hash_given).
            return :choice if value.instance_of?(Hash) && @builder.hash_made_in_walk?(value)
            return Kinds.of(value) || Variable.refuse_unknown_kind!(value, place) unless MadeVariable.keepable?(value)

            # A part setup made is one of a choice, unless its class's room holds it: that is decided when the build ends.
            @builder.room_class?(value.class) ? value.class.name : :choice
          end
        end

        # A variable of +kind+, holding nil at power-on, or nil where +kind+ names a class whose room
        # no line has made in this build yet, and no build before told of (the next one will).
        # The variable that holds what the place is given. That of a place setup made lasts.
        def held_variable(kind) = @counted ? @builder.noting_lasting_places { variable_of(kind) } : variable_of(kind)

        def variable_of(kind)
          return ChoiceVariable.new(@builder, @name, @site, counted: @counted) if kind == :choice
          # Nil, a String and a whole number in one place: nil and the String are values of the
          # byte beside its number.
          if kind == :words && @builder.mixed_words?(@site)
            name = @builder.compiled_places.name_beside_setup(@name)
            return mixed_nil_variable(@builder.reserve_free_variable_name(name), :number)
          end
          return WordsVariable.holding_nil(@builder, @name, @site, counted: @counted) if kind == :words

          name = @builder.reserve_free_variable_name(@builder.compiled_places.name_beside_setup(@name))
          return mixed_nil_variable(name, kind) if %i[flag number].include?(kind) && (@builder.mixed_nil?(@site) || @builder.mixed_words?(@site))
          # A Symbol or a fraction came first, and then another kind: the number's slot holds each.
          return mixed_nil_variable(name, :number) if %i[state fraction].include?(kind) && @builder.mixed_nil?(@site)

          case kind
          when MadeKind then MadeVariable.absent(@builder, name, kind, @site)
          when PoolThingKind
            ObjectReference.new(@builder, name, @builder.pool_room_named(kind.pool_name), counted: @counted, start: OrNil::NIL_SLOT,
                                                                                          or_nil: true, site: @site)
          when ThingKind then ThingReference.new(@builder, name, @builder.declared_pool_named(kind.pool_name), site: @site, or_nil: true)
          when :number, :fraction
            # The number is read only where the place is not nil, after a line has written it, so
            # what it starts at is no number the place holds.
            number = @builder.declaring_unread_start { @builder.var(name, kind == :number ? 0 : 0.0) }
            or_nil(number, kind, absent: Variable.absent_variable(@builder, name, 1, local: @name))
          when :flag then or_nil(@builder.var(name, OrNil::NIL_FLAG, width: :byte), kind)
          when :state then or_nil(Variable.state_variable(@builder, name, @builder.nil_state_number, nil), kind)
          else
            room = @builder.object_room_named(kind)
            room && ObjectReference.new(@builder, name, room, counted: @counted, start: OrNil::NIL_SLOT, or_nil: true, site: @site)
          end
        end

        # A place of true or false and a whole number that holds nil too (Mixed): nil from power-on.
        def mixed_nil_variable(name, kind)
          Variable.new(@builder, @builder.var(name, 0), kind, site: @site).tap do |made|
            made.become_mixed_nil!(nil, start_nil: true)
            made.mix_as_known!(nil)
          end
        end

        def or_nil(handle, kind, absent: nil) = Variable.new(@builder, handle, kind, site: @site, or_nil: true, absent: absent)
      end
    end
  end
end
