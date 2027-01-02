# frozen_string_literal: true

module VBlank
  class Builder
    # Random numbers
    #
    # A console has no dice. A game's "random" numbers come from a hidden number that it keeps
    # churning, and the same starting point, called a seed, always gives the same numbers in the
    # same order. That is useful: a game seeded with a constant plays out the same every time,
    # which suits tests and demo screens. To make each playthrough differ, seed from something the
    # player decides, such as how long they waited before pressing Start.
    #
    # ```ruby
    # roll :enemy_x, 0..239            # a random place across the screen
    # beep :powerup if chance(30)      # a 30% drop
    # dx = rand(1..2)                  # a random number to use right away
    # ```
    #--
    # The churn is plain multiply-and-add, which the interpreter and the console agree on to the
    # bit. A concern of Builder: mixed in, so seed, roll, rand and chance are flat DSL verbs. It
    # leans on the builder core (record, ensure_var, at_boot) for everything else.
    #++
    module Randomness
      # The hidden variable holding the stream's state. Every draw churns it; the
      # game never sees it (underscore-prefixed, like the other machinery vars).
      RNG_STATE = :__rng  # :nodoc:

      # How the stream churns: state = state * MULT + INC, which overflows past a
      # 32-bit number and wraps around — and that wraparound *is* the trick that
      # makes the next number look unrelated to the last (see IR::Int32, where the
      # wrap is pinned so every backend churns the number identically). These
      # particular constants (from Numerical Recipes) make it cycle through every
      # possible 32-bit value before repeating, so the stream never gets stuck.
      RNG_MULT = 1_664_525  # :nodoc:
      RNG_INC  = 1_013_904_223  # :nodoc:

      # A draw reads the *top* of the state, not the bottom: churned this way, the
      # low bits fall into a short, obvious rhythm (a coin flip off the last bit
      # would just go 0,1,0,1…), while the high bits look random. Dividing by 2**16
      # brings the top 16 bits down to where we can use them.
      RNG_HIGH_DIV = 65_536  # :nodoc:

      # The most values a single draw can span. Because a draw comes from the top 16
      # bits, it only distinguishes about this many outcomes — ask for a wider spread
      # and the top of the range would never come up. It comfortably covers the whole
      # screen (240x160) and every 15-bit color, so real game ranges never hit it.
      MAX_ROLL_SPAN = RNG_HIGH_DIV / 2  # :nodoc:

      # Where the stream starts when a game never calls +seed+. Any fixed value keeps
      # an unseeded game reproducible; it has to be written explicitly at boot because
      # console memory isn't reliably zero when the machine powers on (the same reason
      # the input snapshots are cleared up front).
      DEFAULT_SEED = 0x2545_F491  # :nodoc:

      # Sets the starting point of the random numbers.
      #
      # The same seed replays the same numbers in the same order every time, so `seed 42` makes a
      # game play out identically, which suits a test or a demo screen. Seeding from a value the
      # player influences makes each playthrough differ.
      #
      # ```ruby
      # seed 42
      # seed waited   # how long the player waited before pressing Start
      # ```
      #
      # * `n` - the new starting point: a number, a variable or a calculation.
      def seed(n)
        mark_rng_used
        n = DSL::Value.whole(n)
        record(Build.set(RNG_STATE, DSL::Value.node_for(n)))
        ensure_var(n)
      end

      # Moves the random numbers on by one step, to make a game unpredictable.
      #
      # The console has no true randomness, so the surprise has to come from the one thing nobody
      # can predict: when the player acts. Call this every frame while you wait for them. Where
      # the numbers have got to when they press the button depends on their timing, so each
      # playthrough differs. A game that never calls it is perfectly repeatable.
      #
      # ```ruby
      # scene :title do
      #   draw_text "PRESS START", 76, 100, :gray
      #   randomize                              # keep stirring while we wait
      #   call :new_game if pressed(:start)      # start from wherever it landed
      # end
      # ```
      def randomize
        mark_rng_used
        emit_rng_step
      end

      # Gives the random numbers themselves, for a `save_data` record to keep.
      #
      # A load then puts them back where the save found them, so the rolls after a load are the
      # rolls there would have been.
      #
      # ```ruby
      # save_data :slot do
      #   keep hearts, random_numbers
      # end
      # ```
      def random_numbers
        mark_rng_used
        DSL::RandomNumbers.new(RNG_STATE)
      end

      # Draws a random whole number from a range into a variable, and returns the variable.
      #
      # ```ruby
      # roll :enemy_x, 0..239      # somewhere across the screen
      # roll :dir, 0..1            # a coin flip
      # roll :dx, -2..2            # a nudge left or right
      # ```
      #
      # * `name` - the variable to store the draw in.
      # * `range` - an ordinary Ruby range to draw from, such as `0..239` or `0...100`.
      def roll(name, range)
        lo, width = range_bounds(range)
        draw_into(name, lo, Build.int(width))
      end

      # Draws a random number and gives it back as a value to use right away.
      #
      # `rand(100)` draws one of the 100 numbers from 0 to 99, as in Ruby, and `rand(1..6)` draws
      # from a range. Assign it (`dx = rand(1..2)`) or build a calculation from it
      # (`rand(10) * 10`). Each call draws into a variable of its own, so two draws in one
      # calculation are independent.
      #
      # ```ruby
      # luck = rand(100)             # 0 to 99
      # dx = rand(1..2)              # a speed of 1 or 2
      # star_x = rand(24) * 10       # a column ten pixels apart
      # ```
      #
      # ### Picked once, or picked as the game plays
      #
      # In the game's own code, the console draws the number as the game plays, so each draw can
      # differ. In a method that setup calls, such as `initialize`, Ruby picks the number once, as
      # the game is built, and every player gets that same number. Ruby's `sample` and
      # `shuffle` are the same.
      #
      # ```ruby
      # class Enemy
      #   def initialize
      #     @x = rand(240)           # picked once, as the game is built
      #   end
      #
      #   def come_back
      #     @x = rand(240)           # drawn each time the game calls this as it plays
      #   end
      # end
      # ```
      #
      # * `limit_or_range` - how many numbers to draw from, counted from 0: a whole number above 0. Or an
      #   ordinary Ruby range to draw from. The number, and each end of the range, is written in the program,
      #   or in a plain Ruby game is picked by the game from values the build can list, such as a record's.
      def rand(limit_or_range = nil)
        written = @written_draw
        @written_draw = nil
        roll(next_rng_var, range_drawn_from(limit_or_range, written))
      end

      # Keeps what a line of the game writes as the end of the range it hands `rand`, for the
      # refusal to quote. +node+ is the argument's tree. For the plain Ruby compiler.
      def note_written_draw(node)  # :nodoc:
        top = node.is_a?(Prism::RangeNode) ? node.right : node
        return @written_draw = nil if top.nil?

        alone = top.is_a?(Prism::LocalVariableReadNode) || top.is_a?(Prism::InstanceVariableReadNode) ||
                (top.is_a?(Prism::CallNode) && top.arguments.nil? && top.name.match?(/\A\w/))
        @written_draw = alone ? top.slice : "(#{top.slice})"
      end

      # Asks a question that holds a given percent of the time.
      #
      # Use it with `if`, and join it with `&&` and `||` as you would a comparison.
      #
      # ```ruby
      # beep :powerup if chance(30)   # a 30% drop
      # ```
      #
      # * `percent` - how often it holds, as a whole number from 0 (never) to 100 (always).
      def chance(percent)
        unless percent.is_a?(Integer) && (0..100).cover?(percent)
          raise ArgumentError, "chance needs a whole percent from 0 to 100. You gave #{Messages::PlainWords.words_for_given(percent)}."
        end

        draw = next_rng_var
        roll(draw, 0...100) # 0..99
        # Wrap the test as a `chance` value node (true when the 0..99 draw is below
        # percent), so it reads as a probability rather than a bare comparison — the
        # cost estimator weighs a body it gates by percent.
        DSL::Condition.new(self, Build.chance(Build.var_ref(draw), percent))
      end

      # Refuses Ruby's `srand` in a game, and says what to write instead.
      #
      # `srand` seeds Ruby's generator. The game's `rand` draws from the game's own generator, which
      # only `seed` sets, so `srand(5)` then `rand` would give numbers that Ruby does not give.
      def srand(*args) # :nodoc:
        value = args.first.is_a?(Integer) ? args.first : 5
        path, line = author_frame
        where = path ? "#{File.basename(path)}:#{line}: " : ""
        raise ArgumentError,
              "#{where}`srand` cannot seed the random numbers of a game. It seeds Ruby's own generator, " \
              "and the `rand` of a game draws from the game's generator. The numbers would not be the ones " \
              "Ruby gives. To fix this, write `seed #{value}` for the numbers of the game, or " \
              "`Random.new(#{value})` and its `rand`. For a table made in setup, write " \
              "`shuffle(random: Random.new(#{value}))`."
      end

      # Draws a number from 0 to below +size+, a number above 0 that the game works out and that is
      # never more than +most+: the number `rand(0...size)` gives where the size is written in the
      # program. For the plain Ruby compiler's `sample`.
      def draw_place_below(size, most:)  # :nodoc:
        range_bounds(0...most)
        draw_into(next_rng_var, 0, DSL::Value.node_for(size))
      end

      # Starts the stream at +seed+ as the game powers on, which is where a `Random` made in setup starts (the plain
      # Ruby compiler's stand-in for it). It is `seed` written before the game runs, with nothing drawn before it.
      def start_random_numbers_at(seed)  # :nodoc:
        mark_rng_used
        @rng_start_seed = seed
      end

      private

      # Note that the program draws random numbers, and make sure the stream's state
      # variable exists. The one-time seed at boot is added by #initialize_rng_stream.
      # The lines that draw into a hidden variable, which write it without changing what was drawn.
      private def note_draw_lines(lines) = lines.each { |line| draw_lines[line] = true }

      private def draw_lines = (@draw_lines ||= {}.compare_by_identity)

      def mark_rng_used
        @prng_used = true
        ensure_var(RNG_STATE)
      end

      # Churn the stream to its next state: state = state * MULT + INC (wrapping past
      # 32 bits — that overflow is what scrambles it).
      def emit_rng_step
        step = Build.binop(:+, Build.binop(:*, Build.var_ref(RNG_STATE), Build.int(RNG_MULT)), Build.int(RNG_INC))
        record(Build.set(RNG_STATE, step))
      end

      # Draws a number into the variable +name+: one of the +width+ numbers from +lo+ up, +width+
      # being a node.
      def draw_into(name, lo, width)
        mark_rng_used
        ensure_var(name)
        emit_rng_step
        # Take the random high bits of the state, fold them non-negative, then fit
        # them into the range: value = (high mod width) + lo.
        drawing = [record(Build.set(name, Build.binop(:/, Build.var_ref(RNG_STATE), Build.int(RNG_HIGH_DIV)))),
                   record(Build.abs(name)),
                   record(Build.set(name, range_reduce(name, lo, width)))]
        note_draw_lines(drawing) if name.start_with?("__rand_")
        DSL::Value.new(self, Build.var_ref(name), name: name)
      end

      # Fit a non-negative draw into [lo, lo+width): value = (draw mod width) + lo.
      # There's no modulo op, so spell it out as draw - (draw / width) * width; with
      # a non-negative draw, division-toward-zero makes that a true remainder.
      def range_reduce(name, lo, width)
        quotient = Build.binop(:/, Build.var_ref(name), width)
        modulo = Build.binop(:-, Build.var_ref(name), Build.binop(:*, quotient, width))
        lo.zero? ? modulo : Build.binop(:+, modulo, Build.int(lo))
      end

      # The range `rand(given)` draws from. Ruby gives other things for 0, a number below it, a
      # fraction and nothing at all, so each is refused rather than read as a range.
      def range_drawn_from(given, written)
        return 0...given if given.is_a?(Integer) && given.positive?

        refuse_worked_out_draw!(given, written)
        return given if given.is_a?(Range)

        raise ArgumentError,
              "rand needs a whole number above 0, or a range of whole numbers. " \
              "You gave #{given.nil? ? 'nothing' : Messages::PlainWords.words_for_given(given)}. " \
              "To fix this, write `rand(6)` for a number from 0 to 5, or `rand(1..6)` for one from 1 to 6."
      end

      # Refuses `rand(given)` where the game works out the number, or an end of the range.
      def refuse_worked_out_draw!(given, written)
        ends = given.is_a?(Range) ? [given.begin, given.end] : [given]
        return unless ends.any? { |each_end| Messages::PlainWords.game_number?(each_end) }

        line = remainder_line(given, written)
        raise ArgumentError,
              "rand needs numbers that are written in the program. You gave #{Messages::PlainWords.words_for_given(given)}. " \
              "To fix this, draw from a big number and keep the remainder#{line ? ": `#{line}`" : ' with `%`'}."
      end

      # The line that draws from the numbers `rand(given)` asks for, where the numbers start at 0
      # or 1 and +written+ is what the game's line says for the number it works out. Nil for any
      # other start, and for a line of setup, which Ruby runs with no tree to quote.
      def remainder_line(given, written)
        start, top, below = given.is_a?(Range) ? [given.begin, given.end, given.exclude_end?] : [0, given, true]
        return nil unless written && top.is_a?(DSL::Value) && Integer === start # rubocop:disable Style/CaseEquality -- may be a number of the game's

        case [start, below]
        when [0, true] then "rand(1000) % #{written}"
        when [0, false] then "rand(1000) % (#{written} + 1)"
        when [1, false] then "rand(1000) % #{written} + 1"
        end
      end

      # A fresh hidden variable to hold one anonymous draw (for #rand / #chance).
      # Named per call at build time, so a draw inside a loop reuses the one variable
      # every frame rather than allocating forever.
      def next_rng_var
        @rng_seq += 1
        :"__rand_#{@rng_seq}"
      end

      # The range's inclusive low bound and its width (how many values it spans),
      # accepting both 0..9 and 0...10. Every way a range can be wrong gets its own
      # plain-language error rather than a wrong distribution or a crash downstream:
      # a non-range or non-whole-number bounds (including an endless `0..`, whose end
      # is nil); bounds too big for the console's 32-bit numbers; an empty range; or
      # one wider than a single draw can actually cover.
      def range_bounds(range)
        unless range.is_a?(Range) && range.begin.is_a?(Integer) && range.end.is_a?(Integer)
          raise ArgumentError,
                "roll/rand needs a range of whole numbers, like 0..9 or 0...10. You gave #{Messages::PlainWords.words_for_given(range)}."
        end

        lo = range.begin
        hi = range.exclude_end? ? range.end - 1 : range.end
        unless in_int32?(lo) && in_int32?(hi)
          raise ArgumentError,
                "The range #{range.inspect} does not fit the console. Each end must fit in a " \
                "32-bit number (#{IR::Int32::MIN}..#{IR::Int32::MAX})."
        end

        width = hi - lo + 1
        unless width.positive?
          raise ArgumentError, "The range #{range.inspect} is empty. Its start must be at or below its end."
        end
        if width > MAX_ROLL_SPAN
          raise ArgumentError,
                "roll/rand can spread across at most #{MAX_ROLL_SPAN} values at once. " \
                "#{range.inspect} spans #{width}. For a wider spread, multiply a smaller roll, " \
                "for example rand(0..999) * 1000 + rand(0..999)."
        end

        [lo, width]
      end

      # Whether a number fits in the console's signed 32-bit world — the range every
      # value lives in (see IR::Int32). A bound outside it would wrap silently.
      def in_int32?(number)
        number.between?(IR::Int32::MIN, IR::Int32::MAX)
      end

      # If the program draws random numbers, plant a fixed seed at boot, so an
      # unseeded game is reproducible and every backend (and the real console, whose
      # RAM isn't zero at boot) starts the stream from the same place. An explicit
      # `seed` later just overwrites it.
      def initialize_rng_stream
        at_boot(Build.set(RNG_STATE, Build.int(@rng_start_seed || DEFAULT_SEED))) if @prng_used
      end
    end
  end
end
