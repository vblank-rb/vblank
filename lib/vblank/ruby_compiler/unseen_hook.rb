# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Tells a watch that a method of one chosen object was called, without tracing every call in the
    # thread.
    #
    # OutsideState has to know when setup asks something of an object whose state no Ruby method
    # shows (an Enumerator part way through). A TracePoint on every call finds those, and costs a
    # Ruby block for each call the game makes: tens of millions in a big game's setup. Here the
    # object itself says it: a module of wrappers, one for each method its class has, is prepended
    # to the object's own singleton class. A wrapper tells the watch set for this thread, if any,
    # and calls the method. No other object of the class is touched, and a call made while no watch
    # is set finds none and passes on.
    #
    # An object that cannot take a singleton class's prepend (a frozen one, or a number or a Symbol)
    # cannot be hooked:
    # #install says so, and the caller traces every call instead.
    module UnseenHook
      # The thread variable that holds the watch: a block that takes the object and the method's
      # name.
      WATCH = :vblank_unseen_hook_watch

      # Tells the watch of this thread, if one is set, that +name+ was called on +object+.
      #
      # Called by every wrapper, so it must be public. It is not meant for a game's code.
      def self.note(object, name)
        Thread.current.thread_variable_get(WATCH)&.call(object, name)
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

      # Hooks +object+ (any object, a BasicObject too) so a call of each method the block says is a
      # mover, from the methods its class has, reaches the watch. Gives false where it cannot be
      # hooked, and true otherwise.
      def self.install(object, &mover)
        singleton = class << object; self; end
        hooks = hooks_for(Kernel.instance_method(:class).bind_call(object), &mover)
        singleton.prepend(hooks) unless singleton.include?(hooks)
        true
      rescue FrozenError, TypeError
        false
      end

      # The module of wrappers for the objects of +kind+, made once for each Ractor (a module made
      # in one cannot be used in another).
      def self.hooks_for(kind, &mover)
        made = (Ractor.current[:vblank_unseen_hooks] ||= {}.compare_by_identity)
        made[kind] ||= hooks_module(kind, &mover)
      end

      # A module with a wrapper for each method of +kind+ the block says is a mover, as public or
      # private as the method is.
      #
      # The wrappers are written out as text, not made with define_method: a method made from a
      # block cannot forward a block, a keyword or a splat as plainly as `...` does.
      def self.hooks_module(kind)
        hooks = Module.new
        private_names = kind.private_instance_methods
        (kind.instance_methods + private_names).uniq.each do |name|
          next unless yield(name)

          hooks.module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
            def #{name}(...)
              ::VBlank::RubyCompiler::UnseenHook.note(self, #{name.inspect})
              super
            end
          RUBY
          hooks.module_exec(name) { |hidden| private hidden } if private_names.include?(name)
        end
        hooks
      end
    end
  end
end
