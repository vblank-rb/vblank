# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Lists what an object keeps for itself. SetupParts asks it of the object a method of a setup
    # line is about to run on, to tell an Array, Hash, String or Range the method gave back from
    # what the object already held from one the method made.
    module HeldBy
      # The kinds of value a literal makes with no call to see.
      LITERAL_KINDS = [Array, Hash, String, Range].freeze

      # The Arrays, Hashes, Strings and Ranges +owner+ holds in an instance variable, or a
      # constant, as a table by identity. It reads instance variables from outside the
      # object, which is the point: what the method keeps for itself is what the line did not make.
      #
      # Kernel's and Module's own methods do the reading, never the owner's: the game may write
      # its own `instance_variable_get`, and an object that is a BasicObject has none.
      def self.containers_of(owner)
        found = {}.compare_by_identity
        if Kernel === owner
          Kernel.instance_method(:instance_variables).bind_call(owner).each do |name|
            keep(found) { Kernel.instance_method(:instance_variable_get).bind_call(owner, name) }
          end
        end
        constants_of(owner, found) if Module === owner
        found
      end

      # The Arrays and Hashes +owner+ holds in an instance variable or as a member of a Struct,
      # and those inside them, as a table by identity. No other object is looked into.
      def self.containers_within(owner)
        found = {}.compare_by_identity
        waiting = []
        if Kernel === owner
          Kernel.instance_method(:instance_variables).bind_call(owner).each do |name|
            waiting << Kernel.instance_method(:instance_variable_get).bind_call(owner, name)
          end
          waiting.concat(Struct.instance_method(:to_a).bind_call(owner)) if Struct === owner
        end
        until waiting.empty?
          value = waiting.pop
          next unless Array === value || Hash === value
          next if found.key?(value)

          found[value] = true
          waiting.concat(Array === value ? value : Hash.instance_method(:values).bind_call(value))
        end
        found
      end

      # The Arrays, Hashes, Strings and Ranges the running thread holds in its thread-locals.
      def self.thread_locals
        found = {}.compare_by_identity
        thread = Thread.current
        Thread.instance_method(:keys).bind_call(thread).each do |key|
          keep(found) { Thread.instance_method(:[]).bind_call(thread, key) }
        end
        found
      end

      # ### Constants are listed in the main Ractor only
      #
      # A Ractor that asks Ruby whether a constant is an autoload (`Module#autoload?`, `defined?`,
      # `const_defined?`) while the main Ractor requires a file can crash Ruby with
      # "[BUG] try to mark T_NONE" (Ruby bug 22622, open in 4.0 and 4.1). The bug needs an
      # autoload that is not loaded yet. Only listing every constant of a module meets one, since
      # Ruby's and the gems' are among them; asking about a constant a game wrote does not. So no
      # other Ractor lists constants, or reads them. Nothing is lost: a Ractor can read only a
      # shareable constant, which is frozen all the way down, and a frozen Array, Hash, String or
      # Range is one a game cannot change, so none is older in a way that matters.
      # How many constants Object has. A constant made while the game builds changes it, which is
      # when the names from #game_constant_names are taken again.
      def self.object_constant_count = Module.instance_method(:constants).bind_call(Object, false).size

      # Where Ruby is installed, with its library and gems, and the binary a few of its constants
      # (`Gem`, `RUBY_DESCRIPTION`) say they were defined in: none is the game's.
      RUBY_FOLDER = RbConfig::CONFIG.fetch("prefix").freeze
      private_constant :RUBY_FOLDER

      RUBY_BINARY = RbConfig.ruby.freeze
      private_constant :RUBY_BINARY

      # The names of the constants of Object that a file the game wrote defines. The block is given
      # a file's path, and says whether the game wrote that file. Only a file that exists counts: a
      # constant Ruby defines names `<internal:...>` or Ruby's own folder, and reading one of those
      # (`Gem::SpecificGemNotFoundException`) can print a deprecation warning.
      def self.game_constant_names
        return [] unless Ractor.main?

        Module.instance_method(:constants).bind_call(Object, false).select do |name|
          path = Object.const_source_location(name)&.first
          next false unless game_file?(path)

          yield(path) && File.file?(path) && !Module.instance_method(:autoload?).bind_call(Object, name, false)
        end
      end

      # Every class and module a file the game wrote defines, found through the constants of
      # Object and then those nested in each (`Game::Art::Cache`), none twice. The block is
      # given a file's path, as for #game_constant_names. Only the main Ractor lists constants
      # (see above).
      def self.game_modules(&game_file)
        return [] unless Ractor.main?

        found = {}.compare_by_identity
        waiting = game_constant_names(&game_file).filter_map { |name| module_named(Object, name) }
        until waiting.empty?
          owner = waiting.shift
          next if found.key?(owner)

          found[owner] = true
          Module.instance_method(:constants).bind_call(owner, false).each do |name|
            nested = module_named(owner, name)
            file = owner.const_source_location(name)&.first
            waiting << nested if nested && game_file?(file) && game_file.call(file)
          end
        end
        found.keys
      end

      # The name Ruby gave +kind+, a class or module. A game's class can have a `name` method of its
      # own, so Module's is called round it.
      def self.ruby_name(kind) = Module.instance_method(:name).bind_call(kind)

      # The class or module +owner+ holds in the constant +name+, or nil for anything else or an
      # autoload that is not loaded yet (22622, above).
      def self.module_named(owner, name)
        return nil if Module.instance_method(:autoload?).bind_call(owner, name, false)

        value = Module.instance_method(:const_get).bind_call(owner, name, false)
        value if Module === value
      rescue Ractor::IsolationError, NameError
        nil
      end
      private_class_method :module_named

      # The globals a game or a library made with a name of its own. Ruby's own globals are left
      # alone: some do work when read (`$FILENAME` opens the first file named on the command line).
      # Only the main Ractor may read a global.
      def self.globals(found)
        global_names.each { |name| keep(found) { global_value(name) } }
      end
      private_class_method :globals

      # The names of the globals a game or a library made, as #globals leaves them.
      def self.global_names
        Kernel.global_variables.select { |name| /\A\$[A-Za-z_]\w*\z/.match?(name) && !RUBY_GLOBALS.include?(name) }
      end

      # Is +name+ (such as :$visited) a global a game or library made, not one of Ruby's own?
      def self.game_global_name?(name)
        /\A\$[A-Za-z_]\w*\z/.match?(name.to_s) && !RUBY_GLOBALS.include?(name.to_sym)
      end

      # What the global +name+ holds, nil where it is not set. `defined?` names a global, never a
      # constant: no autoload is asked (22622). An unset global warns when it is read, and
      # `defined?` does not.
      #
      # Asked of a binding of this file's own, never TOPLEVEL_BINDING: a game written as the main
      # script has that one among the locals around its block, and an `eval` run on it would look
      # like a change the game made to them (OutsideState).
      def self.global_value(name) = GLOBAL_READER.eval("defined?(#{name}) ? #{name} : nil")

      GLOBAL_READER = Object.new.instance_eval { binding }
      private_constant :GLOBAL_READER

      # The globals named like a user's but made by Ruby.
      RUBY_GLOBALS = %i[$FILENAME $PROGRAM_NAME $stdin $stdout $stderr $LOAD_PATH $LOADED_FEATURES $DEBUG
                        $VERBOSE $SAFE $KCODE $ARGV].freeze
      private_constant :RUBY_GLOBALS

      # What a line can reach before it runs, from outside the line: the globals, the locals of
      # +binding+ (the game block's, and the code around it), and what the +constant_names+ hold,
      # and the classes among them keep in a constant or a class-level variable, kept to the Arrays,
      # Hashes, Strings and Ranges. Only those values are noted, as a table by identity: nothing
      # they hold is walked, so a long Array costs no more than a short one.
      def self.reachable_before(binding, constant_names)
        found = {}.compare_by_identity
        globals(found) if Ractor.main?
        binding.local_variables.each { |name| keep(found) { binding.local_variable_get(name) } }
        getter = Module.instance_method(:const_get)
        (Ractor.main? ? constant_names : []).each do |name|
          value = getter.bind_call(Object, name, false)
          Module === value ? found.update(containers_of(value)) : keep(found) { value }
        rescue Ractor::IsolationError, NameError
          next
        end
        found
      end

      # Adds the constants of the class or module +owner+ that are not still to be loaded, and that
      # Ruby did not define: reading one of its deprecated constants prints a warning.
      def self.constants_of(owner, found)
        return unless Ractor.main?

        autoload = Module.instance_method(:autoload?)
        location = Module.instance_method(:const_source_location)
        getter = Module.instance_method(:const_get)
        Module.instance_method(:constants).bind_call(owner, false).each do |name|
          next if autoload.bind_call(owner, name, false)
          file = location.bind_call(owner, name, false)&.first
          next unless game_file?(file) && RubyCompiler.game_code_path?(file)

          keep(found) { getter.bind_call(owner, name, false) }
        end
      end

      # Whether +path+ is a file outside Ruby's own folder, where a constant of the game is defined.
      # Ruby's own constants have no file, or a `<internal:...>` one.
      # Windows Ruby gives its binary with backslashes, so the path is put in Ruby's own form first.
      def self.game_file?(path)
        # A game run as `ruby game.rb` has its constants defined in `game.rb`, a path from the
        # folder it is run in.
        return false unless path && (File.absolute_path?(path) || File.file?(path))

        full = File.expand_path(path)
        !full.start_with?(RUBY_FOLDER) && full != RUBY_BINARY
      end
      private_class_method :game_file?
      private_class_method :constants_of

      # Adds the value the block reads to +found+ if it is one of the kinds. A Ractor may not read
      # what another Ractor's class holds, and then it is not seen to hold it.
      def self.keep(found)
        value = yield
        found[value] = true if LITERAL_KINDS.any? { |kind| kind === value }
      rescue Ractor::IsolationError, NameError
        nil
      end
      private_class_method :keep
    end
  end
end
