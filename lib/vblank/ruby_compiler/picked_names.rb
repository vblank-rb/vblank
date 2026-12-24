# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A sound verb given a name the game picks as it plays: `beep(up ? :a : :b)`, or `tone` after
    # `tone = up ? :a : :b`. The console has no names, only the sound each one stands for, so the
    # build makes the line once for each name the pick can be, in a test on the name's number, as
    # a game writes it with `if`. Which names those are is known once the whole game is walked, so
    # the lines are made as the build ends (PickedNames).
    #
    # This is the walk's part: it finds such a call and hands it to the builder.
    module PickedNameCalls
      # The places of each sound verb of the builder that take a name, an argument's index or a
      # keyword, each with the kind of name it takes.
      BUILDER_NAME_PLACES = {
        beep: { 0 => :sound, duty: :duty, decay: :decay }.freeze,
        noise: { 0 => :noise, pitch: :noise_pitch, decay: :decay }.freeze,
        wave: { 0 => :wave_shape, 1 => :note, volume: :wave_volume }.freeze,
        play_song: { 0 => :song }.freeze,
        sound_driver_clock: { 0 => :clock }.freeze
      }.freeze

      # Is +name+ on +receiver+ a sound verb given a name the game picks, at a place that takes one?
      def picked_name_call?(receiver, name, arguments, keywords)
        places = name_places(receiver, name, arguments) or return false
        places.any? { |at, _| picked_name?(given_at(at, arguments, keywords)) }
      end

      def picked_name_call(node, receiver, name, arguments, keywords)
        places = name_places(receiver, name, arguments).select { |at, _| picked_name?(given_at(at, arguments, keywords)) }
        refuse_name_or_number!(node, name) if places.any? { |at, _| mixed?(given_at(at, arguments, keywords)) }

        picks = places.map { |at, kind| name_pick(at, kind, given_at(at, arguments, keywords)) }
        given = arguments.each_with_index.map { |each, at| places.key?(at) ? nil : beside_name(node, name, each) }
        kept = keywords.to_h { |at, each| [at, places.key?(at) ? nil : beside_name(node, name, each)] }
        forget_known_fields! unless verb_keeps_known_fields?(receiver, name)
        @builder.record_picked_name_call(receiver, name, given, kept, picks, place(node)) do |tried, tried_keywords|
          @builder.noting_verb_error do
            naming_game_line(node, name, tried + tried_keywords.values) { Calls.apply(receiver, name, tried, tried_keywords) }
          end
        end
        receiver.equal?(@builder) ? nil : receiver
      end

      private def name_places(receiver, name, arguments)
        return BUILDER_NAME_PLACES[name] if receiver.equal?(@builder)
        return unless name == :play

        case receiver
        when DSL::SongList, DSL::SoundEffectList then { 0 => :list_entry }
        when DSL::Sample then { volume: :volume, pitch: :sample_pitch }
        when DSL::Instrument, DSL::Silence
          arguments.each_index.to_h { |at| [at, :note] }.merge(volume: :volume, pitch: :sample_pitch)
        end
      end

      private def given_at(at, arguments, keywords) = at.is_a?(Integer) ? arguments[at] : keywords[at]

      # Is +given+ a name the game picks: one of several Symbols, one or nil, or one or a number?
      private def picked_name?(given)
        given.is_a?(Kinds::State) || (or_nil?(given) && given.kind == :state) || (mixed?(given) && given.symbol?)
      end

      private def name_pick(at, kind, given)
        unless or_nil?(given)
          return PickedNames::Pick.new(at: at, kind: kind, handle: state_in_variable(given, why: :picked_name).handle, nilable: false)
        end

        held = Kinds::State.new(handle: given.handle)
        PickedNames::Pick.new(at: at, kind: kind, handle: state_in_variable(held, why: :picked_name).handle,
                              nilable: !known_present?(given))
      end

      # +given+, handed to +name+ beside the picked name.
      private def beside_name(node, name, given) = verb_argument(node, name, given_or_stop(node, given, name))

      private def refuse_name_or_number!(node, name)
        refuse_not_built_with_fix!(node, "`#{name}` given a value that is a name or a number, as the game picks,",
                                   why: "`#{name}` takes a name, or a number written on its line, and the two are built differently.",
                                   fix: "To fix this, write an `if` with one `#{name}` in each branch, each with what it takes written out.")
      end
    end

    # The builder's part of a sound verb given a picked name (PickedNameCalls): where the line
    # runs, an empty branch, filled as the build ends with a test and the verb's line for each
    # name the pick can be.
    module PickedNames
      # One place of a call that takes a picked name: +handle+ is the variable that holds the
      # name's number, and +nilable+ says it may hold nil instead.
      Pick = Data.define(:at, :kind, :handle, :nilable)

      Call = Data.define(:body, :receiver, :verb, :arguments, :keywords, :picks, :place)

      # What one name of each kind is called.
      NOUNS = {
        sound: "sound", duty: "duty", decay: "decay", noise: "noise sound", noise_pitch: "noise pitch",
        wave_shape: "wave shape", note: "note", sample_pitch: "note", wave_volume: "volume", volume: "volume",
        song: "song", clock: "sound driver clock", list_entry: "entry of the list"
      }.freeze

      # The kinds where nil is the verb's own default.
      NIL_IS_DEFAULT = %i[duty decay noise noise_pitch sample_pitch].freeze

      # The most names a message lists.
      MOST_LISTED_NAMES = 12

      # Records the call of +verb+ on +receiver+ at +place+, with the names of +picks+ left out of
      # +arguments+ and +keywords+. The block calls the verb now with one name it takes, so what
      # the verb checks and sets up at its line happens there; the build's end takes that line out
      # again.
      def record_picked_name_call(receiver, verb, arguments, keywords, picks, place) # :nodoc:
        silent = is_a?(Builder::SilentSound)
        body = DSL::Condition.new(self, IR::Build.int(1)).open_branch
        begin
          tried = picks.reduce([arguments, keywords]) do |(given, kept), pick|
            name_given(given, kept, pick.at, silent ? nil : name_to_try(receiver, verb, pick.kind, place))
          end
          yield(*tried)
        ensure
          close_branch
        end
        return if silent

        (@ruby_compiler_picked_name_calls ||= []) << Call.new(body: body, receiver: receiver, verb: verb, arguments: arguments,
                                                              keywords: keywords, picks: picks, place: place)
      end

      # Makes the lines of each call recorded, once the names every variable can hold are known
      # (PerFrameVerbs#complete_late_scene_names).
      def complete_picked_name_calls # :nodoc:
        calls = @ruby_compiler_picked_name_calls or return
        @ruby_compiler_picked_name_calls = nil
        flow = writes = nil
        calls.each do |call|
          # One that was taken back with the lines it is in (#undo_to) is in none.
          next unless call.body.parent&.children&.any? { |child| child.equal?(call.body) }

          tested = under_game_test?(call.body)
          flow ||= StateFlow.new([@program, *@boot_inits], @zero_filled_lists || [],
                                 tables: @array_tables.numbers_by_name) { |write| under_game_test?(write) }
          writes ||= NameWrites.new(@program)
          others = call.picks.to_h { |pick| [pick, other_names_reaching_line(call, pick, flow, writes)] }
          others.each { |pick, names| names.each { |name| warn_of_name_not_taken(call, pick, name) } }
          record_in_place_of(call.body) { at_source(call.place) { record_name_arms(call, call.arguments, call.keywords, call.picks, tested, others) } }
        end
      end

      # The names that a sound verb does not take and can be given, each on a line that no test
      # keeps it from (IR::Guardrails::Checks::NameNoVerbTakes).
      def names_verbs_cannot_take = @ruby_compiler_names_not_taken ||= [] # :nodoc:

      private

      def name_given(arguments, keywords, at, name)
        return [arguments, keywords.merge(at => name)] unless at.is_a?(Integer)

        [arguments.dup.tap { |given| given[at] = name }, keywords]
      end

      def name_to_try(receiver, verb, kind, place)
        # A list is asked by number, so none of its names is needed yet.
        return 0 if kind == :list_entry

        names_taken(receiver, kind).first or
          raise Refused, "#{place}: `#{verb}` is given a name the game picks, and the game has no #{NOUNS.fetch(kind)}. " \
                         "To fix this, make one first."
      end

      def names_taken(receiver, kind)
        case kind
        when :sound then Audio::Sound::PRESETS.keys | @program.walk.select { |node| node.kind == :define_sound }.map(&:name)
        when :duty then Audio::Sound::SQUARE_HIGH_EIGHTHS.keys - %i[square]
        when :decay then Audio::Sound::FADE_STEP_SIXTY_FOURTHS.keys
        when :noise then Audio::Sound::NOISE_PRESETS.keys
        when :noise_pitch then Audio::Sound::NOISE_PRESETS.values.map { |preset| preset[:pitch] }.uniq
        when :wave_shape then Audio::Music::WAVE_SHAPES + %i[square]
        when :note, :sample_pitch then Audio::Music::NOTE_FREQUENCIES.keys
        when :wave_volume then Audio::Sound::WAVE_LEVEL_STEPS
        when :volume then DSL::Sample::VOLUME_LEVELS
        when :song then @songs.keys
        when :clock then %i[frames timer]
        when :list_entry then receiver.entry_keys
        end
      end

      # The names +pick+ can hold that its verb does not take, and that no test of the game's on
      # the way to the line keeps from it. nil is one where the pick can be nil and nil is not the
      # verb's own default.
      def other_names_reaching_line(call, pick, flow, writes)
        held = @state_names.held_by(pick.handle.name)&.to_a
        held ||= flow.trace(pick.handle.name).numbers&.map { |number| @ruby_compiler_states.invert[number] }
        possible = held.to_a.compact
        possible << nil if pick.nilable && !NIL_IS_DEFAULT.include?(pick.kind)
        (possible - names_taken(call.receiver, pick.kind)).select do |name|
          GameTestsOnWay.new(writes, pick.handle.name, state_number(name, call.place)).let_through?(call.body)
        end
      end

      def warn_of_name_not_taken(call, pick, name)
        note = IR::Guardrails::Checks::NameNoVerbTakes::Note.new(name: name, noun: NOUNS.fetch(pick.kind), verb: call.verb,
                                                                 line: call.place, taken: listed_names(names_taken(call.receiver, pick.kind)))
        names_verbs_cannot_take << note unless names_verbs_cannot_take.include?(note)
      end

      def record_name_arms(call, arguments, keywords, picks, tested, others)
        pick, *rest = picks
        return Calls.apply(call.receiver, call.verb, arguments, keywords) unless pick

        taken = names_taken(call.receiver, pick.kind)
        held = @state_names.held_by(pick.handle.name)&.to_a&.compact
        refuse_names_not_taken!(call, pick, held, others.fetch(pick), tested) if held
        nil_taken = pick.nilable && NIL_IS_DEFAULT.include?(pick.kind)
        arms = ((held || @ruby_compiler_states.keys.compact) & taken).map { |name| [name, state_number(name, call.place)] }
        arms << [nil, nil_state_number] if nil_taken
        stopped = others.fetch(pick).map { |name| [name, state_number(name, call.place)] }
        covered = (arms + stopped).map(&:first)
        unless held && (held - covered).empty? && (!pick.nilable || covered.include?(nil))
          stop_at_other_names(call, pick, arms + stopped)
        end
        stopped.each { |name, number| stop_at_name(call, pick, name, number) }
        return play_picked_entry(call, pick, arms, arguments, keywords) if pick.kind == :list_entry

        arms.each do |name, number|
          when_variable_holds(pick, number) { record_name_arms(call, *name_given(arguments, keywords, pick.at, name), rest, tested, others) }
        end
      end

      # A list plays an entry by its number, so each name sets the number of its entry and one
      # line plays it. A `play` line for each name is far more cartridge: on some consoles each
      # costs some bytes for every entry of the list.
      def play_picked_entry(call, pick, arms, arguments, keywords)
        entry = hidden_variable(:list_entry)
        arms.each do |name, number|
          when_variable_holds(pick, number) { entry.write_value(call.receiver.number_of(name)) }
        end
        Calls.apply(call.receiver, call.verb, *name_given(arguments, keywords, pick.at, entry))
      end

      def when_variable_holds(pick, number)
        DSL::Condition.new(self, IR::Build.binop(:==, pick.handle.node, IR::Build.int(number))).open_branch
        yield
        close_branch
      end

      # A name the pick can be that the verb does not take stops the game where the line plays it,
      # as Ruby raises there. Where the line is under no test of the game's, or none of the names
      # is one the verb takes, the build refuses it instead. +reaching+ are the names not taken
      # that no test keeps from the line.
      def refuse_names_not_taken!(call, pick, held, reaching, tested)
        taken = names_taken(call.receiver, pick.kind)
        other = reaching.compact.first
        return if other.nil? || (tested && held.intersect?(taken))

        noun = NOUNS.fetch(pick.kind)
        raise Refused, "#{call.place}: `#{call.verb}` can be given #{other.inspect}, which is no #{noun}. To fix this, give " \
                       "it the name of #{noun.match?(/\A[aeiou]/) ? "an" : "a"} #{noun}, one of #{listed_names(taken)}, or test " \
                       "for #{other.inspect} before this line."
      end

      # Stops the game where the variable holds +name+, which the verb does not take.
      def stop_at_name(call, pick, name, number)
        when_variable_holds(pick, number) { record_name_stop(call, pick, name.inspect) }
      end

      # Stops the game where the variable holds none of the names of +arms+.
      def stop_at_other_names(call, pick, arms)
        none = arms.map { |_, number| IR::Build.binop(:!=, pick.handle.node, IR::Build.int(number)) }
        DSL::Condition.new(self, none.reduce { |one, other| IR::Build.binop(:and, one, other) } || IR::Build.int(1)).open_branch
        record_name_stop(call, pick, pick.nilable ? "nil or a name" : "a name")
        close_branch
      end

      # A check of a number the game works out, so no warning says the game can stop.
      def record_name_stop(call, pick, given)
        record_stop("#{call.place}: `#{call.verb}` was given #{given}, which is no #{NOUNS.fetch(pick.kind)}. To fix this, " \
                    "give it one of #{listed_names(names_taken(call.receiver, pick.kind))}.", checked: true)
      end

      def listed_names(names)
        listed = names.first(MOST_LISTED_NAMES).map(&:inspect).join(", ")
        names.size > MOST_LISTED_NAMES ? "#{listed} and the rest" : listed
      end
    end
  end
end
