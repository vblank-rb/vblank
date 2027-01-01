# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Runs a game's setup on Ruby's numbers from one seed, and refuses a `Kernel.srand` or a
    # `Random.srand` made while it runs.
    #
    # Setup runs as Ruby, so a method of the game's own that it calls draws with Ruby's `rand`,
    # `sample` and `shuffle`, and what they give is written into the cartridge. Started from one
    # seed each time setup runs, they give every build of the same source the same numbers, and so
    # the same cartridge, and give each reading of the game what the reading before it had. Threads
    # of one Ractor share that generator, so two builds at once in two threads are not promised it.
    #
    # A bare `srand` reaches the game's own (Builder#srand) and is refused there; one with a
    # receiver is Ruby's. Either seeds Ruby's generator, and the game's `rand` draws from the game's
    # own, so the numbers would not be the ones Ruby gives.
    #
    # ### Why a method in front, and not a trace
    #
    # Under a trace of calls Ruby marks every method it holds, and YJIT, Ruby's compiler of hot
    # methods, compiles no more of what is marked: a large game then builds in some three times the
    # instructions (docs/plain-ruby-compiler/watching-setup.md). So a method of VBlank's stands in
    # front of each `srand` from the day this file is loaded, and does nothing but call Ruby's own
    # except on a thread that runs a game's setup. A game builds on one thread, which makes this
    # right for two builds at once, in threads or in Ractors.
    #
    # Not seen: a `srand` reached by an alias taken before VBlank loads, by `instance_method` bound
    # to another object, or by an `alias_method` chain that a later file puts over it.
    module SeedWatch
      # The thread variable set while the thread runs a game's setup, to the file the setup is
      # written in. A thread variable is seen by every Fiber of the thread, as `Thread.current[]`
      # is not.
      IN_SETUP = :vblank_runs_game_setup

      SETUP_SEED = 1 # Where Ruby's generator starts each time a game's setup runs

      # Put in front of `Kernel.srand` and `Random.srand`.
      module Srand
        def srand(*given) # :nodoc:
          game_file = Thread.current.thread_variable_get(IN_SETUP)
          SeedWatch.refuse_srand_in_setup!(self, game_file, caller_locations(1, 1).first) if game_file
          super
        end
      end

      # Runs the block, a game's setup written in +game_file+, and leaves Ruby's generator going for
      # the program that builds: seeded afterwards with a number drawn from it before. Seeding it
      # with the seed it had would start that sequence again, and draws already made would come
      # round. A program that seeded its own generator still draws the same numbers each run.
      def self.watching(game_file)
        thread = Thread.current
        before = thread.thread_variable_get(IN_SETUP)
        seed_after = Random.rand(1 << 62) # Must be drawn before the generator is seeded
        Kernel.srand(SETUP_SEED) # Must come before IN_SETUP is set, which refuses it
        thread.thread_variable_set(IN_SETUP, game_file)
        yield
      ensure
        thread.thread_variable_set(IN_SETUP, before)
        Kernel.srand(seed_after) if seed_after
      end

      # Refuses the call of `srand` on +owner+ made at +from+, a Thread::Backtrace::Location, in a
      # setup written in +game_file+, where the line is the game's: not VBlank's, Ruby's or a gem's.
      # A method object run as the block of a Fiber has no line that calls it, and the setup's file
      # is then named alone. A subclass of Random with no name seeds as Random does.
      def self.refuse_srand_in_setup!(owner, game_file, from)
        return if from && !RubyCompiler.game_code_path?(from.path)

        place = from ? "#{File.basename(from.path)}:#{from.lineno}" : File.basename(game_file)
        raise Refused.at(place, "`#{owner.name || "Random"}.srand`",
                         why: "It seeds Ruby's own generator, and the `rand` of a game " \
                              "draws from the generator of the game. " \
                              "The numbers would not be the ones Ruby gives.",
                         fix: "To fix this, write `seed n` for the numbers of the game, " \
                              "or `Random.new(n)` and its `rand`. " \
                              "For a table made in setup, write `shuffle(random: Random.new(n))`.")
      end

      [Kernel, Random].each { |owner| owner.singleton_class.prepend(Srand) }
    end
  end
end
