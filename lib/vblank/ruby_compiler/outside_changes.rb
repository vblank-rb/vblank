# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a scene's setup changes outside the scene.
    #
    # Ruby makes a scene again with `start_over`, and runs its `initialize` again. Anything the
    # first making left outside the scene is still there: a memo it filled (`||=`), a flag it set,
    # a list it added to. The built game made the scene once, so it knows nothing of what a second
    # making would find. No rule on the way such a change is written can tell every case, so the
    # rule is on the change itself: a scene's making must not change anything outside the scene.
    #
    # ### How a change is seen
    #
    # A Snapshot is taken before the scene is made and another after. A Snapshot holds, for each
    # object that something outside the scenes can reach, what that object holds (its signature:
    # the items of an Array, the keys and values of a Hash, the fields of an object). Two
    # Snapshots differ where an object holds something else, or a place outside (a constant, a
    # global) holds another object. An object that was made in between shows as a change in the
    # object that holds it.
    #
    # ### Where the walk starts
    #
    # The places outside every scene (Roots): the constants of the game's own files, the class
    # variables and class-level `@` variables of the classes written there, the globals, and the
    # storage of the thread and the fiber. The walk follows Arrays, Hashes, Sets, Structs, Data,
    # Strings (by their text), Procs (by the locals they capture) and objects of the game's classes,
    # each object once. A frozen object that is shareable cannot change and is not opened. It never
    # starts at the builder or at an object of VBlank's own.
    #
    # ### What a snapshot costs
    #
    # A walk reads every object outside the scenes that can change once, so only a game that can
    # start a scene over takes them (PerFrameVerbs#take_outside_snapshot).
    #
    # Method: our own. A snapshot before and after. Nothing read restarts a program as `start_over`
    # does (docs/research/ruby-compiler-prior-art.md, 9).
    class OutsideChanges
      # One place outside the scene that its making changed, as a person would name it
      # (`Q_BOX.@cache[:l]`).
      Change = Data.define(:where)

      # What a making changed outside the scene +scene+, a class name, made at +place+
      # ("game.rb:12") in the parts and scenes +owners+.
      Making = Data.define(:scene, :place, :owners, :changes)

      NOTHING = [NilClass, TrueClass, FalseClass, Numeric, Symbol, Module].freeze
      private_constant :NOTHING

      # What outside the scenes held at one moment.
      class Snapshot
        attr_reader :roots, :signatures

        # +modules+ are the classes and modules the game wrote (HeldBy.game_modules) and
        # +constant_names+ the names of the constants of the top level it wrote.
        def initialize(modules, constant_names, stale_fields:, given_roots: {})
          @stale_fields = stale_fields
          @modules = modules
          @constant_names = constant_names
          @given_roots = given_roots
          @game_kinds = {}.compare_by_identity
          modules.each { |each| @game_kinds[each] = true }
          @roots = {}
          @signatures = {}.compare_by_identity
          @parents = {}.compare_by_identity
          read_roots
          @roots.merge!(@given_roots)
          walk
        end

        # The changes since +earlier+ (a Snapshot), each place once.
        def changes_since(earlier)
          found = {}
          @roots.each do |words, value|
            found[words] = true unless earlier.roots.key?(words) && earlier.roots[words].equal?(value)
          end
          @signatures.each do |object, signature|
            before = earlier.signatures[object] or next
            index = first_difference(before, signature) or next

            found[words_of(object, signature, index)] = true
          end
          found.keys.map { |words| Change.new(where: words) }
        end

        private

        # A signature is [kind, items]: +kind+ says how to name an item, and +items+ are what the
        # object holds in order, a Hash's as key, value, key, value and a field's as name, value.
        def first_difference(before, after)
          old = before.last
          now = after.last
          now.each_index { |index| return index unless old.size > index && same?(old[index], now[index]) }
          old.size == now.size ? nil : now.size
        end

        # A field's stand-in refuses a question about its number, so it is the same only as itself.
        def same?(one, other)
          return true if one.equal?(other)
          return false if StaleFields.stand_in?(one) || StaleFields.stand_in?(other)

          Numeric === one && one == other # rubocop:disable Style/CaseEquality -- any object
        end

        def read_roots
          return unless Ractor.main?

          @constant_names.each do |name|
            next unless Object.const_defined?(name, false)

            value = Object.const_get(name, false)
            add_root(name.to_s, value) unless Module === value # rubocop:disable Style/CaseEquality -- any object
          end
          @modules.each { |kind| read_module(kind) }
          HeldBy.global_names.each { |name| add_root(name.to_s, HeldBy.global_value(name)) }
          read_storage
        end

        def read_module(kind)
          owner = HeldBy.ruby_name(kind)
          Module.instance_method(:constants).bind_call(kind, false).each do |name|
            next if Module.instance_method(:autoload?).bind_call(kind, name, false)

            value = Module.instance_method(:const_get).bind_call(kind, name, false)
            add_root("#{owner}::#{name}", value) unless Module === value # rubocop:disable Style/CaseEquality -- any object
          end
          Kernel.instance_method(:instance_variables).bind_call(kind).each do |name|
            add_root("#{owner}.#{name}", Kernel.instance_method(:instance_variable_get).bind_call(kind, name))
          end
          # Each class variable at its owner: an ancestor's is the ancestor's to read.
          Module.instance_method(:class_variables).bind_call(kind, false).each { |name| read_class_variable(kind, owner, name) }
        end

        # Adds the root for +name+, a class variable of +kind+, which a person knows as +owner+. One
        # Ruby raises on, taken over by a superclass's of the same name, is left out.
        def read_class_variable(kind, owner, name)
          add_root("#{owner}.#{name}", Module.instance_method(:class_variable_get).bind_call(kind, name))
        rescue RuntimeError
          nil
        end

        # The thread's and the fiber's own storage, except what VBlank keeps there.
        def read_storage
          thread = Thread.current
          Thread.instance_method(:keys).bind_call(thread).each do |key|
            add_root("Thread.current[#{key.inspect}]", Thread.instance_method(:[]).bind_call(thread, key)) unless vblank_key?(key)
          end
          (Fiber.current.storage || {}).each { |key, value| add_root("Fiber[#{key.inspect}]", value) unless vblank_key?(key) }
        end

        def vblank_key?(key) = key.to_s.start_with?("vblank", "ruby_compiler")

        def add_root(words, value)
          @roots[words] = value
        end

        def walk
          queue = []
          @roots.each do |words, value|
            @parents[value] ||= [:root, words] unless immediate?(value)
            queue << value
          end
          until queue.empty?
            object = queue.shift
            next if immediate?(object) || @signatures.key?(object) || closed?(object)

            signature = signature_of(object) or next
            signature = with_bent_fields_as_left(object, *signature)
            @signatures[object] = signature
            signature.last.each_with_index do |item, index|
              next if immediate?(item) || @parents.key?(item)

              @parents[item] = [object, index]
              queue << item
            end
          end
        end

        # A field that only a bend writes holds what Ruby left in it: making the scene again
        # keeps the block, and changes nothing.
        def with_bent_fields_as_left(object, kind, items)
          case kind
          when :fields, :hash
            [kind, items.each_slice(2).flat_map { |step, held| [step, left_in(object, step, held)] }]
          when :struct
            members = Kernel.instance_method(:class).bind_call(object).members
            [kind, items.each_with_index.map { |held, at| left_in(object, members[at], held) }]
          else [kind, items]
          end
        end

        def left_in(object, step, held) = @stale_fields.left_in(object, step, held, of_bends_only: true)

        def immediate?(object) = NOTHING.any? { |kind| kind === object } # rubocop:disable Style/CaseEquality -- any object

        # An object that cannot change, or that is VBlank's own.
        def closed?(object)
          (object.frozen? && Ractor.shareable?(object)) ||
            Kernel.instance_method(:class).bind_call(object).name.to_s.start_with?("VBlank::")
        end

        # The signature of +object+, nil for an object this walk does not open.
        def signature_of(object)
          case object
          when Array then [:array, Array.instance_method(:to_a).bind_call(object).dup]
          when Hash then [:hash, [*Hash.instance_method(:to_a).bind_call(object).flatten(1), Hash.instance_method(:default).bind_call(object), Hash.instance_method(:default_proc).bind_call(object)]]
          when Method then [:receiver, [object.receiver]]
          when Set then [:array, Set.instance_method(:to_a).bind_call(object)]
          when Struct then [:struct, Struct.instance_method(:to_a).bind_call(object)]
          when Data then [:data, Data.instance_method(:to_h).bind_call(object).to_a.flatten(1)]
          when String then [:text, [String.instance_method(:hash).bind_call(object)]]
          when Proc then proc_signature(object)
          else field_signature(object)
          end
        end

        def proc_signature(block)
          captured = block.binding
          [:captured, captured.local_variables.flat_map { |name| [name, captured.local_variable_get(name)] }]
        rescue ArgumentError
          nil
        end

        def field_signature(object)
          return nil unless @game_kinds.key?(Kernel.instance_method(:class).bind_call(object))

          names = Kernel.instance_method(:instance_variables).bind_call(object)
          [:fields, names.flat_map { |name| [name, Kernel.instance_method(:instance_variable_get).bind_call(object, name)] }]
        end

        # How a person would name the item at +index+ of +object+, which holds +signature+, from
        # the place outside that holds the object.
        def words_of(object, signature, index)
          "#{path_to(object)}#{item_words(object, signature, index)}"
        end

        def path_to(object)
          parent, where = @parents[object]
          return where if parent == :root
          return "?" if parent.nil?

          "#{path_to(parent)}#{item_words(parent, @signatures[parent], where)}"
        end

        def item_words(object, signature, index)
          kind, items = signature
          case kind
          when :array then "[#{index}]"
          when :hash then hash_item_words(items, index)
          when :fields then ".#{items[index.even? ? index : index - 1]}"
          when :struct then ".#{Kernel.instance_method(:class).bind_call(object).members[index]}"
          when :data then ".#{items[index.even? ? index : index - 1]}"
          when :captured then " (captured local #{items[index.even? ? index : index - 1]})"
          else ""
          end
        end

        # A Hash's last two items are its default value and its default block.
        def hash_item_words(items, index)
          return ".default" if index == items.size - 2
          return ".default_proc" if index == items.size - 1

          "[#{key_words(items[index.even? ? index : index - 1])}]"
        end

        # A key a person can read: a name or a number, and for any other object its class.
        def key_words(key)
          case key
          when Symbol, Integer then key.inspect
          when String then key.dump
          else "a #{Kernel.instance_method(:class).bind_call(key).name || 'Object'}"
          end
        end
      end

      # The Snapshot of what is outside the scenes now.
      #
      # +given_roots+ are more places outside the scenes, by the words that name them: what the
      # scene is given, the locals of the game's block and the `@` variables it set.
      def self.snapshot(modules, constant_names, stale_fields:, given_roots: {})
        Snapshot.new(modules, constant_names, stale_fields:, given_roots:)
      end
    end
  end
end
