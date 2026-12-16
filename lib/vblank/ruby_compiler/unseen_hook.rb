# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Tells a watch that a method of one chosen object was called, without tracing every call in the
    # thread.
    #
    # OutsideState has to know when setup asks something of an object whose state no Ruby method
    # shows (an Enumerator part way through). A TracePoint on every call finds those, and costs a
    # Ruby block for each call the game makes: tens of millions in a big game's setup. Here the
    # object reports itself: a module of wrappers, one for each method the object answers to, is
    # prepended to the object's own singleton class. A wrapper tells the watch set for this thread,
    # if any, and calls the method. No other object of the class is touched. The wrappers are taken
    # off again when setup ends (Hook#release).
    #
    # ### What a hook cannot see, and what is done about it
    #
    # * A call that skips the lookup that finds the wrapper: `UnboundMethod#bind_call`, and a Method
    #   made before the hook. Method and UnboundMethod report the receiver of such a call themselves
    #   (MethodCalls, UnboundMethodCalls), so it is seen. A Proc made from a method, kept outside the
    #   build, cannot be seen: the caller (OutsideState#watching_unseen) traces every call instead
    #   where one is held.
    # * A method added to the object's class while it is watched: Hook#methods_added? says so, and
    #   the caller takes the object as moved.
    # * An object with no Kernel (a BasicObject), whose instance variables the build cannot compare,
    #   and one that cannot take a singleton class's prepend (a frozen one, a number or a Symbol):
    #   #hook gives nil, and the caller traces every call instead.
    module UnseenHook
      # The thread variable that holds the watch: a block that takes the object and the method's
      # name.
      WATCH = :vblank_unseen_hook_watch

      # Methods that are never wrapped. A call of `__send__` reaches the method it names, which has
      # a wrapper of its own, and `__id__` and `object_id` only read.
      NEVER_WRAPPED = %i[__send__ __id__ object_id].freeze

      # Methods whose wrapper is left in the module when the hook is released. Ruby warns when a
      # copy of
      # `initialize` is removed. Its wrapper reports to no watch, so it costs a check, and
      # `initialize` is only called on an object again by `__send__(:initialize)`.
      NEVER_REMOVED = %i[initialize].freeze

      # Tells the watch of this thread, if one is set, that +name+ was called on +object+.
      #
      # Public because every wrapper calls it, from the module it makes; a game's code does not.
      def self.report_call(object, name)
        report_to(Thread.current.thread_variable_get(WATCH), object, name)
      end

      # Marks that no receiver was given, so a Method is asked for its own.
      OWN_RECEIVER = Object.new.freeze

      # The same for a call made through +method+, a Method or an UnboundMethod: it asks which
      # object and name only where a watch is set, as most calls are made with none. +receiver+ is
      # the object an UnboundMethod is bound to, which may be nil or false, and is left out for a
      # Method, which knows its own.
      def self.report_method_call(method, receiver = OWN_RECEIVER)
        watch = Thread.current.thread_variable_get(WATCH)
        return unless watch

        report_to(watch, OWN_RECEIVER.equal?(receiver) ? method.receiver : receiver, method.original_name)
      end

      # Calls +watch+ with the object and the name, with the watch off while it runs.
      #
      # The watch asks questions of the object and its class, and some of those are calls that
      # report too. It is off while it runs, so it does not report itself.
      def self.report_to(watch, object, name)
        return unless watch

        Thread.current.thread_variable_set(WATCH, nil)
        begin
          watch.call(object, name)
        ensure
          Thread.current.thread_variable_set(WATCH, watch)
        end
      end

      # Runs the block with +watch+ as the watch of this thread, and the watch there was before when
      # it ends.
      def self.watching(watch)
        before = Thread.current.thread_variable_get(WATCH)
        Thread.current.thread_variable_set(WATCH, watch)
        yield
      ensure
        Thread.current.thread_variable_set(WATCH, before)
      end

      # What a hook put on one object: the wrappers, and the names the object answered to when they
      # were made.
      class Hook
        attr_reader :object

        def initialize(object, singleton, wrappers, names)
          @object = object
          @singleton = singleton
          @wrappers = wrappers
          @names = names
        end

        # Has a method been added, to the object or to what it inherits from, since the hook was
        # made? A call of that method would not reach a wrapper.
        def methods_added? = UnseenHook.names_answered_by(@singleton) != @names

        # Takes the wrappers off, but the ones in NEVER_REMOVED. The module stays in the singleton
        # class, and is filled again by the next hook on the object.
        def release
          names = @wrappers.instance_methods(false) + @wrappers.private_instance_methods(false)
          (names - NEVER_REMOVED).each { |name| @wrappers.module_exec(name) { |each| remove_method(each) } }
        end
      end

      # Hooks +object+ so a call of each method the block says is a mover, taking the method's name,
      # reaches the watch. Gives the Hook, or nil where +object+ cannot be hooked (see the top of
      # this module).
      def self.hook(object, &mover)
        return nil unless Kernel === object # rubocop:disable Style/CaseEquality -- a BasicObject answers no `is_a?`

        singleton = class << object; self; end
        names = names_answered_by(singleton)
        wrappers = wrappers_of(object, singleton)
        fill(wrappers, singleton, &mover)
        Hook.new(object, singleton, wrappers, names)
      rescue FrozenError, TypeError, SyntaxError
        nil
      end

      # Every name +singleton+ answers to, public, protected and private, as a sorted list.
      def self.names_answered_by(singleton)
        (singleton.instance_methods + singleton.private_instance_methods).uniq.sort
      end

      # The module of wrappers on +object+, made and prepended to +singleton+ the first time, so the
      # singleton class's ancestors do not grow with each hook. Kept for each Ractor, by object, and
      # let go with the object.
      def self.wrappers_of(object, singleton)
        kept = (Ractor.current[:vblank_unseen_hook_modules] ||= ObjectSpace::WeakMap.new)
        kept[object] ||= Module.new.tap { |wrappers| singleton.prepend(wrappers) }
      end

      # Defines in +wrappers+ a wrapper for each method of +singleton+ the block says is a mover, as
      # public,
      # protected or private as the method is. A wrapper tells the watch the name the method was
      # first written with, so an `alias` is the method it was made from.
      #
      # The private methods of Kernel and Object are left alone: `block_given?`, `binding` and
      # `__method__` answer about the code that calls them, and a wrapper would change what they
      # answer; the others are the functions a file's top level defines. They are only called on an
      # object by code run with `instance_eval`, which is itself a method that is wrapped.
      #
      # The wrappers are written out as text, not made with define_method: `...` forwards a block, a
      # keyword or a splat as it came, and a method made from a block cannot.
      def self.fill(wrappers, singleton)
        private_names = singleton.private_instance_methods
        protected_names = singleton.protected_instance_methods
        (names_answered_by(singleton) - NEVER_WRAPPED).each do |name|
          method = singleton.instance_method(name)
          next if private_names.include?(name) && [Kernel, Object].include?(method.owner)
          next if wrappers.method_defined?(name, false) || wrappers.private_method_defined?(name, false)
          next unless yield(name)

          wrappers.module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
            def #{name}(...)
              ::VBlank::RubyCompiler::UnseenHook.report_call(self, #{method.original_name.inspect})
              super
            end
          RUBY
          wrappers.module_exec(name) { |each| private each } if private_names.include?(name)
          wrappers.module_exec(name) { |each| protected each } if protected_names.include?(name)
        end
      end

      # Calls of a method made through a Method skip the lookup a wrapper is found by, so a Method
      # tells the watch of the object it was made from. Prepended to Method once, as the file loads:
      # a Ractor cannot change a class.
      module MethodCalls
        %i[call [] === to_proc curry >> <<].each do |name|
          # Written out as text, as the wrappers are: a method made from a block cannot be called
          # from another Ractor.
          class_eval(<<~RUBY, __FILE__, __LINE__ + 1)
            def #{name}(...)
              ::VBlank::RubyCompiler::UnseenHook.report_method_call(self)
              super
            end
          RUBY
        end
      end
      Method.prepend(MethodCalls)

      # The same for `bind_call`, which takes the receiver as its argument. `bind` makes a Method,
      # and a call of that is MethodCalls'.
      module UnboundMethodCalls
        def bind_call(receiver, ...)
          ::VBlank::RubyCompiler::UnseenHook.report_method_call(self, receiver)
          super
        end
      end
      UnboundMethod.prepend(UnboundMethodCalls)
    end
  end
end
