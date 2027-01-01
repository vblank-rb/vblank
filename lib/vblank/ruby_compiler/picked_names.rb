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
    #
    # Method: The Trick (Jones, Gomard and Sestoft, 4.8.3): the line once for each name the pick can
    # be, under a test of which it is.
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

      # May a verb or a handle's method be given a value here that the game picks, where only one
      # written in the program goes (#written_value_call)?
      def takes_picked_value?(receiver, name, arguments, keywords)
        return false if library_walk?
        return false unless any_given?(arguments, keywords) { |given| picked_value_shape?(given) }
        return handle_method_takes_name?(receiver, name) unless receiver.equal?(@builder)
        return false unless receiver.respond_to?(name, true)
        return false if name == :call && hash_may_pick_scenes?(arguments.first)

        Calls::VERB_MODULES.include?(Calls.behind_setup_walker(receiver.method(name)).owner)
      end

      # Is +given+ a Hash for `call` that names a scene, or a routine not declared yet, which may
      # be one? Which scene is up is read from the number itself, so the line is never written
      # out for each value: a working-out keeps `call`'s own refusal, which says what to do.
      private def hash_may_pick_scenes?(given)
        given.is_a?(Hash) && !given.values.all? { |name| @builder.declared_function_names.include?(name) }
      end

      # A verb given a value where only one written in the program goes, which the game picks from
      # known ones (`beep(up ? 440 : 880)`, `leading_zeros: n > 3`), builds as the line once for
      # each, as a picked name does. The block builds the line with the arguments it is given. A
      # value the game works out (`beep(n * 10)`) is left to the verb's own refusal.
      def written_value_call(node, receiver, name, arguments, keywords, &build)
        before = @builder.statement_mark
        mark = @builder.undo_mark
        refusal = answer = nil
        begin
          answer = yield(arguments, keywords)
          unwritten = unwritten_since(node, name, before)
          return answer unless unwritten
        rescue PickedNames::LineRefused
          raise
        rescue ArgumentError, TypeError, BuildError => e
          refusal = e
        end
        picks = refused_picks(node, name, arguments, keywords, &build)
        if picks.empty?
          raise refusal if refusal

          return answer
        end

        @builder.undo_to(mark)
        at, part, values = picks.first
        building_picked_lines(node, name, -> { picks.map { |pick| pick.last.size } }) do
          value_lines(node, receiver, name, arguments, keywords, at, part, values, refusal || unwritten, &build)
        end
      end

      # Runs the block, which builds the lines of +node+, after it refuses more of them than
      # MOST_PICKED_LINES. +counts+ gives how many values each thing picked on the line has; it is
      # asked once, for the whole line, and not again for the lines inside it.
      private def building_picked_lines(node, name, counts)
        open = (@ruby_compiler_picked_lines_open ||= {}.compare_by_identity)
        return yield if open.key?(node)

        open[node] = true
        begin
          PickedNames.refuse_too_many_lines!(place(node), name, counts.call)
          yield
        ensure
          open.delete(node)
        end
      end

      # What is said of the lines recorded since +before+ where they hand the game's number to a
      # place that takes only a written one, or nil.
      private def unwritten_since(node, name, before)
        IR::Verifier.unwritten_value_error(@builder.recorded_after(before) || []) || color_of_game_numbers(node, name)
      end

      # What is said of a color made from a number the game picks, where its amounts turn out to
      # be any after all. Nil for every other verb.
      private def color_of_game_numbers(node, name)
        return unless COLOR_MAKERS.include?(name)

        Refused.new("#{place(node)}: `#{name}` makes a color from a number the game works out, and nothing can draw " \
                    "with it. To fix this, write each color in the program.")
      end

      # Is +given+ a test or a number the game reads or works out, or a Range with such an end? A
      # variable that keeps a name is not: its number stands for the name, so a line with that
      # number written in would be another line, and the verb says what it was given instead.
      private def picked_value_shape?(given)
        return true if given.is_a?(DSL::Condition)
        return [given.low, given.high].any? { |each| picked_value_shape?(range_end(each)) } if given.is_a?(Walk::PlayedRange)

        given.is_a?(DSL::Value) && given.names.nil? && %i[var_ref list_get table_get binop].include?(given.node.kind) &&
          DSL::Value.fixed_number(given).nil?
      end

      private def range_end(each) = each.is_a?(Order::Taken) ? each.value : each

      # Each argument a line is built once for each value of: where it is, the end of a Range it
      # is at where it is in one, and those values. Of the arguments the game picks from known
      # values, the ones the verb refuses. A number the verb takes as the game works it out is
      # left as it is, such as the number of `draw_number n, ..., digits: up ? 2 : 4`. None where
      # no argument is picked from known values.
      private def refused_picks(node, name, arguments, keywords, &build)
        many, picks = pickable_values(node, arguments, keywords).partition { |pick| pick.last.size > PickedNames::MOST_LINES }
        many.each { |pick| refuse_too_many_values!(node, name, arguments, keywords, pick, picks + many, &build) }
        return picks if picks.size < 2

        refused = picks.select { |pick| refused_alone?(node, name, arguments, keywords, pick, picks, &build) }
        refused.empty? ? picks.first(1) : refused
      end

      # +pick+ can be more values than a line is built for. Where the verb refuses it, and takes
      # the line with each of +picks+ written out, the refusal says how many there are. A number
      # the verb takes as the game works it out is not refused.
      private def refuse_too_many_values!(node, name, arguments, keywords, pick, picks, &build)
        return unless refused_alone?(node, name, arguments, keywords, pick, picks, &build)
        return if refused_alone?(node, name, arguments, keywords, nil, picks, &build)

        PickedNames.refuse_too_many_values!(place(node), name, pick.last.size)
      end

      # Each argument the game picks from known values, as #refused_picks gives one. Where two
      # read the same variable, the first stands for both.
      private def pickable_values(node, arguments, keywords)
        places = arguments.each_with_index.map { |given, at| [at, given] } + keywords.to_a
        read = {}
        places.flat_map do |at, given|
          parts = given.is_a?(Walk::PlayedRange) ? { low: range_end(given.low), high: range_end(given.high) } : { nil => given }
          parts.filter_map do |part, each|
            next unless picked_value_shape?(each)
            next if each.is_a?(DSL::Value) && each.node.kind == :var_ref && !read[each.node.name].nil?

            read[each.node.name] = true if each.is_a?(DSL::Value) && each.node.kind == :var_ref

            values = each.is_a?(DSL::Condition) ? [1, 0] : @builder.picked_numbers(value_site(node, at, part), each)
            [at, part, values] if values
          end
        end
      end

      # Is +pick+ refused where each other of +picks+ is given the first of its values? The line is
      # built to find out, and taken back.
      private def refused_alone?(node, name, arguments, keywords, pick, picks)
        mark = @builder.undo_mark
        before = @builder.statement_mark
        given, words = (picks - [pick]).reduce([arguments, keywords]) do |(each, named), (at, part, values)|
          arguments_with(each, named, at, written_at(node, at.is_a?(Integer) ? each[at] : named[at], part, values.first))
        end
        yield(given, words)
        !unwritten_since(node, name, before).nil?
      rescue PickedNames::LineRefused
        raise
      rescue ArgumentError, TypeError, BuildError
        true
      ensure
        @builder.undo_to(mark)
      end

      # +value+ as written where +given+ is, or at the end +part+ of the Range there.
      private def written_at(node, given, part, value)
        return written_number(given, value) unless part

        range = settled_range(given, node)
        range_of_known_ends(range.with(part => written_number(part == :low ? range.low : range.high, value)))
      end

      # +value+, one of the numbers +given+ can be, as a game writes it.
      private def written_number(given, value)
        return value == 1 if given.is_a?(DSL::Condition)

        given.fraction? ? PickedNames.float_kept_as(value, given.fraction_bits) : value
      end

      private def value_site(node, at, part) = [@found.file, node.location.start_offset, at, part].freeze

      # The line once for each of +values+ that the argument at +at+ can be, as #picked_value_call
      # builds one for each name. +refusal+ is what the verb said of the value as it was.
      private def value_lines(node, receiver, name, arguments, keywords, at, part, values, refusal, &build)
        given = at.is_a?(Integer) ? arguments[at] : keywords[at]
        range = settled_range(given, node) if part
        given = (part == :low ? range.low : range.high) if part
        flag = given.is_a?(DSL::Condition)
        number = @builder.hidden_variable(:picked_value, like: (given unless flag))
        number.write_value(flag ? DSL::Value.new(@builder, given.node) : given)
        line = PickedNames::Line.new(verb: name, receiver: receiver, handle: number, site: value_site(node, at, part), place: place(node))
        line.value_refusal = refusal && with_raising_line_alone(refusal)
        line.flag = flag
        line.fraction_bits = given.fraction_bits if !flag && given.fraction?
        line.value_node = given.node unless flag
        forget_known_fields! unless verb_keeps_known_fields?(receiver, name)
        values.each do |value|
          picked_arm(node, line, value) do
            picked = part ? range_of_known_ends(range.with(part => line.written(value))) : line.written(value)
            arm_arguments, arm_keywords = arguments_with(arguments, keywords, at, picked)
            arm_arguments, arm_keywords = arguments_reading_alike(arm_arguments, arm_keywords, given, picked) unless flag
            next build.call(arm_arguments, arm_keywords) unless takes_picked_value?(receiver, name, arm_arguments, arm_keywords)

            written_value_call(node, receiver, name, arm_arguments, arm_keywords, &build)
          end
        end
        raise line.refused.values.first if line.taken.empty?

        line.refused.each_key { |each| stop_at_refused_name(line, each) }
        @builder.record_picked_line(line)
        line.answer&.read
      end

      # +picked+ put in each other argument that reads the same number as +given+, so that in
      # `rgb(shade, shade, 0)` both amounts are the one picked.
      private def arguments_reading_alike(arguments, keywords, given, picked)
        return [arguments, keywords] unless given.node.kind == :var_ref

        put = ->(each) { each.is_a?(DSL::Value) && each.node.kind == :var_ref && each.node.name == given.node.name ? picked : each }
        [arguments.map(&put), keywords.transform_values(&put)]
      end

      private def range_of_known_ends(range)
        return range unless range.low.is_a?(Integer) && range.high.is_a?(Integer)

        Range.new(range.low, range.high, range.exclusive)
      end

      # The verbs that make a color from amounts. They take any number and make a color the game
      # works out, which nothing that draws takes, so they are built once for each amount.
      COLOR_MAKERS = %i[rgb rgb8].freeze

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
        # A name made from a loop's round is new each round, so a walk that declares by it is
        # written out, as a line that declares a sprite by a written name has it written out.
        @builder.signal_loop_write_out if receiver.equal?(@builder) && PickedNames::NAME_DECLARING_VERBS.include?(name)
        at = arguments.index { |each| picked_value?(each) } || keywords.find { |_, each| picked_value?(each) }.first
        pick = at.is_a?(Integer) ? arguments[at] : keywords[at]
        read = name_pick(at, nil, pick)
        line = PickedNames::Line.new(verb: name, receiver: receiver, handle: read.handle,
                                     site: [@found.file, node.location.start_offset, at].freeze, place: place(node))
        line.in_loop = @builder.recording_in_repeat?
        forget_known_fields! unless verb_keeps_known_fields?(receiver, name)
        names = @builder.picked_names(line.site, read.handle, pick.handle.node)
        names += [nil] if read.nilable
        building_picked_lines(node, name, -> { picked_counts(node, receiver, name, arguments, keywords) }) do
          arm = lambda do |each|
            picked_arm(node, line, each) { apply(node, receiver, name, *arguments_with(arguments, keywords, at, each)) }
          end
          names.each(&arm)
          # A line below may write a name the verb takes, so where it takes none read so far,
          # each other name of the game is tried too: a value the verb gives back must come from
          # a name it takes. One of those it refuses gets no stop here, since no line read so far
          # puts it there. Where a line below does, the game is built again, knowing it, and that
          # build stops for it (#complete_picked_lines).
          others = line.taken.empty? ? @builder.all_state_names - names : []
          others.each(&arm)
          line.unstopped = others & line.refused.keys
        end
        # Under another pick of the same line, a line that takes no name is that pick's fault: its
        # name is the one refused.
        if line.taken.empty? && !line.refused_names.empty? && @picked_arm_open
          @builder.record_nameless_pick(line, pick.handle.node)
          raise line.refused_names.values.first
        end

        line.refused.each_key { |each| stop_at_refused_name(line, each) unless line.unstopped.include?(each) }
        @builder.record_picked_line(line)
        # `color` gives back a name as the color's number, which a verb that paints takes only
        # written in the program. The pick itself is a color wherever one is taken.
        return pick if name == :color

        line.gives_name ? pick : line.answer&.read
      end

      # How many names or values each thing picked on a line has, where two or more are picked:
      # of a name, the ones the verb takes.
      private def picked_counts(node, receiver, name, arguments, keywords)
        named = arguments.each_with_index.map { |each, at| [at, each] } + keywords.to_a
        named = named.select { |_, each| picked_value?(each) }.map { |at, each| [at, picked_names_of(node, at, each)] }
        others = named.reduce([arguments, keywords]) { |(given, words), (at, _)| arguments_with(given, words, at, nil) }
        values = pickable_values(node, *others)
        return [] if named.size + values.size < 2

        written, words = values.reduce(others) do |(given, kept), (at, part, each)|
          arguments_with(given, kept, at, written_at(node, at.is_a?(Integer) ? given[at] : kept[at], part, each.first))
        end
        taken = named.map { |at, names| names_built(node, receiver, name, written, words, named, at, names) }
        taken.map(&:size) + values.map { |pick| pick.last.size }
      end

      private def picked_names_of(node, at, given)
        handle = given.handle
        site = [@found.file, node.location.start_offset, at].freeze
        @builder.picked_names(site, handle, handle.node)
      end

      # The names of +names+ at +at+ that the line builds with, each other name of +named+ tried
      # as each of its own until the verb takes one. The lines are built to find out, and taken
      # back.
      private def names_built(node, receiver, name, arguments, keywords, named, at, names)
        others = named.reject { |each, _| each == at }.map { |each, found| found.map { |one| [each, one] } }
        mixes = others.empty? ? [[]] : others.first.product(*others.drop(1))
        names.select do |one|
          mixes.any? do |mix|
            given, words = [[at, one], *mix].reduce([arguments, keywords]) do |(each, kept), (where, value)|
              arguments_with(each, kept, where, value)
            end
            built?(node, receiver, name, given, words)
          end
        end
      end

      private def built?(node, receiver, name, arguments, keywords)
        mark = @builder.undo_mark
        apply(node, receiver, name, arguments, keywords)
        true
      rescue PickedNames::LineRefused
        raise
      rescue ArgumentError, TypeError, BuildError
        false
      ensure
        @builder.undo_to(mark)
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
            answer = line.value_refusal ? yield : name_picked_answer(line, name) { yield }
          rescue PickedNames::LineRefused
            raise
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
        line.refused[name] = with_raising_line_alone(refusal)
      end

      # +error+ and what caused it, each with the line that raised it alone. One kept for its words
      # would else keep the whole stack of the walk, for each name and each thing of a line.
      private def with_raising_line_alone(error)
        each = error
        while each
          locations = each.backtrace_locations
          each.set_backtrace(locations.first(1)) if locations
          each = each.cause
        end
        error
      end

      # What the block gives, a line built with +name+, one of the names of +line+.
      private def name_picked_answer(line, name)
        @builder.refuse_unknown_picture!(name) if line.verb == :blit && line.receiver.equal?(@builder)
        answer, used = @builder.noting_named_numbers([name]) { yield }
        refuse_name_read_as_number!(line, name) if used[name] == :read
        answer
      end

      # A verb reads a variable by the name it is handed where it takes a number (NamedNumbers). A
      # name that is no number of the game's would read a variable that nothing set.
      private def refuse_name_read_as_number!(line, name)
        return if number_local_named(name)

        raise Refused, "#{line.place}: `#{line.verb}` is given a name the game picks, and it takes a number there. " \
                       "#{name.inspect} is no number of the game. To fix this, give it a number."
      end

      private def open_name_test(line, name)
        number = @builder.line_number(line, name)
        DSL::Condition.new(@builder, IR::Build.binop(:==, line.handle.node, IR::Build.int(number))).open_branch
      end

      private def stop_at_refused_name(line, name)
        open_name_test(line, name)
        @builder.record_stop(PickedNames.name_not_taken_message(line.place, line.verb, line.written(name)), checked: true)
        @builder.close_branch
      end

      private def keep_picked_answer(node, line, answer, name)
        # A node is what the build recorded, which a game never reads.
        return if answer.nil? || answer.equal?(line.receiver) || answer.is_a?(IR::Node)
        # A verb that gives back its name gives back the pick. Asked of the object: a number the
        # game works out answers `==` with a test, not with yes or no.
        return line.gives_name = true if answer.equal?(name) && !line.value_refusal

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
        # For a line built once for each number or flag the pick can be, in place of names: what
        # the verb said of the value as it was, the value's node, whether the pick is a flag, and
        # the bits of its fraction where it is one.
        attr_accessor :value_refusal, :value_node, :flag, :fraction_bits
        # The names the verb refused that the line has no stop for, as no line read before it
        # could put one there (PickedNameCalls#picked_value_call).
        attr_accessor :unstopped
        # Is the line inside a loop the game runs?
        attr_accessor :in_loop

        # +value+ of the pick as a game writes it: a flag's 1 and 0 are true and false.
        def written(value)
          return value == 1 if flag

          fraction_bits ? PickedNames.float_kept_as(value, fraction_bits) : value
        end

        def initialize(verb:, receiver:, handle:, site:, place:)
          @verb = verb
          @receiver = receiver
          @handle = handle
          @site = site
          @place = place
          @taken = {}
          @refused = {}
          @unstopped = []
        end

        def tried = taken.keys | refused.keys

        # The names the line has its answer for: a test and the verb's line, or a stop.
        def built_for = tried - unstopped

        # The names the verb did not take, nil aside: nil never refuses a build.
        def refused_names = refused.except(nil)

        # Is the line in the program still, not taken back with the lines it is in? A line under
        # another pick is taken back with that pick's test, so each statement round it is asked too.
        def kept? = taken.empty? || taken.values.any? { |test| test.parent && attached_to_program?(test) }

        # Is +statement+ where it was put, and each statement it is in?
        private def attached_to_program?(statement)
          while (parent = statement.parent)
            return false unless [*parent.children, *parent.operand_nodes].any? { |each| each.equal?(statement) }

            statement = parent
          end
          true
        end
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

      # A line refused whole. It is never taken for a verb's refusal of a value or a name, which a
      # line is built once for each to get past.
      class LineRefused < Refused; end

      # The most lines one line of the game is built as, one for each mix of what is picked on it.
      MOST_LINES = 64

      # The verbs that make a thing as the game is built, under a name the build must read.
      NAME_DECLARING_VERBS = %i[sprite background status_bar canvas image tiles colors sample instrument song font timer
                                define_sound sprite_tiles viewer save_var place shading].freeze

      # The refusal of a line of +verb+, which makes a thing, where the game picks the name it is
      # given at +at+, an argument's index or a keyword, and the build cannot know it.
      def self.unknown_name_refusal(place, verb, at:, in_loop:)
        case at
        when 0
          what = "`#{verb}` given a name the game picks as it plays"
          why = "`#{verb}` makes its thing as the game is built. The build must know the name then."
          fix = in_loop ? loop_name_fix(verb) : "To fix this, write the name on the line. Or make the things in a loop of " \
                                                "a fixed count, and make each name from the number of the round."
        when :image
          what = "`#{verb}` given `image:` a name that is no picture of the game"
          why = "The game picks this name as it plays, and no `image` of the game has a name it can be."
          fix = "To fix this, give the game an `image` of that name, or write the name of one it has."
        else
          what = "`#{verb}` given `#{at}:` a name the game picks as it plays"
          why = "`#{verb}` uses that name as the game is built. The build must know it then."
          fix = "To fix this, write the name on the line."
        end
        Refused.at(place, what, why: why, fix: fix)
      end

      def self.loop_name_fix(verb)
        "To fix this, give the loop a fixed count, and make each name from the number of the round. Do not leave the " \
          "loop with `break`, `next` or `return` on a number the game changes. To make only some of the things, put " \
          "the test on the line, as in `#{verb} ... if i < level`."
      end
      private_class_method :loop_name_fix

      # Refuses the line at +place+ where the +counts+ of what is picked on it make more than
      # MOST_LINES lines. One thing picked alone is no mix: the names or numbers it can be bound
      # its lines.
      def self.refuse_too_many_lines!(place, verb, counts)
        lines = counts.reduce(1, :*)
        return if counts.size < 2 || lines <= MOST_LINES

        raise LineRefused, "#{place}: `#{verb}` would be built as #{lines} lines, one for each mix of what the game " \
                            "picks on it (#{counts.join(" x ")}), and the most is #{MOST_LINES}. To fix this, pick less " \
                            "on this line: put an `if` or a `case` round it, and write one of the values out in each branch."
      end

      # The Float of the fewest decimal places that a fraction of +bits+ bits keeps as +number+:
      # the Float the game wrote, where it wrote one with few places.
      def self.float_kept_as(number, bits)
        exact = number.fdiv(1 << bits)
        places = (0..bits).find { |each| DSL::Fraction.scale(exact.round(each), bits) == number }
        places ? exact.round(places).to_f : exact
      end

      def self.refuse_too_many_values!(place, verb, values)
        raise LineRefused, "#{place}: `#{verb}` would be built as #{values} lines, one for each value the game can pick " \
                            "here, and the most is #{MOST_LINES}. To fix this, pick from fewer values: put an `if` or a " \
                            "`case` round this line, and write one of the values out in each branch."
      end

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

          flow ||= state_flow
          writes ||= name_writes
          tested = under_game_test_on_every_call?(call.body, writes)
          others = call.picks.to_h { |pick| [pick, other_names_reaching_line(call, pick, flow, writes)] }
          others.each { |pick, names| warn_of_names_reaching_line(call, pick, names, writes: writes) }
          refuse_too_many_name_arms!(call)
          record_in_place_of(call.body) { at_source(call.place) { record_name_arms(call, call.arguments, call.keywords, call.picks, tested, others) } }
        end
      end

      # A list plays an entry by its number (#play_picked_entry), so its pick is one line.
      private def refuse_too_many_name_arms!(call)
        counts = call.picks.reject { |pick| pick.kind == :list_entry }.map do |pick|
          held = @state_names.held_by(pick.handle.name)&.to_a&.compact
          names = (held || @ruby_compiler_states.keys.compact) & names_taken(call.receiver, pick.kind)
          names.size + (pick.nilable && NIL_IS_DEFAULT.include?(pick.kind) ? 1 : 0)
        end
        PickedNames.refuse_too_many_lines!(call.place, call.verb, counts)
      end

      def all_state_names = @ruby_compiler_states.keys.compact # :nodoc:

      # The names a pick on the line known by +site+ can be, as far as the build has seen: +handle+
      # holds its number, and +read+ is what the number was read from. Where no line of a variable
      # says them (StateNames), +read+ is followed into its table, or into the writes of its Array
      # as far as the program is built. A name that a later line writes has the game built again
      # (#complete_picked_lines).
      def picked_names(site, handle, read) # :nodoc:
        held = @state_names.held_by(handle.name)&.to_a if handle.handle?
        known = @ruby_compiler_places.picked_names_known(site)
        ((held || names_written_so_far(site, read)) | known).compact
      end

      # The numbers the value +given+ can be, on the line known by +site+, or nil where the game
      # works it out.
      def picked_numbers(site, given) # :nodoc:
        found = state_flow.numbers_of(given.node) or return
        numbers = (found.to_a | @ruby_compiler_places.picked_names_known(site)).sort
        numbers unless numbers.empty?
      end

      # The number the pick of +line+ holds where it is +value+, a name, nil or a number.
      def line_number(line, value) # :nodoc:
        return value if line.value_refusal

        value.nil? ? nil_state_number : state_number(value, line.place)
      end

      def record_picked_line(line) = (@ruby_compiler_picked_lines ||= []) << line # :nodoc:

      # A line under another pick that takes none of the names it was built with, which its raise
      # takes back with that pick's arm. +read+ is where the line reads its name. A line below may
      # write one it takes there, so #complete_picked_lines still learns what +read+ holds.
      def record_nameless_pick(line, read) = (@ruby_compiler_nameless_picks ||= []) << [line, read] # :nodoc:

      # Did each line walked once for each name (PickedNameCalls#picked_value_call) have every name
      # its pick can be? One found late has the game built again, knowing it. Then a name the verb
      # does not take is judged as a sound verb's is.
      def complete_picked_lines # :nodoc:
        return unless @ruby_compiler_picked_lines || @ruby_compiler_nameless_picks

        lines = @ruby_compiler_picked_lines || []
        nameless = @ruby_compiler_nameless_picks || []
        @ruby_compiler_picked_lines = @ruby_compiler_nameless_picks = nil
        flow = state_flow
        nameless.each { |line, read| note_names_read(line, read, flow) }
        writes = nil
        lines.select(&:kept?).each do |line|
          held = line.value_refusal ? numbers_held(line, flow) : names_held(line.handle, flow)
          late = (held || @ruby_compiler_states.keys).compact - line.built_for
          next late.each { |name| @ruby_compiler_places.note_picked_name(line.site, name) } unless late.empty?
          next if built_again? # the next reading knows more of what is held, and judges the line

          refuse_declaration_with_unknown_name!(line, held) if line.receiver.equal?(self) && NAME_DECLARING_VERBS.include?(line.verb)

          # A verb that takes none of the names says why, as of a line with the name written out.
          # Where the names the pick can be are not known, each name it refused only stops the game.
          raise line.refused_names.values.first if line.taken.empty? && !line.refused_names.empty?

          refused = held ? line.refused.slice(*held.compact) : {}
          refused[nil] = line.refused[nil] if line.refused.key?(nil)
          judge_refused_names(line, refused, writes ||= name_writes) unless refused.empty?
          drop_tests_of_unheld_names(line, held) if held && !line.value_refusal
        end
      end

      # The names that a sound verb does not take and can be given, each on a line that no test
      # keeps it from (IR::Guardrails::Checks::NameNoVerbTakes).
      def names_verbs_cannot_take = @ruby_compiler_names_not_taken ||= [] # :nodoc:

      private

      # Refuses +line+, which makes a thing, where no name it can be given (+held+) makes one: the
      # line would do nothing at all. That is a Symbol made from a number the game works out, with
      # nothing in the game of its shape, which holds no name at all. Where the names it holds were
      # tried and refused, the refusal says why instead.
      def refuse_declaration_with_unknown_name!(line, held)
        return if line.value_refusal # a picked number or flag, not a name

        unless held&.empty?
          made = held ? line.taken.keys & held : line.taken.keys
          return if made.compact.any? || line.refused_names.any? || (held&.any? && held.all?(&:nil?))
        end

        raise PickedNames.unknown_name_refusal(line.place, line.verb, at: line.site.last, in_loop: line.in_loop)
      end

      # Learns the names +read+ holds that +line+ was not built with.
      def note_names_read(line, read, flow)
        numbers = flow.numbers_of(read) or return
        late = @ruby_compiler_states.invert.values_at(*numbers).compact - line.built_for
        late.each { |name| @ruby_compiler_places.note_picked_name(line.site, name) }
      end

      # A name tried before all the pick can be was known may be none of them: its test and the
      # line under it go, nil's aside. A line that takes none of the names it holds only stops the
      # game, and keeps its tests, as the value it gives back is read from one of them.
      def drop_tests_of_unheld_names(line, held)
        return unless held.any? { |name| line.taken.key?(name) }

        line.taken.except(nil, *held).each_value do |test|
          test.parent&.children&.reject! { |child| child.equal?(test) }
        end
      end

      # The names +read+ can be, followed back through the program built so far, or every name the
      # game has where it cannot be followed or no write of it is built yet. Kept for each line and
      # place read, since following an Array walks the program, and one line is met once for each
      # thing it is called on.
      def names_written_so_far(site, read)
        return @ruby_compiler_states.keys unless %i[table_get list_get var_ref].include?(read.kind)

        (@ruby_compiler_names_so_far ||= {})[[site, read.kind, read.name]] ||= begin
          numbers = state_flow.numbers_of(read)
          names = numbers ? @ruby_compiler_states.invert.values_at(*numbers).compact : []
          names.empty? ? @ruby_compiler_states.keys : names
        end
      end

      # The Symbols each variable may hold, followed through the program as it is built so far, for
      # the names a picked name can be. A variable's start that no line reads is none of them.
      def state_flow
        StateFlow.new([@program, *@boot_inits], @zero_filled_lists || [], unread: unread_starts,
                                                                         tables: @array_tables.numbers_by_name) { |write| under_game_test?(write) }
      end

      # The numbers the pick of +line+ can be. A line whose value turns out to be one the game
      # works out, written after the line, is refused as it was.
      def numbers_held(line, flow)
        return [1, 0] if line.flag

        flow.numbers_of(line.value_node)&.to_a or raise line.value_refusal
      end

      # The names the variable of +handle+ can hold, or nil where the build cannot follow them.
      def names_held(handle, flow)
        held = @state_names.held_by(handle.name)&.to_a
        held || flow.trace(handle.name).numbers&.map { |number| @ruby_compiler_states.invert[number] }
      end

      # A verb that takes some of the names is refused where the line runs under no test of the
      # game's, and warned of otherwise. A test round the line counts, and so does a test round
      # every call of the routine it is in. nil is only ever warned of. +test+ is a statement
      # where the line is.
      def judge_refused_names(line, refused, writes, test: line.taken.values.first)
        name, error = refused.except(nil).first
        unless name.nil? || (line.taken.any? && under_game_test_on_every_call?(test, writes))
          given = line.written(name).inspect
          raise Refused, "#{line.place}: `#{line.verb}` can be given #{given}, which it does not take. To fix this, test " \
                         "for #{given} before this line. With #{given} written out: #{why_refused(line, error)}"
        end
        return unless test

        refused.each do |each, why|
          number = line_number(line, each)
          next unless GameTestsOnWay.new(writes, line.handle.name, number).let_through?(test)

          note = IR::Guardrails::Checks::NameNoVerbTakes::Note.new(name: line.written(each), noun: nil, verb: line.verb, line: line.place,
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

      # The names +pick+ can hold that its verb does not take, and that no test of the game's in the
      # routine the line is in keeps from it. nil is one where the pick can be nil and nil is not
      # the verb's own default.
      def other_names_reaching_line(call, pick, flow, writes)
        held = names_held(pick.handle, flow)
        possible = held.to_a.compact
        possible << nil if pick.nilable && !NIL_IS_DEFAULT.include?(pick.kind)
        (possible - names_taken(call.receiver, pick.kind)).select do |name|
          name_let_through?(call, pick, name, writes: writes, through_calls: false)
        end
      end

      private def name_let_through?(call, pick, name, writes:, through_calls:)
        tests = GameTestsOnWay.new(writes, pick.handle.name, state_number(name, call.place))
        tests.let_through?(call.body, through_calls: through_calls)
      end

      # A test round the call keeps the warning away, though the line still has its stop.
      def warn_of_names_reaching_line(call, pick, names, writes:)
        names.select { |name| name_let_through?(call, pick, name, writes: writes, through_calls: true) }
             .each { |name| warn_of_name_not_taken(call, pick, name) }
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
