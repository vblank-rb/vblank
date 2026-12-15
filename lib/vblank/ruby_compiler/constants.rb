# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The rule for a constant named in per-frame code, and the words it is refused in, the constant form of the one compiler
    # error: a constant is allowed when it is a piece of Ruby game code may name, is defined in the
    # game's folder or VBlank's library, or the game names it with `allow:`, on its word that the
    # constant is safe here. There is no list of what is refused, so a constant nobody thought of is
    # refused with a reason.
    #
    # A few constants are refused in words of their own, since a plain hint helps there. Random, Time, Date and
    # DateTime are not here: per-frame code reaches them as stand-ins (StandIns), which refuse what the console cannot do.
    module Constants
      NO_FILES = ["The console has no files.",
                  "To fix this, read it above the game block and keep the result in a constant."].freeze
      ONE_THING_AT_A_TIME = ["A game runs one thing at a time.",
                             "To fix this, use `every`, `after` or `each_pass` to spread work over frames."].freeze

      # The constants with words of their own: why, and the fix.
      OWN_WORDS = {
        File: NO_FILES, Dir: NO_FILES, IO: NO_FILES,
        Thread: ONE_THING_AT_A_TIME, Ractor: ONE_THING_AT_A_TIME, Fiber: ONE_THING_AT_A_TIME
      }.freeze

      # The classes of nil, true and false, which a test of a value may name (`when NilClass`) and which
      # hold nothing a game could not use.
      NIL_TRUE_AND_FALSE = %i[NilClass TrueClass FalseClass].freeze

      # Ruby's values and the modules that work on them, which reach nothing outside the game.
      RUBY_VALUES = %i[Array Comparable Data Enumerable Float Hash Integer Math Numeric Range Rational String Struct Symbol].freeze

      # Ruby's own errors, which reach nothing outside the game either: a game raises one to stop
      # its build with words of its own (`raise ArgumentError, "A speed is from 1 to 8."`).
      RUBY_ERRORS = %i[ArgumentError FrozenError IndexError KeyError NameError NoMethodError
                       NotImplementedError RangeError RuntimeError StandardError StopIteration
                       TypeError ZeroDivisionError].freeze

      # The constants game code may name that are not the game's own.
      RUBY_BASICS = (RUBY_VALUES + RUBY_ERRORS).freeze

      module_function

      # The value of the constant +name+ read at +place+, looked up from +nesting+ as Ruby would,
      # or the error that refuses it. +folders+ are those of the line's file and of the game's, +allow+ the
      # names the game allows.
      def read(name, place:, nesting:, folders:, allow:)
        refuse_with_own_words!(name, place)
        # Ruby looks in each module around the line, then in the ancestors of the innermost.
        owner = nesting.find { |mod| mod.const_defined?(name, false) } || nesting.first || Object
        return owner.const_get(name) if owner.const_defined?(name) && plain_value?(owner.const_get(name))

        if !NIL_TRUE_AND_FALSE.include?(name) && outside_constant?(name, nesting: nesting, folders: folders, allow: allow)
          raise Refused, outside_constant_message(name, place)
        end

        owner.const_get(name)
      end

      # Is the constant +name+, looked up from +nesting+, neither a piece of Ruby game code may
      # name, nor one +allow+ names, nor defined in one of +folders+ or VBlank's library?
      def outside_constant?(name, nesting:, folders:, allow:)
        return false if RUBY_BASICS.include?(name) || allow.include?(name.to_s)

        !game_constant?(name, nesting, [*folders, VBlank::LIBRARY_FOLDER])
      end

      # The words for the constant +name+ refused at +place+ ("game.rb:42").
      def outside_constant_message(name, place)
        "`#{name}` is not part of your game, so this block cannot use it. This " \
          "block describes what the game does as it plays. If you need `#{name}` " \
          "while building, use it above the block and keep the result in a " \
          "constant. If this library is safe here, add it with `allow:`. " \
          "(at #{place})"
      end

      def game_constant?(name, nesting, folders)
        # Ruby looks in each module around the line, then in what the innermost inherits or includes, then in Object.
        owner = nesting.find { |mod| mod.const_defined?(name, false) } || nesting.find { |mod| mod.const_defined?(name) } || Object
        return false unless owner.const_defined?(name)

        file, = owner.const_source_location(name)
        # Ruby keeps the path a file was started by, which `ruby game.rb` leaves relative.
        !file.nil? && folders.any? { |folder| File.expand_path(file).start_with?(folder) }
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

      # Why each constant that reads the machine is refused in an unpacking routine. There the fix
      # is to read the value while the game builds, so the words offer no `allow:` and no way to
      # spread work over frames.
      MACHINE_READS = {
        ENV: "It is read from the machine that runs the code, and this code runs after the build.",
        Ractor: "What a Ractor keeps belongs to the Ruby that is running, and this code runs after the build.",
      }.freeze

      def refuse_machine_read!(name, place)
        why = MACHINE_READS[name] or return
        raise Refused::MachineRead.at(place, "`#{name}`", why: why,
                                      fix: "To fix this, read it above the unpacking routine, keep it in a constant, " \
                                           "and read that here.")
      end

      def refuse_with_own_words!(name, place)
        why, fix = OWN_WORDS[name]
        raise Refused.at(place, "`#{name}`", why: why, fix: fix) if why
      end
    end
  end
end
