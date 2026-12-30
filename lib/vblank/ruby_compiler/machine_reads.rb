# frozen_string_literal: true

require "date"

module VBlank
  module RubyCompiler
    # Watches a call of an unpacking routine that the build works out by running it in Ruby
    # (Methods#kept_answer, Methods#worked_out_on_made). Where that run asks for something only this
    # machine or this build knows, its answer must not become part of the game: the run is stopped,
    # and what it asked for, and on which line, is noted (Read).
    #
    # What is asked about: `ENV`; what a Ractor keeps, where a line of the game reads or writes it;
    # whether the build is a shell's (Original.copies_hidden? asks for itself); and the methods
    # ASKING lists, for the home and the working folder, the clock, the date and the time zone, a
    # random number, a program run, and a Thread or a Ractor started, whose own reads the watch of
    # this thread would not see.
    #
    # A call that every machine answers alike goes on: `File.expand_path` of a full path or from the
    # game's own file, `Time.at` with a zone (.same_on_every_machine?).
    #
    # The note is what counts, not the stop. A `rescue Exception` in the game's method takes the
    # stop, and the run then ends with an answer, so the note is asked for however the run ended.
    #
    #--
    # ### Why methods in front, and not a trace
    #
    # A trace of every call marks every method Ruby holds, and YJIT, Ruby's compiler of hot
    # methods, compiles the marked ones badly for the rest of the process
    # (docs/plain-ruby-compiler/watching-setup.md). So an empty module is prepended to `ENV` and to
    # each owner in ASKING as this file loads, and holds a method for each name only while a call is
    # watched: those `ENV`'s singleton class defines then (a game's own `def ENV.x` among them), and
    # those ASKING lists. A method that stayed would break minitest's `stub`, whose alias of a
    # method that calls `super` finds the new method and calls itself for ever.
    #
    # The names `ENV` takes from elsewhere get none: Enumerable's read through `each`, which is in
    # front, and Object's and Kernel's read no variable. A method that hides one that every object
    # uses, even for a moment, makes YJIT compile again much of what it had compiled. So `Time.new`
    # is met in Time's own `initialize`, as `new` is every class's.
    #++
    #
    # ### When the trace is used still
    #
    # - In a Ractor other than the main one: Ruby lets no Ractor change a module another one made. A
    #   trace set there slows the main Ractor too: the mark is on every method the process holds, so
    #   a loop of the main Ractor ran several times slower after one.
    # - Where `ENV` has other modules before Object than it had as VBlank loaded (a later
    #   `prepend`, or `ENV.extend`): a method of theirs may answer without reaching those behind it.
    #   VBlank's own two that note a read call `super`, and do not count.
    # - Where something was prepended to `Ractor` after this file.
    # - Where a Method or an UnboundMethod of `ENV`'s or of `Ractor`'s is held: it runs Ruby's
    #   method, not the one in front. A walk of the heap finds them.
    # - Where the constant `ENV` names another object than it did.
    #
    # Each reason is logged once (`VBLANK_LOG=info`).
    #
    # A trace is not told what a method written in C is given, so it judges a path or a time by the
    # answer. A full path inside this machine's home or working folder is then refused as well: it
    # looks like one made from `~`.
    #
    # ### Refused, though every machine gives the same
    #
    # - `Time.at(0).utc`: `Time.at` is stopped before its zone is changed. `Time.at(0, in: "UTC")`
    #   builds.
    # - `Time.parse` of words that name their zone, and a Time made with no zone and read only for
    #   its count.
    # - `File.basename` of an expanded relative path.
    # - A Thread or a Ractor that reads nothing.
    #
    # ### Not seen
    #
    # - Anything else a computer can be asked: a file read, listed or looked for, `Process.pid` and
    #   its clocks, `fork`, `$$`, `rand` with no receiver, `Random.new` with no seed, Etc, Socket,
    #   what a Thread keeps (`Thread.current[:x]`), and what an extension written in C asks by
    #   itself.
    # - A full path made from the game's own `__FILE__` or `__dir__`, which differs from machine to
    #   machine.
    # - What a gem or Ruby's library keeps in a Ractor's store for the game.
    # - In a Ractor other than the main one, `File.expand_path("../a")` and
    #   `File.expand_path("~root")`: neither answer is inside the home or working folder.
    # - A Method or an UnboundMethod of one ASKING lists, but for a Ractor's store, taken before the
    #   run. To look for those would set the trace in any program that holds one.
    # - A module put in front of one of ASKING's owners after this file, whose method answers without
    #   `super`.
    # - A stub over Original.copies_hidden?: its own answer is the stub's.
    # - A stub or an alias of a method asked about, made while the methods are in front, on another
    #   thread or inside a watched call. It keeps the method in front, which calls `super`, finds the
    #   stub again and calls itself for ever.
    # - A Fiber dropped in the middle of a watched call: the methods stay in front.
    # - A method added to Object, or one of a module put into `ENV` before VBlank loaded, that
    #   answers from what it holds and calls no method of `ENV`'s.
    module MachineReads
      # Stops the run. An Exception, so a plain `rescue` in the game's method does not take it.
      class Stop < Exception # rubocop:disable Lint/InheritException
      end

      # What a run was stopped at: the +words+ of its refusal (RefusalWords), and +lines+, the
      # lines of the game that asked, the innermost first ("game.rb:42").
      Read = Data.define(:words, :lines) do
        # The refusal of the call at +called_at+, which the build was working out.
        def refusal(called_at)
          asked_at, *callers = [*lines, called_at]
          error = Refused::MachineRead.at(asked_at, words.what, why: words.why, fix: words.fix)
          callers.each { |place| error.reached_from(place) }
          error
        end
      end

      # One watched run, and the first Read it was stopped at, or nil.
      class Run
        attr_accessor :read
      end

      # The thread variable that holds the Run while this thread's reads must be stopped. A thread
      # variable is seen by every Fiber of the thread, as `Thread.current[]` is not.
      WATCHING = :vblank_watches_machine_reads

      # The methods +names+ of +owner+ (a class, a module, or the singleton class of one) that ask
      # this machine, and +why+ and +fix+ in the words of a refusal. +front+ is the module put in
      # front of +owner+, empty but while a call is watched.
      Asking = Data.define(:owner, :names, :why, :fix, :front) do
        def initialize(owner:, names:, why:, fix: Constants::READ_ABOVE_ROUTINE)
          front = Module.new
          owner.prepend(front)
          super(owner: owner, names: names, why: why, fix: fix, front: front)
        end

        # What a refusal calls the method +name+: "`Dir.home`".
        def method_words(name)
          return "`Ractor`" if MachineReads.ractor_store?(owner, name)
          return "A shell command in backticks" if name == :`
          return "`#{name}`" if owner.equal?(Kernel)
          return "`#{owner}.new`" if name == :initialize

          owner.singleton_class? ? "`#{owner.attached_object}.#{name}`" : "`#{owner}##{name}`"
        end
      end

      RACTOR_STORE_METHODS = %i[[] []= store_if_absent].freeze
      PROGRAM_START_METHODS = %i[` system spawn exec].freeze
      # Those a path or a folder can tell which folder is read.
      PATH_METHODS = %i[expand_path absolute_path realpath realdirpath].freeze

      RUNNING_MACHINE_CLAUSE = "the machine that runs the code, and this code runs after the build."
      HOME_FOLDER_REASON = "It reads the home folder of #{RUNNING_MACHINE_CLAUSE}".freeze
      WORKING_FOLDER_REASON = "It reads the working folder of #{RUNNING_MACHINE_CLAUSE}".freeze
      EITHER_FOLDER_REASON = "It reads the home folder or the working folder of #{RUNNING_MACHINE_CLAUSE}".freeze
      CLOCK_REASON = "It reads the clock of #{RUNNING_MACHINE_CLAUSE}".freeze
      TIME_ZONE_REASON = "It reads the time zone of #{RUNNING_MACHINE_CLAUSE}".freeze
      PROGRAM_RUN_REASON = "It runs a program of #{RUNNING_MACHINE_CLAUSE}".freeze
      THREAD_REASON = "A thread can read #{RUNNING_MACHINE_CLAUSE}".freeze
      RACTOR_START_REASON = "A Ractor can read #{RUNNING_MACHINE_CLAUSE}".freeze
      RANDOM_REASON = "It gives a new random number on each build, and this code runs after the build."

      GIVE_ZONE_FIX = 'To fix this, give the zone, for example `in: "UTC"`.'
      NAME_ZONE_FIX = 'To fix this, give the zone: use `Time.new` with `in: "UTC"`.'
      GETLOCAL_ZONE_FIX = 'To fix this, give the zone, for example `getlocal("UTC")`.'
      LOCALTIME_ZONE_FIX = 'To fix this, give the zone, for example `localtime("UTC")`.'
      NO_THREAD_FIX = "To fix this, do the work here without a thread or a Ractor."
      SEED_FIX = "To fix this, use a generator with a seed, for example `Random.new(1).rand(6)`."

      # The two rows for Ractor's singleton class. Must be made in this order: the store's module is
      # then the first Ruby meets, which #reason_to_trace looks for.
      RACTOR_START_ROW = Asking.new(owner: Ractor.singleton_class, names: %i[new], why: RACTOR_START_REASON,
                                    fix: NO_THREAD_FIX)
      RACTOR_STORE_ROW = Asking.new(owner: Ractor.singleton_class, names: RACTOR_STORE_METHODS,
                                    why: Constants::MACHINE_READS[:Ractor])

      # Shareable, since a build in another Ractor reads it.
      ASKING = Ractor.make_shareable([
        RACTOR_START_ROW,
        RACTOR_STORE_ROW,
        Asking.new(owner: Ractor, names: %i[[] []=], why: Constants::MACHINE_READS[:Ractor]),
        Asking.new(owner: Dir.singleton_class, names: %i[home], why: HOME_FOLDER_REASON),
        Asking.new(owner: Dir.singleton_class, names: %i[pwd getwd], why: WORKING_FOLDER_REASON),
        Asking.new(owner: File.singleton_class, names: PATH_METHODS, why: EITHER_FOLDER_REASON),
        Asking.new(owner: Time.singleton_class, names: %i[now], why: CLOCK_REASON),
        Asking.new(owner: Time.singleton_class, names: %i[at], why: TIME_ZONE_REASON, fix: GIVE_ZONE_FIX),
        Asking.new(owner: Time.singleton_class, names: %i[local mktime], why: TIME_ZONE_REASON, fix: NAME_ZONE_FIX),
        Asking.new(owner: Time, names: %i[initialize], why: TIME_ZONE_REASON, fix: GIVE_ZONE_FIX),
        Asking.new(owner: Time, names: %i[getlocal], why: TIME_ZONE_REASON, fix: GETLOCAL_ZONE_FIX),
        Asking.new(owner: Time, names: %i[localtime], why: TIME_ZONE_REASON, fix: LOCALTIME_ZONE_FIX),
        Asking.new(owner: Date.singleton_class, names: %i[today], why: CLOCK_REASON),
        Asking.new(owner: DateTime.singleton_class, names: %i[now], why: CLOCK_REASON),
        Asking.new(owner: Kernel, names: PROGRAM_START_METHODS, why: PROGRAM_RUN_REASON),
        Asking.new(owner: Kernel.singleton_class, names: PROGRAM_START_METHODS, why: PROGRAM_RUN_REASON),
        Asking.new(owner: Kernel.singleton_class, names: %i[rand], why: RANDOM_REASON, fix: SEED_FIX),
        Asking.new(owner: Random.singleton_class, names: %i[rand], why: RANDOM_REASON, fix: SEED_FIX),
        Asking.new(owner: Process.singleton_class, names: %i[spawn exec], why: PROGRAM_RUN_REASON),
        Asking.new(owner: IO.singleton_class, names: %i[popen], why: PROGRAM_RUN_REASON),
        Asking.new(owner: Thread.singleton_class, names: %i[new start fork], why: THREAD_REASON, fix: NO_THREAD_FIX)
      ])

      # Those of ASKING that have a method of each name: a trace asks at every call.
      ASKING_BY_NAME = Ractor.make_shareable(
        ASKING.flat_map(&:names).uniq.to_h { |name| [name, ASKING.select { |asking| asking.names.include?(name) }] }
      )

      # Those written in C that some arguments make the same on every machine: a trace judges them
      # by the answer.
      JUDGED_BY_ANSWER = [*PATH_METHODS, :localtime, :getlocal].freeze

      # The empty module in front of `ENV`, that in front of `Ractor`, and what they stand in front
      # of.
      ENV_FRONT = Module.new
      RACTOR_FRONT = RACTOR_STORE_ROW.front
      FRONTED_ENV = ENV
      ENV_OWNER = ENV.singleton_class
      RACTOR_OWNER = Ractor.singleton_class
      ENV_OWNER.prepend(ENV_FRONT)

      # The modules a call of `ENV`'s meets before Object's, VBlank's own two that note a read and
      # call `super` apart: `vblank build` puts them there before it builds.
      def self.env_modules
        noting = defined?(Live::BuildInputs) ? Live::BuildInputs::ENV_NOTING : []
        ENV_OWNER.ancestors.take_while { |each| !each.equal?(Object) } - noting
      end

      # What #env_modules gave as this file loaded.
      ENV_MODULES = env_modules.freeze

      # The watched calls of the main Ractor's threads that have the methods in front now.
      @watches_in_front = 0
      @fronting = Mutex.new

      # What the block gives. Where it came to a read of the machine: +otherwise+, or, where
      # +refused_at+ is given, the line of the call being worked out, the refusal of that read.
      def self.answer_unless_read(otherwise, refused_at: nil, &)
        run = Run.new
        # A call inside a watched one finds the watch set already, and must not ask `ENV` anything,
        # which would be stopped.
        if Thread.current.thread_variable_get(WATCHING)
          answer = noting_read(run, &)
        elsif (why = reason_to_trace)
          log_trace(why)
          answer = run_under_trace(run, &)
        else
          answer = run_behind_front(run, &)
        end
        return answer unless run.read
        raise run.read.refusal(refused_at) if refused_at

        otherwise
      end

      # Stops the watched call of this thread, if one runs, with +words+ (RefusalWords) for its
      # refusal.
      #
      # Public because every method in front comes here, and Original.copies_hidden?; a game's code
      # does not.
      def self.stop_watched_run(words)
        run = Thread.current.thread_variable_get(WATCHING) or return
        run.read ||= Read.new(words: words, lines: asking_lines)
        raise Stop
      end

      # Stops the watched call at a read of `ENV`.
      def self.stop_at_env
        stop_watched_run(RefusalWords.new(what: "`ENV`", why: Constants::MACHINE_READS[:ENV],
                                          fix: Constants::READ_ABOVE_ROUTINE))
      end

      # Stops the watched call at the method +name+ of ASKING[+row+], given what follows, unless
      # every machine answers it alike.
      def self.stop_at_asking(row, name, *given, **keywords, &)
        return unless Thread.current.thread_variable_get(WATCHING)
        return if same_on_every_machine?(name, given, keywords)

        stop_unless_exempt(ASKING[row], name, given)
      end

      # Stops the watched call at the method +name+ of +asking+, unless the call is one no answer a
      # routine is given comes of: a Ractor's store read by a line that is not the game's (Ruby's
      # YAML library keeps a cache there, and VBlank things of its own), and the time VBlank writes
      # in its log. For the rest, a line of VBlank's can be a wrapper that a game's call went
      # through. +given+ are the arguments, or nil where a trace cannot tell them.
      def self.stop_unless_exempt(asking, name, given)
        if ractor_store?(asking.owner, name)
          return unless asked_by_game?
        elsif name == :now && asking.owner.equal?(Time.singleton_class)
          return if nearest_asking_path&.start_with?(VBlank::LIBRARY_FOLDER)
        end

        stop_watched_run(refusal_words(asking, name, given))
      end

      def self.ractor_store?(owner, name)
        (owner.equal?(Ractor) || owner.equal?(Ractor.singleton_class)) && RACTOR_STORE_METHODS.include?(name)
      end

      # The words of the refusal of the method +name+ of +asking+. Where the arguments +given+ tell
      # which folder, or the clock rather than a time zone, the words say which.
      def self.refusal_words(asking, name, given)
        words = RefusalWords.new(what: asking.method_words(name), why: asking.why, fix: asking.fix)
        if PATH_METHODS.include?(name) && given
          words.with(why: folder_reason(name, given))
        elsif name == :initialize && given && [nil, true].include?(given.first)
          words.with(why: CLOCK_REASON, fix: Constants::READ_ABOVE_ROUTINE)
        else
          words
        end
      end

      # `expand_path` alone reads a "~" as the home folder.
      def self.folder_reason(name, given)
        from_home = name == :expand_path && given.compact.any? { |path| File.path(path).start_with?("~") }
        from_home ? HOME_FOLDER_REASON : WORKING_FOLDER_REASON
      end

      # Do the arguments make the method +name+ give the same on every machine?
      def self.same_on_every_machine?(name, given, keywords)
        case name
        when *PATH_METHODS then full_path?(*given)
        when :at then !keywords[:in].nil?
        when :initialize then zone_given?(given, keywords[:in])
        when :localtime, :getlocal then !given.first.nil?
        else false
        end
      end

      # Does +path+, taken from +folder+, need neither the home folder nor the working folder?
      def self.full_path?(path, folder = nil)
        return true if File.absolute_path?(path) || games_own_path?(path)

        !folder.nil? && !File.path(path).start_with?("~") && full_path?(folder)
      end

      # Is +path+ the file of the game that asks, as Ruby names it, or its folder? A game started
      # by a relative path (`ruby game.rb`) has that relative path for its `__FILE__`.
      def self.games_own_path?(path)
        own = nearest_asking_path
        return false unless own && RubyCompiler.game_code_path?(own)

        written = File.path(path)
        written == own || written == File.dirname(own)
      end

      # VBlank's wrapper of `UnboundMethod#bind_call`, which a game's call of one goes through.
      WRAPPER_FILE = File.join(File.dirname(__FILE__), "unseen_hook.rb").freeze

      # The file of the line that made the call being looked at: the nearest that is neither this
      # file, nor +watch_file+, nor a wrapper's, nor one of Ruby's own methods written in Ruby. Nil
      # where there is none. A backtrace is read only as far as that line.
      def self.nearest_asking_path(watch_file = nil)
        Thread.each_caller_location do |frame|
          path = frame.path
          next if path.nil? || [__FILE__, watch_file, WRAPPER_FILE].include?(path) || path.start_with?("<internal:")

          return path
        end
        nil
      end

      # Is it a line of a game's that made the call being looked at?
      def self.asked_by_game?(watch_file = nil)
        path = nearest_asking_path(watch_file)
        !path.nil? && RubyCompiler.game_code_path?(path)
      end

      # A time written out with its zone at the end, as `Time.new` reads one.
      TIME_WITH_ZONE = /:\d\d\S*\s*(?:Z|UTC|[+-]\d\d(?::?\d\d){0,2})\z/

      # Do the arguments +given+ of `Time.new`, and its `in:`, name a time and the zone it is in?
      def self.zone_given?(given, zone)
        year = given.first
        return false if year.nil?

        !(zone || given[6]).nil? || (year.is_a?(String) && year.match?(TIME_WITH_ZONE))
      end

      # The frames of the backtrace that ran what is stopped now, the innermost first, as far as the
      # watch: none of this file's, nor of Ruby's own methods written in Ruby. The first frames of a
      # Fiber can have no path.
      def self.asking_frames
        caller_locations.reject { |frame| frame.path.nil? || frame.path.start_with?("<internal:") }
                        .drop_while { |frame| frame.path == __FILE__ }
                        .take_while { |frame| frame.path != __FILE__ }
      end

      # The lines of the game among them ("game.rb:42").
      def self.asking_lines
        asking_frames.select { |frame| RubyCompiler.game_code_path?(frame.path) }
                     .map { |frame| "#{File.basename(frame.path)}:#{frame.lineno}" }
      end

      # Why methods in front would not see every read a call makes now, or nil where they would.
      def self.reason_to_trace
        if !Ractor.current.equal?(Ractor.main) then "it runs in a Ractor other than the main one"
        elsif !ENV.equal?(FRONTED_ENV) then "the constant ENV names another object than it did"
        elsif env_modules != ENV_MODULES then "ENV has other modules than it had as VBlank loaded"
        elsif !RACTOR_OWNER.ancestors.first.equal?(RACTOR_FRONT) then "a module was put in front of Ractor"
        elsif method_object_held? then "a Method of ENV or of Ractor is held"
        elsif unbound_method_held? then "an UnboundMethod of ENV or of Ractor is held"
        end
      end

      # Is a Method of `ENV`'s or of `Ractor`'s held anywhere?
      def self.method_object_held?
        ObjectSpace.each_object(Method).any? do |held|
          receiver = held.receiver
          FRONTED_ENV.equal?(receiver) || (Ractor.equal?(receiver) && RACTOR_STORE_METHODS.include?(held.name))
        end
      end

      # Is an UnboundMethod of `ENV`'s own class, or of `Ractor`'s store, held anywhere?
      def self.unbound_method_held?
        ObjectSpace.each_object(UnboundMethod).any? do |held|
          owner = held.owner
          ENV_OWNER.equal?(owner) || (RACTOR_OWNER.equal?(owner) && RACTOR_STORE_METHODS.include?(held.name))
        end
      end

      # Says that a call is watched by the trace, and why: once for each reason in a Ractor.
      def self.log_trace(why)
        logged = (Ractor.current[:vblank_machine_reads_logged] ||= {})
        return if logged[why]

        logged[why] = true
        Messages::BuildStats.report_outcome(:machine_reads_traced) do
          "A call of an unpacking routine is watched by a trace, which slows what runs after it, because #{why}."
        end
      end

      # What the block gives, with the reads of this thread stopped and noted in +run+. An error
      # raised after a stop the game's method rescued follows from the stop, so it goes no further.
      def self.noting_read(run)
        thread = Thread.current
        before = thread.thread_variable_get(WATCHING)
        thread.thread_variable_set(WATCHING, run)
        yield
      rescue Stop, StandardError, ScriptError
        raise unless run.read
      ensure
        thread.thread_variable_set(WATCHING, before)
      end

      # A `Thread#kill` or `Thread#raise` waits until the methods are all in front, or all taken
      # away again: one that landed part way would leave some there for good. It lands as usual
      # while the block runs.
      def self.run_behind_front(run, &)
        Thread.handle_interrupt(Object => :never) do
          put_methods_in_front
          begin
            noting_read(run) { Thread.handle_interrupt(Object => :immediate, &) }
          ensure
            take_methods_from_front
          end
        end
      end

      def self.put_methods_in_front
        @fronting.synchronize do
          if @watches_in_front.zero?
            define_stopping(ENV_OWNER, ENV_FRONT, ENV_OWNER.instance_methods(false)) { "stop_at_env" }
            ASKING.each_with_index do |asking, row|
              define_stopping(asking.owner, asking.front, asking.names) { |name| "stop_at_asking(#{row}, #{name.inspect}, ...)" }
            end
          end
          @watches_in_front += 1
        end
      end

      def self.take_methods_from_front
        @fronting.synchronize do
          @watches_in_front -= 1
          next unless @watches_in_front.zero?

          without_warnings do
            [ENV_FRONT, *ASKING.map(&:front)].each do |front|
              (front.instance_methods(false) + front.private_instance_methods(false)).each { |name| front.remove_method(name) }
            end
          end
        end
      end

      # Ruby warns when an `initialize` is taken away, whatever module it is in, and Time's front
      # has one. A game's author can do nothing about that line.
      def self.without_warnings
        before = $VERBOSE
        $VERBOSE = nil
        yield
      ensure
        $VERBOSE = before
      end

      # Gives +front+ a method for each of +names+ that makes the call the block writes, which stops
      # a watched call, and else calls on. Each is private where +owner+'s is. The methods are
      # written out as text: `...` passes on a block, a keyword or a splat as it came, and a method
      # made from a block cannot be called from another Ractor.
      def self.define_stopping(owner, front, names)
        methods = names.map do |name|
          "#{"private " if owner.private_method_defined?(name)}def #{name}(...)\n" \
            "::VBlank::RubyCompiler::MachineReads.#{yield name}\nsuper\nend\n"
        end
        front.module_eval(methods.join, __FILE__, __LINE__)
      end

      def self.run_under_trace(run, &)
        tracing = TracePoint.new(:call, :c_call, :c_return) { |point| stop_at_traced(point) }
        noting_read(run) { tracing.enable(target_thread: Thread.current, &) }
      end

      # Stops the watched call where +point+, a call the trace met or the return of one written in
      # C, is a read of the machine.
      def self.stop_at_traced(point)
        returned = point.event == :c_return
        return (stop_at_env unless returned) if ENV.equal?(point.self)

        name = point.method_id
        asking = ASKING_BY_NAME[name]&.find { |each| each.owner.equal?(point.defined_class) } or return
        return unless returned == JUDGED_BY_ANSWER.include?(name)
        given = traced_arguments(name, point.binding) unless returned
        return if returned ? answer_of_any_machine?(point.return_value) : given && same_on_every_machine?(name, given.first, given.last)

        stop_unless_exempt(asking, name, given&.first)
      end

      # The arguments and keywords of a call traced, where +locals+, the binding of one written in
      # Ruby as `Time.at` and `Time#initialize` are, holds them by name. Nil for any other.
      def self.traced_arguments(name, locals)
        return unless %i[at initialize].include?(name)

        given, zone = [%i[year mon mday hour min sec zone], [:in]].map do |names|
          names.map { |each| locals.local_variable_get(each) if locals.local_variable_defined?(each) }
        end
        [given, { in: zone.first }]
      end

      # Can +answer+, a path or a Time, be told to be the same on every machine: outside this
      # machine's home and working folders, or in no zone of this machine's?
      def self.answer_of_any_machine?(answer)
        case answer
        when Time then answer.utc? || !answer.zone.is_a?(String)
        when String then [Dir.home, Dir.pwd].none? { |folder| answer == folder || answer.start_with?("#{folder}/") }
        else true
        end
      end
    end
  end
end
