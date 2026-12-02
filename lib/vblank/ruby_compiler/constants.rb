# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The rule for a constant named in per-frame code. It is today's front end's rule and message
    # (DSL::PlainRuby::BlockChecks.outside_constant?), kept as the constant form of the one compiler
    # error: a constant is allowed when it is a piece of Ruby game code may name, is defined in the
    # game's folder or VBlank's library, or the game names it with `allow:`, on its word that the
    # constant is safe here. There is no list of what is refused, so a constant nobody thought of is
    # refused with a reason.
    #
    # A few constants are refused in words of their own, since a plain hint helps there. Until the
    # stand-ins for Random, Time and Date are built, they are refused wherever they are named.
    module Constants
      NO_FILES = ["The console has no files.",
                  "To fix this, read it above the game block and keep the result in a constant."].freeze
      ONE_THING_AT_A_TIME = ["A game runs one thing at a time.",
                             "To fix this, use `every`, `after` or `each_pass` to spread work over frames."].freeze
      NO_DATE = ["The console has no clock that gives a date to Ruby.",
                 "To fix this, read the console's clock with `clock`, where the console has one."].freeze

      # The constants with words of their own: why, and the fix.
      OWN_WORDS = {
        File: NO_FILES, Dir: NO_FILES, IO: NO_FILES,
        Thread: ONE_THING_AT_A_TIME, Ractor: ONE_THING_AT_A_TIME, Fiber: ONE_THING_AT_A_TIME,
        Time: NO_DATE, Date: NO_DATE, DateTime: NO_DATE,
        Random: ["Ruby's Random takes its seed from the computer, and the console cannot.",
                 "To fix this, use `rand`, `roll` or `chance`."].freeze
      }.freeze

      # The classes of nil, true and false, which a test of a value may name (`when NilClass`) and which
      # hold nothing a game could not use.
      NIL_TRUE_AND_FALSE = %i[NilClass TrueClass FalseClass].freeze

      module_function

      # The value of the constant +name+ read at +place+, looked up from +nesting+ as Ruby would,
      # or the error that refuses it. +folders+ are those of the line's file and of the game's, +allow+ the
      # names the game allows.
      def read(name, place:, nesting:, folders:, allow:)
        refuse_with_own_words!(name, place)
        # Ruby looks in each module around the line, then in the ancestors of the innermost.
        owner = nesting.find { |mod| mod.const_defined?(name, false) } || nesting.first || Object
        return owner.const_get(name) if owner.const_defined?(name) && plain_value?(owner.const_get(name))

        if !NIL_TRUE_AND_FALSE.include?(name) && DSL::PlainRuby::BlockChecks.outside_constant?(name, nesting: nesting, folders: folders, allow: allow)
          raise Refused, DSL::PlainRuby::BlockChecks.outside_constant_message(name, place)
        end

        owner.const_get(name)
      end

      # Whether Ruby finds the constant +name+ from code written inside +nesting+ (innermost first): in a module
      # around the line, or an ancestor of the innermost (Object's too, for a module, as `const_defined?` asks).
      # A name the innermost module answers itself (its own `const_missing`) counts as found: the rule then reads
      # or refuses it, never a stop where Ruby would play on.
      def found?(name, nesting)
        inner = nesting.first || Object
        nesting.any? { |mod| mod.const_defined?(name, false) } || inner.const_defined?(name) || answers_missing?(inner)
      end

      # Whether +mod+ answers a name it lacks with a `const_missing` of its own, not Ruby's, which raises.
      def answers_missing?(mod) = !mod.singleton_class.instance_method(:const_missing).owner.equal?(Module)

      # Ruby's words for a constant +name+ it cannot find from inside +nesting+: it names the innermost module
      # around the line, unless that is the top.
      def missing_words(name, nesting)
        inner = nesting.first
        full = inner.nil? || inner.equal?(Object) ? name : "#{inner.name || inner.inspect}::#{name}"
        "uninitialized constant #{full} (NameError)"
      end

      # The values the console holds as they are, whatever file their constant is written in: a number, a Symbol,
      # true, false and nil. Nothing is reached through one, so a constant holding one needs no `allow:`.
      PLAIN_VALUES = [Integer, Float, Symbol, TrueClass, FalseClass, NilClass].freeze

      def plain_value?(value) = PLAIN_VALUES.any? { |kind| value.instance_of?(kind) }

      def refuse_with_own_words!(name, place)
        why, fix = OWN_WORDS[name]
        raise Refused.at(place, "`#{name}`", why: why, fix: fix) if why
      end
    end
  end
end
