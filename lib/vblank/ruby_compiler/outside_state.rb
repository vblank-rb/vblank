# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What the game keeps outside its build, as setup first found it: the locals around the game's
    # block (in a game's file, the file's own), the constants and globals setup's code names
    # (OutsideReach), the variables of the game's own classes and modules it names or whose methods
    # it can run (`@cache`), the class variables of all of them (`@@count`), and everything those
    # reach.
    #
    # Ruby runs setup once. The compiler runs it again each time a build learns more about the game (GameBlock), and
    # what setup keeps in a local is made afresh each time. What it keeps outside is not: an Array a module holds would
    # get what each run adds, and the game would read it added once for each build. So the first build notes what is
    # outside, and each later build puts it back first, in place, so every run of setup starts where Ruby's one run
    # did. A module's `@cache ||= ...` fills again on each build, as it did on the first.
    #
    # Each build copies what is outside, so big data that setup names and that is not frozen costs a copy on each
    # build: data read from a file of a few megabytes takes most of a second. Deeply frozen data is never copied, and
    # nor is a table only per-frame code names.
    #
    # What cannot be put back exactly is refused, naming it: a constant set to another object, an object frozen since,
    # a Random's state, and an object whose state no Ruby method shows (an Enumerator part way through).
    #
    # The game's files are those in the folder of the file its block is written in, and below. What is defined
    # elsewhere is not looked at: an object of VBlank's own or of a library's keeps its own state from one build to
    # the next. Nor is a deeply frozen object, which cannot change, nor a thread, a lock, a stream or a time, whose
    # state no game reads back as a number. What setup keeps in a thread's or a Ractor's own storage, or a method it
    # defines, is not seen.
    #
    # Method: our own. A snapshot put back before each build, since setup runs again as real Ruby
    # and nothing outside the build is made afresh.
    class OutsideState
      # A copy of a value that is compared by what it holds, not which object it is: a String's text, a Random's state.
      Copy = Data.define(:value)

      # What an object held: +items+, the things in it in order, and +fields+, each variable's name then its value.
      Shape = Data.define(:items, :fields) do
        def values = items + fields.each_slice(2).map(&:last)
      end

      # One object reached, how a person would name it (+words+), and what it held (Shape).
      Seen = Data.define(:object, :words, :shape)

      # Something setup reaches that is big and not frozen, so each build copies it: how a person would name it
      # (+words+), and how many objects it is made of.
      CopiedData = Data.define(:words, :objects)

      # How many objects make data big enough to say that each build copies it: more than a game keeps for its own parts,
      # and fewer than a table read from a file holds.
      BIG_DATA = 10_000

      # The table of every constant written in the game's files, looked at where setup can reach any of them.
      ConstantTable = Data.define

      # A global setup's code names, by its name.
      GlobalSlot = Data.define(:name)

      # The class variables of +owner+, a class or module of the game's. Each one's are looked at,
      # whatever setup names: a method reaches them with no line that names the class
      # (`IDS.next_id`, a Method or a Proc a constant holds).
      ClassVariableSlot = Data.define(:owner)

      # An object of Ruby's own whose state no Ruby method shows, taken as changed each time it is asked.
      Unseen = Data.define(:object)

      # The methods that only read an object, which setup may ask of one whose state no Ruby method shows.
      READING = %i[inspect to_s == != ! eql? equal? hash class frozen? respond_to? respond_to_missing? is_a? kind_of? instance_of? nil? object_id
                   instance_variables instance_variable_get instance_variable_defined?
                   __id__].freeze

      # The methods that walk an Enumerator one value at a time, keeping a position inside it.
      WALKING = %i[next next_values peek peek_values rewind feed].freeze

      # Kinds of Ruby's own object whose state no game reads back.
      UNREAD = Ractor.make_shareable([IO, Thread, Thread::Mutex, Thread::Queue, Thread::ConditionVariable, Time, Method,
                                      UnboundMethod, Regexp, Encoding])

      # The big data each build copies (CopiedData), which a build warns of (IR::Guardrails::Checks::OutsideDataCopied).
      def copied_data
        @seen.group_by { |each| each.words.delete_prefix("what ").delete_suffix(" holds") }
             .filter_map { |words, seen| CopiedData.new(words: words, objects: seen.size) if seen.size >= BIG_DATA }
      end

      # Notes what the game whose block is +setup+ and whose files are in +folder+ keeps outside it now, as its first
      # build starts.
      def initialize(setup, folder)
        @folder = File.join(File.expand_path(folder), "")
        # A game played in a Ractor of its own cannot change what is outside but the locals around its block: it reads no
        # global and no constant that is not deeply frozen, and sets no module's variable.
        @reach = OutsideReach.new(setup, outside: Ractor.main?)
        @seen = seen_now(setup)
        @unseen = {}.compare_by_identity
        @seen.each { |each| each.shape.items.grep(Unseen).each { |unseen| @unseen[unseen.object] = true } }
        @touched = {}.compare_by_identity
      end

      # Runs the block, setup, noting each object whose state no Ruby method shows that a method
      # other than a reading one (READING) is asked of while it runs: only one of those can have
      # changed. One the game keeps, or only reads, is left alone.
      #
      # Each of those objects reports its own calls (UnseenHook), and the hooks are taken off when
      # setup ends. A trace of every call in the thread finds them instead where a hook would miss a
      # call: an object that cannot be hooked, or a Proc made from a method that the game keeps
      # outside (such a call skips the lookup a hook is found by). The trace costs a Ruby block for
      # each call the game makes, a few tens of millions in a big game's setup.
      def watching_unseen(&)
        return yield if @unseen.empty?

        hooks = @unseen.each_key.map { |object| UnseenHook.hook(object) { |name| moves?(object, name) } }
        return trace_every_call(hooks, &) if hooks.any?(nil) || method_procs_held?

        watching_hooked(hooks, &)
      end

      # Runs the block, setup, with the hooks on each object whose state no Ruby method shows
      # (UnseenHook) reaching the watch that notes it. An object whose class got a method meanwhile
      # is noted too, since a call of that method reaches no hook. The hooks are taken off at the
      # end.
      private def watching_hooked(hooks, &)
        UnseenHook.watching(->(object, name) { @touched.store(object, true) if @unseen.key?(object) && moves?(object, name) }, &)
        hooks.each { |hook| @touched.store(hook.object, true) if hook.methods_added? }
      ensure
        hooks.each(&:release)
      end

      # Runs the block, setup, with a trace of every call in the thread noting the objects whose
      # state no Ruby method shows that a method moves.
      private def trace_every_call(hooks, &)
        hooks.compact.each(&:release)
        TracePoint.new(:call, :c_call) { |point| @unseen.key?(point.self) && moves?(point.self, point.method_id) && @touched.store(point.self, true) }.enable(&)
      end

      # Does the game keep outside its build a Proc made from a method, or a Symbol? Its source is
      # no line of Ruby, and calling it asks the method without the lookup that finds a hook.
      private def method_procs_held?
        @seen.any? { |each| each.object.is_a?(Proc) && each.object.source_location.nil? }
      end

      # Does asking +method_id+ of +object+, one whose state no Ruby method shows, change it? Any
      # method but a reading one may. A stepped range
      # (`(0..9).step(2)`, an ArithmeticSequence) keeps no position of its own: `each`,
      # `min_by` and `sum` start from its first number every time, and only the Enumerator methods
      # that walk it one number at a time (`next`, `peek` and their kin, `rewind`) move it. A method
      # made by `alias` is the method it was made from.
      def moves?(object, method_id)
        original = original_name(object, method_id)
        return false if READING.include?(original)

        !(Enumerator::ArithmeticSequence === object) || WALKING.include?(original) # rubocop:disable Style/CaseEquality -- the object's kind, whatever its class says
      end

      # The name +method_id+ was first written with: `next` for an `alias take_next next`.
      private def original_name(object, method_id)
        # An object with no Kernel has no singleton class to ask. That one finds a method the object
        # made for itself, and one an `alias` of its class gave.
        return method_id unless Kernel === object # rubocop:disable Style/CaseEquality

        Kernel.instance_method(:singleton_class).bind_call(object).instance_method(method_id).original_name
      rescue NameError, TypeError
        method_id
      end

      # Puts back what changed outside the game since its first build started, before a later build runs setup, and
      # refuses what cannot be put back exactly, at the game's block +setup+.
      def put_back!(setup)
        @seen.each { |each| put_back(each) unless same_shape?(each.shape, shape_of(each.object)) }
        left = @seen.find { |each| !same_shape?(each.shape, shape_of(each.object)) } or return

        file, line = setup.source_location
        raise Refused.at("#{File.basename(file)}:#{line}", "#{changed_words(left).sub(/\A[a-z]/, &:upcase)}, changed while the game builds,",
                         why: "The build runs setup again each time it learns more about the game, and it first puts back what " \
                              "setup changed outside the game. It cannot put this back as it was.",
                         fix: "To fix this, make the object in setup and keep it in a local.")
      end

      # Takes away the constants the game's block set since its first build started, as the build
      # ends. Ruby runs setup once and keeps them, but a game that is built again sets them again,
      # and a program that was built does not need the class a game's block made.
      def take_back_constants!
        # An object the game keeps may be a BasicObject, which answers no question of Kernel's.
        @seen.each do |each|
          put_back(each) if ConstantTable === each.object # rubocop:disable Style/CaseEquality
        end
      end

      private

      # How a person would name what changed in +seen+ (Seen): the name in a table, or the variable of a module, that
      # holds something else now; or the object itself.
      def changed_words(seen)
        return seen.words unless ConstantTable === seen.object || ClassVariableSlot === seen.object || Module === seen.object # rubocop:disable Style/CaseEquality -- the object's kind, whatever its class says

        now = shape_of(seen.object)
        before = (seen.shape.items + seen.shape.fields).each_slice(2).to_h
        after = (now.items + now.fields).each_slice(2).to_h
        name = (before.keys | after.keys).find { |each| !(before.key?(each) && after.key?(each) && before[each].equal?(after[each])) }
        within(seen.object, seen.words, Shape.new(items: [name, nil], fields: [name, nil])).first.last
      end

      # Every object outside the game now (Seen): the locals around its block +setup+, what setup's code names, and,
      # where it reaches by a name given, every constant of the game's files.
      def seen_now(setup)
        found = []
        reached = {}.compare_by_identity
        queue = [[setup, "a local around the game's block"], *@reach.roots, *slots(@reach.globals), *class_variable_slots(setup)]
        constants_queued = false
        # A method read on the way can find a constant by name, so this is asked until the end.
        until queue.empty? && (constants_queued || !@reach.everything?)
          if !constants_queued && @reach.everything?
            queue << [ConstantTable.new, "a constant of the game's"]
            constants_queued = true
          end
          object, words = queue.shift
          next if reached.key?(object) || !looked_at?(object)

          reached[object] = true
          shape = shape_of(object)
          found << Seen.new(object: object, words: words, shape: shape)
          roots, globals = @reach.from(object)
          queue.concat(within(object, words, shape)).concat(roots).concat(slots(globals))
        end
        found
      end

      # Each global named in +names+ as a GlobalSlot, with its words.
      def slots(names) = names.map { |name| [GlobalSlot.new(name: name), "`#{name}`"] }

      # A ClassVariableSlot, with its words, for each class and module written in a file of this
      # game that has class variables of its own. A class of another game's, or of a test helper's,
      # keeps its own. None for a game that writes no class variable, so that one pays nothing for
      # them.
      def class_variable_slots(setup)
        block_file = File.expand_path(setup.source_location.first)
        return [] unless Ractor.main? && GameFiles.class_variables_in_game?(block_file)

        files = GameFiles.code_of_game(block_file).to_set { |file| File.expand_path(file) }
        owners = HeldBy.game_modules { |file| files.include?(File.expand_path(file)) }
        owners.reject { |owner| Module.instance_method(:class_variables).bind_call(owner, false).empty? }
              .map { |owner| [ClassVariableSlot.new(owner: owner), "`#{HeldBy.ruby_name(owner)}`"] }
      end

      # The objects +object+ holds, by its +shape+, each with how a person would name it, given +words+ for +object+.
      def within(object, words, shape)
        case object
        when ConstantTable then shape.items.each_slice(2).map { |name, value| [value, "`#{name}`"] }
        when GlobalSlot then [[shape.items.first, words]]
        when ClassVariableSlot then variables_within(object.owner, shape)
        # A module's class variables are its own and its ancestors', which setup reaches through it.
        when Module then variables_within(object, shape) + object.ancestors.drop(1).map { |ancestor| [ancestor, "`#{HeldBy.ruby_name(ancestor)}`"] }
        else shape.values.grep_v(Copy).map { |value| [value, words.start_with?("what ") ? words : "what #{words} holds"] }
        end
      end

      # The value of each variable of +owner+ in +shape+, with how a person would name it.
      def variables_within(owner, shape) = shape.fields.each_slice(2).map { |name, value| [value, "`#{HeldBy.ruby_name(owner)}`'s `#{name}`"] }

      # Is +object+ one whose state the game keeps outside its build? Not a deeply frozen object, which cannot change,
      # nor one of a library's, which keeps its own, nor one of Ruby's whose state no game reads back.
      def looked_at?(object)
        return true if ConstantTable === object || GlobalSlot === object || ClassVariableSlot === object || !(Kernel === object) # rubocop:disable Style/CaseEquality -- a kind's own test, whatever the object's class says
        # A module is shareable whatever its variables hold, so it is looked at where a file of the game's names it.
        return games?(OutsideReach.file_of(object)) if Module === object # rubocop:disable Style/CaseEquality -- as above
        return false if Ractor.shareable?(object) || UNREAD.any? { |kind| kind === object } # rubocop:disable Style/CaseEquality -- as above

        # An object is the game's where its class is, or Ruby's own.
        file = defined_in(object.class)
        file.nil? || games?(file)
      end

      # Is +file+ code of the game's: any but VBlank's own, Ruby's library's and the installed gems'? What setup names
      # in a helper file outside the game's folder is the game's too.
      def games?(file) = !file.nil? && !BelowLoop::NOT_THE_GAMES.match?(File.expand_path(file)) && File.file?(file)

      # Is +file+ in the game's folder, or setup's file or a file of a block around it, whose constants are all looked at
      # where setup reaches by a name given?
      def in_table?(file) = File.expand_path(file).start_with?(@folder) || @reach.files.include?(File.expand_path(file))

      # The file that the nearest of +kind+'s superclasses written in Ruby is in, +kind+ itself first, or nil where all
      # are Ruby's own. What a class mixes in says nothing of whose its objects are.
      def defined_in(kind) = kind.ancestors.grep(Class).lazy.filter_map { |each| OutsideReach.file_of(each) }.first

      # What +object+ holds now (Shape).
      def shape_of(object)
        case object
        when ConstantTable then Shape.new(items: constants_now, fields: [])
        when GlobalSlot then Shape.new(items: [TOPLEVEL_BINDING.eval("defined?(#{object.name}) ? #{object.name} : nil")], fields: [])
        when ClassVariableSlot then Shape.new(items: [], fields: class_variables_of(object.owner))
        when Module then Shape.new(items: [], fields: fields_of(object) + class_variables_of(object))
        when Array then Shape.new(items: Array.instance_method(:[]).bind_call(object, 0..), fields: fields_of(object)) # rubocop:disable VBlank/ReachAround -- Ruby's own items, whatever the game's class says
        when Hash then Shape.new(items: [*object.to_a.flatten(1), object.default, object.default_proc, object.compare_by_identity?], fields: fields_of(object))
        when String then Shape.new(items: [Copy.new(value: String.new(object)), object.encoding], fields: fields_of(object))
        when Struct then Shape.new(items: Struct.instance_method(:to_a).bind_call(object), fields: fields_of(object)) # rubocop:disable VBlank/ReachAround -- Ruby's own members, whatever the game's class says
        when Data then Shape.new(items: object.to_h.values, fields: [])
        when Set then Shape.new(items: object.to_a, fields: [])
        when Random then Shape.new(items: [Copy.new(value: object.dup)], fields: [])
        when Proc then Shape.new(items: [], fields: locals_of(object))
        else Shape.new(items: fields_only?(object) ? [] : [Unseen.new(object: object)], fields: fields_of(object))
        end
      end

      # Each class variable +owner+ defines, its name then its value. Those of its ancestors are
      # theirs.
      def class_variables_of(owner) = owner.class_variables(false).flat_map { |name| class_variable_pair(owner, name) }

      # +name+ then its value in +owner+, or nothing where Ruby raises on the read: a superclass's
      # variable of the same name, set later, took this one over.
      def class_variable_pair(owner, name)
        [name, owner.class_variable_get(name)]
      rescue RuntimeError
        []
      end

      # Does +object+ keep nothing but its instance variables: an object of a class of Ruby's written in a file, or a plain
      # Object (a sentinel, `Object.new`)?
      def fields_only?(object)
        return false unless Kernel === object # rubocop:disable Style/CaseEquality -- an object with no Kernel has no class to ask

        !defined_in(object.class).nil? || object.class.equal?(Object)
      end

      # Each instance variable of +object+, its name then its value: everything it keeps. None for an object with no
      # Kernel to ask.
      def fields_of(object)
        return [] unless Kernel === object # rubocop:disable Style/CaseEquality -- as above

        object.instance_variables.flat_map { |name| field_pair(object, name) }
      end

      # +name+ then its value in +object+, or nothing where Ruby will not hand the value to this
      # Ractor: an unshareable instance variable of a class another Ractor made (a test class's own
      # bookkeeping). A game run in this Ractor cannot read it either, so it cannot change what the
      # build does.
      def field_pair(object, name)
        # rubocop:disable VBlank/ReachAround -- everything an object keeps
        [name, object.instance_variable_get(name)]
        # rubocop:enable VBlank/ReachAround
      rescue Ractor::IsolationError
        []
      end

      def locals_of(block) = OutsideState.locals_of(block)

      # The locals a block can reach where it was made, each its name then its value. None for a
      # block made from a Symbol, or one made shareable, which has no Binding to ask.
      #
      # Only the locals the block's code names: a local the method assigns after the block is in the
      # Binding too, and no line of the block reads or sets it, so putting it back would undo what
      # the method did with it since.
      def self.locals_of(block)
        # A block made from a method has no line of Ruby of its own, and no local to put back.
        return [] if block.source_location.nil?

        held = block.binding
        named = local_names_in(block)
        held.local_variables.select { |name| named.nil? || named.include?(name) }.flat_map { |name| [name, held.local_variable_get(name)] }
      rescue ArgumentError
        []
      end

      # The names of the locals +block+'s code reads or sets, or nil where its tree cannot be found.
      def self.local_names_in(block)
        SetupWatch.reads_of(Source.tree_of(block).node).locals
      rescue Refused
        nil
      end

      # Each constant written in one of the game's files, or in the file of setup or of a block around it, its full name
      # then its value, the classes and modules written there gone into.
      #
      # Listed in the main Ractor only, as HeldBy lists them (Ruby bug 22622): another Ractor reads
      # only shareable constants, which a game cannot change.
      def constants_now
        return [] unless Ractor.main?

        found = []
        modules = [Object]
        until modules.empty?
          held = modules.shift
          # Module#constants itself, called round the module: a game's module may answer `constants` with a table of
          # its own (`module_function`, `def constants`), which is no list of its constants.
          Module.instance_method(:constants).bind_call(held, false).each do |name|
            file, = !held.autoload?(name) && held.const_source_location(name)
            next unless file && in_table?(file) && File.file?(file)

            value = held.const_get(name, false)
            modules << value if Module === value && !value.equal?(held) # rubocop:disable Style/CaseEquality -- a constant may hold an object with no Kernel
            found.push(held.equal?(Object) ? name : :"#{held.name}::#{name}", value)
          end
        end
        found
      end

      # Do +shape+ and +other+ (Shape) hold the same things: each the same object, or a Copy equal to its own, or an
      # object whose state no method shows that setup asked nothing of?
      def same_shape?(shape, other)
        [[shape.items, other.items], [shape.fields, other.fields]].all? do |was, now|
          was.size == now.size && was.each_with_index.all? { |value, at| value.equal?(now[at]) || same_value?(value, now[at]) }
        end
      end

      def same_value?(value, other)
        case value
        when Copy then value == other
        when Unseen then value.object.equal?(other.object) && !@touched.key?(value.object)
        else false
        end
      end

      # Puts back what +seen+ (Seen) held, in place. What cannot be put back is left, and found changed after.
      def put_back(seen)
        object = seen.object
        items = seen.shape.items
        case object
        when ConstantTable then put_back_constants(items)
        when GlobalSlot then put_back_global(object.name, items.first)
        when Array then Array.instance_method(:replace).bind_call(object, items) # rubocop:disable VBlank/ReachAround -- Ruby's own items, whatever the game's class says
        when Hash then put_back_hash(object, items)
        when String then object.replace(items.first.value).force_encoding(items.last)
        when Struct then items.each_with_index { |value, at| Struct.instance_method(:[]=).bind_call(object, at, value) } # rubocop:disable VBlank/ReachAround -- Ruby's own members
        when Set then object.replace(items)
        end
        ClassVariableSlot === object ? put_back_class_variables(object.owner, seen.shape.fields.each_slice(2).to_h) : put_back_fields(object, seen.shape.fields) # rubocop:disable Style/CaseEquality -- as above
      rescue FrozenError
        # An object frozen since: it is found changed, and refused.
        nil
      end

      # Takes away the constants set since the first build. One set to another object is left, and found changed.
      def put_back_constants(items)
        was = items.each_slice(2).to_h
        constants_now.each_slice(2) do |name, _value|
          next if was.key?(name)

          holder, _, short = name.to_s.rpartition("::")
          (holder.empty? ? Object : Object.const_get(holder)).module_exec { remove_const(short.to_sym) }
        end
      end

      # Sets the global +name+ back to +value+: nil for one set since, since a global cannot be taken away.
      def put_back_global(name, value)
        TOPLEVEL_BINDING.local_variable_set(:vblank_global_value, value)
        TOPLEVEL_BINDING.eval("#{name} = vblank_global_value")
      end

      def put_back_hash(hash, items)
        default, default_proc, by_identity = items.last(3)
        made = by_identity ? {}.compare_by_identity : {}
        items[0...-3].each_slice(2) { |key, value| made[key] = value }
        made.default = default
        made.default_proc = default_proc if default_proc
        hash.replace(made)
      end

      # Sets each variable of +object+ in +fields+ back, and takes away each one set since: a module's class variables
      # too, and for a block, its locals.
      def put_back_fields(object, fields)
        was = fields.each_slice(2).to_h
        return was.each { |name, value| object.binding.local_variable_set(name, value) } if Proc === object # rubocop:disable Style/CaseEquality -- as above

        class_variables, variables = was.partition { |name, _| name.start_with?("@@") }.map(&:to_h)
        fields_of(object).each_slice(2) { |name, _| object.remove_instance_variable(name) unless variables.key?(name) } # rubocop:disable VBlank/ReachAround -- everything an object keeps
        variables.each { |name, value| object.instance_variable_set(name, value) } # rubocop:disable VBlank/ReachAround -- everything an object keeps
        put_back_class_variables(object, class_variables) if Module === object # rubocop:disable Style/CaseEquality -- as above
      end

      # Sets each class variable +owner+ defines back to its value in +was+, and takes away each one
      # set since.
      def put_back_class_variables(owner, was)
        # One taken over was never noted, so it is not one set since.
        owner.class_variables(false).each { |name| owner.remove_class_variable(name) unless was.key?(name) || class_variable_pair(owner, name).empty? }
        was.each { |name, value| owner.class_variable_set(name, value) }
      end
    end
  end
end
