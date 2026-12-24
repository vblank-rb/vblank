# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A verb given a name the game picks as it plays: `beep(up ? :a : :b)`, or `tone` after
    # `tone = up ? :a : :b`. The console has no names, only what each one stands for, so the build
    # makes the line once for each name the pick can be, in a test on the name's number, as a game
    # writes it with `if`.
    #
    # A sound verb's lines are made as the build ends, once every name is known (PickedNames). Any
    # other verb's are walked where the line is, with the names found so far, and a name found later
    # has the game built again (#picked_value_call).
    #
    # This is the walk's part.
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

      # The methods of a handle that keep the value they are given, or ask about it, beside the
      # writers, whose names end in `=`. What they are given is no name of theirs.
      KEEPING_VALUE_METHODS = %i[spawn << push append unshift].freeze

      # Is +name+ on +receiver+ given a name the game picks, where Walk#verb_call does not meet it:
      # a verb walked as it is written (an effect's, `flash_screen`), a method of a handle
      # (`hero.face`), or a verb given a name or nil?
      def walked_verb_given_name?(receiver, name, arguments, keywords)
        return false if library_walk?
        return false unless any_given?(arguments, keywords) { |given| picked_value?(given) }
        return handle_method_takes_name?(receiver, name) unless receiver.equal?(@builder)
        return false unless receiver.respond_to?(name, true)

        method = Calls.behind_setup_walker(receiver.method(name))
        return true if Calls.walked_library_method?(method) && Calls::VERB_MODULES.include?(method.owner)

        # `call` stops the game on nil as it is (#stops_given_nil?).
        name != :call && Calls.verb?(receiver, name) && any_given?(arguments, keywords) { |given| or_nil?(given) && picked_value?(given) }
      end

      # Where the classes of the handles a game is given are, the pool's thing among them.
      HANDLE_NAMESPACES = %w[VBlank::DSL:: VBlank::Effects::].freeze

      private def handle_method_takes_name?(receiver, name)
        return false if name.end_with?("=") || KEEPING_VALUE_METHODS.include?(name)
        return false if receiver.is_a?(DSL::Value) || receiver.is_a?(DSL::Condition) || receiver.is_a?(DSL::Scene)
        return false unless receiver.respond_to?(name)

        Calls.behind_setup_walker(receiver.method(name)).owner.name&.start_with?(*HANDLE_NAMESPACES) || false
      end

      # Is +given+ a name the game picks, or one or nil?
      private def picked_value?(given) = given.is_a?(Kinds::State) || (or_nil?(given) && given.kind == :state)

      # The line of +name+ once for each name its first picked argument can be, each in a test on
      # the pick's number. The next picked argument is met as each of those is applied.
      def picked_value_call(node, receiver, name, arguments, keywords)
        at = arguments.index { |each| picked_value?(each) } || keywords.find { |_, each| picked_value?(each) }.first
        pick = at.is_a?(Integer) ? arguments[at] : keywords[at]
        read = name_pick(at, nil, pick)
        line = PickedNames::Line.new(verb: name, receiver: receiver, handle: read.handle,
                                     site: [@found.file, node.location.start_offset, at].freeze, place: place(node))
        forget_known_fields! unless verb_keeps_known_fields?(receiver, name)
        names = @builder.picked_names(line.site, read.handle)
        names += [nil] if read.nilable
        names.each do |each|
          picked_arm(node, line, each) { apply(node, receiver, name, *arguments_with(arguments, keywords, at, each)) }
        end
        # Under another pick of the same line, a line that takes no name is that pick's fault: its
        # name is the one refused.
        raise line.refused_names.values.first if line.taken.empty? && !line.refused_names.empty? && @picked_arm_open

        line.refused.each_key { |each| stop_at_refused_name(line, each) }
        @builder.record_picked_line(line)
        # `color` gives back a name as the color's number, which a verb that paints takes only
        # written in the program. The pick itself is a color wherever one is taken.
        return pick if name == :color

        line.gives_name ? pick : line.answer&.read
      end

      private def arguments_with(arguments, keywords, at, name)
        return [arguments, keywords.merge(at => name)] unless at.is_a?(Integer)

        [arguments.dup.tap { |given| given[at] = name }, keywords]
      end

      # One line of +line+'s verb, that of +name+, under a test for it. What the line gives back is
      # kept as the two sides of an `if` keep theirs. Where the verb refuses the name, what it
      # recorded is taken back and its words are kept in +line+.
      private def picked_arm(node, line, name)
        mark = @builder.undo_mark
        if_node = open_name_test(line, name)
        @builder.note_game_test(if_node)
        scope = @scopes.last
        refusal = nil
        recorded_side(scope, scope.keys) do
          answer = nil
          under_pick = @picked_arm_open
          @picked_arm_open = true
          begin
            @builder.refuse_unknown_picture!(name) if line.verb == :blit && line.receiver.equal?(@builder)
            answer, used = @builder.noting_named_numbers([name]) { yield }
            refuse_name_read_as_number!(line, name) if used[name] == :read
          rescue ArgumentError, TypeError, BuildError => e
            refusal = e
          ensure
            @picked_arm_open = under_pick
          end
          # A line whose answer nothing uses keeps none: a drawing verb gives back what it recorded.
          keep_picked_answer(node, line, answer, name) unless refusal || unused?(node)
        end
        return line.taken[name] = if_node unless refusal

        @builder.undo_to(mark)
        line.refused[name] = refusal
      end

      # A verb reads a variable by the name it is handed where it takes a number (NamedNumbers). A
      # name that is no number of the game's would read a variable that nothing set.
      private def refuse_name_read_as_number!(line, name)
        return if number_local_named(name)

        raise Refused, "#{line.place}: `#{line.verb}` is given a name the game picks, and it takes a number there. " \
                       "#{name.inspect} is no number of the game. To fix this, give it a number."
      end

      private def open_name_test(line, name)
        number = name.nil? ? @builder.nil_state_number : @builder.state_number(name, line.place)
        DSL::Condition.new(@builder, IR::Build.binop(:==, line.handle.node, IR::Build.int(number))).open_branch
      end

      private def stop_at_refused_name(line, name)
        open_name_test(line, name)
        @builder.record_stop(PickedNames.name_not_taken_message(line.place, line.verb, name), checked: true)
        @builder.close_branch
      end

      private def keep_picked_answer(node, line, answer, name)
        # A node is what the build recorded, which a game never reads.
        return if answer.nil? || answer.equal?(line.receiver) || answer.is_a?(IR::Node)
        # A verb that gives back its name gives back the pick. Asked of the object: a number the
        # game works out answers `==` with a test, not with yes or no.
        return line.gives_name = true if answer.equal?(name)

        keep_in_picked_variable(node, line, answer)
      end

      private def keep_in_picked_variable(node, line, answer)
        line.answer = keep_answer(node, line.answer, answer, :picked_answer)
      rescue Refused
        # A thing (a spot on the screen) has no number a variable can hold for it.
        raise Refused, "#{line.place}: `#{line.verb}` gives back a thing here, so it takes only a name written on its line. " \
                       "To fix this, write one `#{line.verb}` line for each name, in the branches of an `if` or a `case`."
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

      # A line of +verb+ walked once for each name its pick could be. +handle+ holds the pick's
      # number, +site+ is what the line is known by from one build of the game to the next,
      # +taken+ is the test of each name the verb took, and +refused+ the error of each it did not.
      class Line
        attr_reader :verb, :receiver, :handle, :site, :place, :taken, :refused
        # What the line gives back, in a variable, and whether it gives back its name.
        attr_accessor :answer, :gives_name

        def initialize(verb:, receiver:, handle:, site:, place:)
          @verb = verb
          @receiver = receiver
          @handle = handle
          @site = site
          @place = place
          @taken = {}
          @refused = {}
        end

        def tried = taken.keys | refused.keys

        # The names the verb did not take, nil aside: nil never refuses a build.
        def refused_names = refused.except(nil)

        # Is the line in the program still, not taken back with the lines it is in?
        def kept? = taken.empty? || taken.values.any? { |test| test.parent&.children&.any? { |child| child.equal?(test) } }
      end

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

      # What the game says as it stops on a name that +verb+ does not take.
      def self.name_not_taken_message(place, verb, name)
        "#{place}: `#{verb}` was given #{name.inspect}, which it does not take. To fix this, test for #{name.inspect} " \
          "before this line."
      end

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
          flow ||= state_flow
          writes ||= NameWrites.new(@program)
          others = call.picks.to_h { |pick| [pick, other_names_reaching_line(call, pick, flow, writes)] }
          others.each { |pick, names| names.each { |name| warn_of_name_not_taken(call, pick, name) } }
          record_in_place_of(call.body) { at_source(call.place) { record_name_arms(call, call.arguments, call.keywords, call.picks, tested, others) } }
        end
      end

      # The names a pick held in +handle+, on the line known by +site+, can be, as far as the build
      # has seen.
      def picked_names(site, handle) # :nodoc:
        found = @state_names.held_by(handle.name)&.to_a || @ruby_compiler_states.keys
        (found | @ruby_compiler_places.picked_names_known(site)).compact
      end

      def record_picked_line(line) = (@ruby_compiler_picked_lines ||= []) << line # :nodoc:

      # Did each line walked once for each name (PickedNameCalls#picked_value_call) have every name
      # its pick can be? One found late has the game built again, knowing it. Then a name the verb
      # does not take is judged as a sound verb's is.
      def complete_picked_lines # :nodoc:
        lines = @ruby_compiler_picked_lines or return
        @ruby_compiler_picked_lines = nil
        flow = state_flow
        writes = nil
        lines.select(&:kept?).each do |line|
          held = names_held(line.handle, flow)
          late = (held || @ruby_compiler_states.keys).compact - line.tried
          next late.each { |name| @ruby_compiler_places.note_picked_name(line.site, name) } unless late.empty?

          # A verb that takes none of the names says why, as of a line with the name written out.
          # Where the names the pick can be are not known, each name it refused only stops the game.
          raise line.refused_names.values.first if line.taken.empty? && !line.refused_names.empty?

          refused = held ? line.refused.slice(*held.compact) : {}
          refused[nil] = line.refused[nil] if line.refused.key?(nil)
          judge_refused_names(line, refused, writes ||= NameWrites.new(@program)) unless refused.empty?
        end
      end

      # The names that a sound verb does not take and can be given, each on a line that no test
      # keeps it from (IR::Guardrails::Checks::NameNoVerbTakes).
      def names_verbs_cannot_take = @ruby_compiler_names_not_taken ||= [] # :nodoc:

      private

      # The Symbols each variable may hold, followed through the program as it is built so far, for
      # the names a picked name can be. A variable's start that no line reads is none of them.
      def state_flow
        StateFlow.new([@program, *@boot_inits], @zero_filled_lists || [], unread: unread_starts,
                                                                         tables: @array_tables.numbers_by_name) { |write| under_game_test?(write) }
      end

      # The names the variable of +handle+ can hold, or nil where the build cannot follow them.
      def names_held(handle, flow)
        held = @state_names.held_by(handle.name)&.to_a
        held || flow.trace(handle.name).numbers&.map { |number| @ruby_compiler_states.invert[number] }
      end

      # A verb that takes some of the names is refused under no test of the game's, and warned of
      # otherwise. nil is only ever warned of. +test+ is a statement where the line is.
      def judge_refused_names(line, refused, writes, test: line.taken.values.first)
        name, error = refused.except(nil).first
        unless name.nil? || (line.taken.any? && under_game_test?(test))
          raise Refused, "#{line.place}: `#{line.verb}` can be given #{name.inspect}, which it does not take. To fix this, test " \
                         "for #{name.inspect} before this line. With #{name.inspect} written out: #{why_refused(line, error)}"
        end
        return unless test

        refused.each do |each, why|
          number = each.nil? ? nil_state_number : state_number(each, line.place)
          next unless GameTestsOnWay.new(writes, line.handle.name, number).let_through?(test)

          note = IR::Guardrails::Checks::NameNoVerbTakes::Note.new(name: each, noun: nil, verb: line.verb, line: line.place,
                                                                   taken: nil, why: why_refused(line, why))
          names_verbs_cannot_take << note unless names_verbs_cannot_take.any? { |other| other.to_h.except(:why) == note.to_h.except(:why) }
        end
      end

      def why_refused(line, error) = error.message.delete_prefix("#{line.place}: ")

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
        held = names_held(pick.handle, flow)
        possible = held.to_a.compact
        possible << nil if pick.nilable && !NIL_IS_DEFAULT.include?(pick.kind)
        (possible - names_taken(call.receiver, pick.kind)).select do |name|
          GameTestsOnWay.new(writes, pick.handle.name, state_number(name, call.place)).let_through?(call.body)
        end
      end

      def warn_of_name_not_taken(call, pick, name)
        note = IR::Guardrails::Checks::NameNoVerbTakes::Note.new(name: name, noun: NOUNS.fetch(pick.kind), verb: call.verb,
                                                                 line: call.place, taken: listed_names(names_taken(call.receiver, pick.kind)),
                                                                 why: nil)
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
