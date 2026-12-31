# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The shortcuts the compiler takes, each with an off switch, all asked through this one object.
    #
    # A shortcut is a place where the compiler proves something about the game and builds something
    # cheaper because of it: a value it knows, an Array it never has to change, a copy it leaves out. What
    # it builds without the proof is the plain form, which is right whatever the game does and costs more.
    # With a shortcut off the compiler never asks the proof, so a game that plays wrong with it and
    # right without it has a fault in that proof, and the one switch names it. A game that plays wrong
    # with every shortcut off has a fault in the design, which no shortcut can explain.
    #
    # The compiler asks for a proof like this, and never reads a flag of its own:
    #
    #     return given.value if @builder.shortcuts.proved?(:copies_left_out) { !written_since?(given) }
    #
    # The block is the proof. Where the shortcut is on, it runs and its answer is used. Where the shortcut
    # is off, it never runs, and the answer is nil, which is the plain form's.
    #
    # ### Turning them off
    #
    # `VBLANK_PLAIN=1` turns off every shortcut that can be turned off, for each game built in the
    # process, and `VBLANK_PLAIN=place_checks,array_tables` turns off those two. `rake test:compiler PLAIN=1` sets it
    # for the compiler's tests, by hand and never in the suite: the build is slower, and a test that
    # disagrees with Ruby with everything off is a fault the shortcuts hid. A game states its own with
    # `Settings.new(shortcuts: Shortcuts.without(:place_checks))`.
    #
    # ### The list
    #
    # LIST is what each switch turns off, and what is built instead. It is also in
    # docs/plain-ruby-compiler/shortcuts.md.
    #
    # ### A fault planted for a test
    #
    # A test plants a fault with a subclass that answers one proof wrongly (`proved` is the only method it
    # overrides), so the shipped code holds no fault and no switch for one. See
    # test/all/vblank/ruby_compiler/test_shortcuts_off.rb.
    class Shortcuts
      # One shortcut: its +name+, what the compiler +proves+ to take it, and what it builds +plain+ where it is off.
      # +limit+ is nil where the plain form builds every game the tests hold. Otherwise it says which games it does not build, and
      # `VBLANK_PLAIN=1` leaves that shortcut on: only a list of names turns it off.
      Entry = Data.define(:name, :proves, :plain, :limit) do
        def initialize(name:, proves:, plain:, limit: nil) = super

        def everywhere? = limit.nil?
      end

      LIST = [
        Entry.new(name: :branches_not_taken,
                  proves: "a test on a known value decides the branch while building, and the other side is never walked",
                  plain: "both sides are walked behind a test the game makes on the known value",
                  limit: "a side the known test rules out may hold code that cannot build there (a call on a number where the test shows it is not one, a `break` in a loop written out, a side taken only for one console, tested by its name)"),
        Entry.new(name: :not_nil,
                  proves: "a value tested or used once is not nil on the lines that follow",
                  plain: "every use of a value that may be nil tests it again",
                  limit: "a test that rules a kind out leaves a call on the wrong kind in a side the build cannot drop, and a value a Hash or Array may give as nil is refused"),
        Entry.new(name: :class_narrowing,
                  proves: "inside `when Enemy` or after `x = enemy`, a place that holds one of several objects holds fewer",
                  plain: "every call on the place is a branch on each object it may hold",
                  limit: "a place given one of two classes, or nil, is refused where a call needs the one"),
        Entry.new(name: :parts_by_value,
                  proves: "an object made as the game plays that nothing changes after it is made is its fields, with no slot",
                  plain: "every object of a class made as the game plays is a slot of its class's room",
                  limit: "a room holds numbers, flags, Symbols and other objects, so a class with a field that holds an Array, a String or the game is refused"),
        Entry.new(name: :known_once_part,
                  proves: "a `once` or `@x ||=` block reads nothing the game plays, so it runs as setup and is one known part",
                  plain: "the block is made as the game plays, behind a flag, on the first pass that reaches it",
                  limit: "a part made as the game plays is kept by value or in a room, so one whose field holds the game or an Array is refused, and each such once is a build warning"),
        Entry.new(name: :array_tables,
                  proves: "an Array no line changes is a table in the cartridge",
                  plain: "it is a list the game keeps, as an Array the game changes is. An Array no local of setup holds stays a table",
                  limit: "`values_at`, `for`, nil items and Strings in an Array the game changes are refused, since only a table builds them"),
        Entry.new(name: :row_reuse,
                  proves: "a row of a pool that no variable can still reach is free for the next Array made",
                  plain: "every Array made takes a row of its own, and the pool is as big as the Arrays made"),
        Entry.new(name: :copies_left_out,
                  proves: "nothing wrote what a played value reads between where Ruby read it and where it is used (IR::Unchanging)",
                  plain: "a played value is copied into a variable where Ruby read it, and the use reads the copy",
                  limit: "a verb that follows a number (`draw_text`, `mark`) refuses a copy of it"),
        Entry.new(name: :copies_dropped,
                  proves: "a variable the compiler made is read before the number it copied can change, or never read, or never alive with another (IR::UnneededCopies, IR::SharedSlots)",
                  plain: "every variable the compiler made is kept, and none shares a slot with another"),
        Entry.new(name: :copied_routines_merged,
                  proves: "routines made from one method on one object that differ only in numbers written where a variable can stand are one program (IR::CopiedRoutines)",
                  plain: "each call's numbers stay worked into a routine of its own"),
        Entry.new(name: :library_fields_unsearched,
                  proves: "a field of an object that is no part of the game, which no place of the game plays, is read as setup left it, so no path to the object is searched for (Places#read_field)",
                  plain: "the search for a path goes over every object of the game for each such read"),
        Entry.new(name: :narrow_tables,
                  proves: "every entry of a table fits a byte or a half, so the table is kept that wide",
                  plain: "every entry of a table is a signed word"),
        Entry.new(name: :place_checks,
                  proves: "a place the game works out is in the Array from its tree (a loop's number, a mask, a remainder)",
                  plain: "the place is tested against the Array's size before it is used, and an error is the game's stop",
                  limit: "a read of a Hash at a place not proven in range may be nil, which the console refuses"),
        Entry.new(name: :loop_places,
                  proves: "the number of a `repeat` is 0 or more and below its count, and below the size of the Array the loop counts where its block leaves that size alone (LoopPlaces)",
                  plain: "a read at the loop's number is tested like a read at any place the build knows nothing of"),
        Entry.new(name: :replaced_arrays,
                  proves: "a name given a new Array, made from known items, is the only place that held the old, with no other local, part field, Struct member or item of setup holding it either, so the new one is made in the old one's row (ArrayPools)",
                  plain: "an Array a name is given in place of another takes a row that no variable holds, found as the game plays"),
        Entry.new(name: :item_against_variable,
                  proves: "an Array's item read only to be compared with a variable that holds a number needs no flag for nil, since nil is equal to no number: where there is none the read gives that number with its lowest bit turned over (ArrayCalls)",
                  plain: "the read keeps a flag that says whether the place held an item, and the comparison tests it"),
        Entry.new(name: :floors_of_nonnegatives,
                  proves: "a variable that the lines above, in the same routine, tested to be 0 or more, or a variable or a sum that stays 0 or more over the whole run and is the same number at each read (IR::Backends::NumberRanges), divided by a positive number written in the program, rounds down and toward zero the same way, so Ruby's `/` is the console's plain divide (IR::KnownSizes)",
                  plain: "every divide of a played number keeps the remainder taken off first, so the divide is exact whatever the sign"),
        Entry.new(name: :sizes_in_flow,
                  proves: "the lines before a check that stops the game, in the same routine, set the number it tests or tested it, so the check cannot fail: a push to an Array made empty a few lines up, a last item read after one was, a place under a test (IR::KnownSizes)",
                  plain: "every push checks that the Array is not full, every read of an end that it is not empty, and every place that it is in the Array"),
        Entry.new(name: :ends_in_order_over_the_run,
                  proves: "a check that stops the game, which no line of the game can make fail because every number its test reads stays in a range, over the whole run, that rules the test out: a clamp whose ceiling only ever holds numbers from its floor up (IR::KnownSizes with IR::Backends::NumberRanges)",
                  plain: "every clamp of two numbers the game works out keeps its check that the floor is not above the ceiling, and every `raise` under a test keeps its stop")
      ].freeze

      # What cannot be turned off, and why: each is part of what a kind of value is, so the compiler cannot
      # build without it.
      NOT_SWITCHABLE = [
        Entry.new(name: :literals_are_known,
                  proves: "a literal, a Symbol, a constant or a part setup made is the real Ruby object",
                  plain: "none: a Symbol must be a known name to be numbered, a part must be known to be walked, and setup runs as Ruby"),
        Entry.new(name: :known_answers,
                  proves: "a core method on known values has one answer, worked out while building (a flat answer: `3 + 4` is 7, `[1, 2].size` is 2)",
                  plain: "none: the answer is a number the build needs to know, for the size of an Array, the count of a loop, the index of a table, the number of a Symbol"),
        Entry.new(name: :kinds_decide_widths,
                  proves: "a flag is 0, 1 or 2, and a state is a number below the most names a byte holds",
                  plain: "none: a kind holds only what its kind is, and states are numbered in a byte by what a state is"),
        Entry.new(name: :known_loops_written_out,
                  proves: "a loop over known bounds goes round while building, up to 64 rounds",
                  plain: "none: a round that reads an Array by its index needs the number as a known one to find the Array's table")
      ].freeze

      NAMES = LIST.map(&:name).freeze

      # The shortcuts of +ENV+'s `VBLANK_PLAIN`: all on where it is unset or empty, all that can be off everywhere off for `1` or
      # `all`, and the named ones off for a list of names.
      def self.default
        words = ENV.fetch("VBLANK_PLAIN", "").split(",").map(&:strip).reject(&:empty?)
        return ALL_ON if words.empty?
        return EVERYWHERE_OFF if %w[1 all true].include?(words.first)

        without(*words.map(&:to_sym))
      end

      # All of +names+ turned off.
      def self.without(*names)
        unknown = names - NAMES
        raise ArgumentError, "No shortcut is named #{unknown.first.inspect}. They are: #{NAMES.join(', ')}." unless unknown.empty?

        new(names.freeze)
      end

      # Which shortcuts are off.
      attr_reader :off

      def initialize(off = [].freeze)
        @off = off
        freeze
      end

      def enabled?(name) = !@off.include?(name)

      # The answer of +proof+ where the shortcut +name+ is on, or nil where it is off and +proof+ never runs.
      def proved(name)
        enabled?(name) ? yield : nil
      end

      # Is +proof+'s answer true, where the shortcut +name+ is on?
      def proved?(name, &) = proved(name, &) ? true : false

      # What tells one set of shortcuts from another, for the key of a kept build (KnownSeed).
      def key = @off.sort.join(",")

      ALL_ON = new.freeze
      ALL_OFF = new(NAMES).freeze
      EVERYWHERE_OFF = new(LIST.select(&:everywhere?).map(&:name).freeze).freeze
    end
  end
end
