# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The settings `Array.new` takes for an Array the game keeps, `capacity:`, `width:` and `fast:`,
    # and what setup asks of an Array of things drawn as sprites, `blocked_by` and `put_in_layer`.
    # Setup is real Ruby, and Ruby's `Array.new` refuses these keywords. So while a game's setup runs
    # on the compiler, on the thread that runs it, `Array.new` takes them off, makes Ruby's own Array,
    # and keeps them by that Array. Any other call is Ruby's own.
    module ArraySettings
      # What one `Array.new` was given. +capacity+ is the most items the Array may hold, or nil.
      # +blocked_by+ is the background the Array's things were told to stop against (`blocked_by`
      # below), or nil. +layer_choice+ is the LayerChoice they were put in (`put_in_layer`), or nil.
      # +line+ is where setup's `Array.new` was written, for an Array given `fast:`. +handed_down+
      # says `fast:` and +line+ are those of an Array that holds this one as a row. +multiple_of+ is
      # the PoolMultiple that +capacity+ was worked out as, for an Array the build makes from
      # another that is in a pool, or nil.
      Given = Data.define(:capacity, :width, :fast, :blocked_by, :layer_choice, :line, :handed_down, :multiple_of) do
        def initialize(capacity:, width:, fast:, blocked_by: nil, layer_choice: nil, line: nil, handed_down: false, multiple_of: nil) = super
      end

      # A capacity that is +times+ the room of a row of +pool+ (ArrayPool#note_sizes).
      PoolMultiple = Data.define(:pool, :times)

      # What an Array the build makes from +room+ is given: +times+ its room. Where that room comes
      # from a pool, straight or by way of other Arrays, the Array is given that too, so the pool
      # knows its own room when it is asked for it again (ArrayPool#note_sizes).
      def self.sized_from(room, times: 1)
        from = room.pool_multiple
        multiple = PoolMultiple.new(pool: from.pool, times: from.times * times) if from
        Given.new(capacity: room.capacity * times, width: :word, fast: nil, multiple_of: multiple)
      end

      # What one `put_in_layer` was given: the layer or layers, and the number that picks one.
      LayerChoice = Data.define(:which, :showing)

      # An Array given none.
      NONE = Given.new(capacity: nil, width: :word, fast: nil)

      # The widths an item may be kept in.
      WIDTHS = %i[byte half unsigned_half word].freeze

      # Where the thread running a game's setup keeps the table (an Array to its Given).
      TABLE = :vblank_ruby_compiler_array_settings

      # `Array.new` with the settings taken off: kept in the table while a game's setup runs, and dropped
      # where no build is running, so a game's Ruby makes an ordinary Array there.
      module TakenOff
        def new(*given, **keywords, &)
          return super if keywords.empty?

          ArraySettings.make(self, *given, **keywords, &)
        end
      end

      # What setup asks of an Array whose things are drawn as sprites, as a pool is asked
      # (DSL::Pool). Each is kept by the Array until the pool it is kept as is made (DrawnArray).
      # Neither is a method of Ruby's Array, so an Array that holds anything else and was given no
      # `capacity:`, or any call outside a build, is the NoMethodError Ruby gives.
      module ThingVerbs
        def blocked_by(background)
          ArraySettings.change(self, :blocked_by) do |given|
            DSL::Background.refuse_other_wall!(background)
            given.with(blocked_by: background)
          end
        end

        def put_in_layer(which, showing: nil)
          choice = LayerChoice.new(which: which, showing: showing)
          ArraySettings.change(self, :put_in_layer) { |given| given.with(layer_choice: choice) }
        end
      end

      module_function

      # Runs the block with the settings of each Array it makes kept in +table+.
      def keeping(table)
        outside = Thread.current[TABLE]
        Thread.current[TABLE] = table
        yield
      ensure
        Thread.current[TABLE] = outside
      end

      # The rows of an Array given `fast:` are in the memory it asks for: each row, and each row of
      # a row, takes it where it was given none. +console+ says whether a row given the opposite is
      # refused: the Advance alone has two memories to pick from. Run inside #keeping, on its table.
      # +passed+ is each Array already looked through, with how many items it had then: it is
      # looked through again only where setup has added to it since.
      def pass_fast_to_rows(console, passed = {}.compare_by_identity)
        table = Thread.current[TABLE]
        table.keys.each { |array| pass_fast_to_rows_of(table, array, console, passed) }
      end

      def pass_fast_to_rows_of(table, array, console, passed)
        asked = table[array]
        return if asked.fast.nil? || passed[array] == array.size

        passed[array] = array.size
        array.grep(Array).each do |row|
          given = table.fetch(row, NONE)
          if given.fast.nil?
            table[row] = given.with(fast: asked.fast, line: asked.line, handed_down: true)
            pass_fast_to_rows_of(table, row, console, passed)
          elsif given.fast != asked.fast && console.name == Console::ADVANCE.name
            given.handed_down ? refuse_row_of_two_arrays!(given, asked) : refuse_row_against_array!(given, asked)
          end
        end
      end
      private_class_method :pass_fast_to_rows_of

      # One row in two Arrays, which ask different memories of it.
      def refuse_row_of_two_arrays!(first, second)
        raise Refused.at(second.line,
                         "`fast: #{second.fast}` on an Array, beside `fast: #{first.fast}` on the Array at " \
                         "#{first.line} that holds the same row,",
                         why: "The row is in one memory, so the Arrays that hold it must agree.",
                         fix: "To fix this, give both Arrays the same `fast:`, or remove it from one of them.")
      end
      private_class_method :refuse_row_of_two_arrays!

      def refuse_row_against_array!(row, array)
        raise Refused.at(row.line, "`fast: #{row.fast}` on a row of an Array given `fast: #{array.fast}`,",
                         why: "The console keeps each row where the Array that holds it says.",
                         fix: "To fix this, give both Arrays the same `fast:`, or remove it from one of them.")
      end
      private_class_method :refuse_row_against_array!

      # Is setup running (#keeping)?
      def keeping? = !Thread.current[TABLE].nil?

      # Keeps what the block makes of the settings of +array+, asked +verb+, and answers the Array.
      def change(array, verb)
        table = Thread.current[TABLE]
        given = table&.[](array)
        unless given&.capacity || (table && drawn_or_empty?(array))
          raise NoMethodError.new("undefined method '#{verb}' for an instance of Array", verb, receiver: array)
        end

        table[array] = yield(given || NONE)
        array
      end

      # Can +array+ come to be drawn: it holds things drawn as sprites, or nothing yet?
      def drawn_or_empty?(array)
        array.empty? || DSL::StructSettings.drawn_thing?(array.first)
      end

      # Ruby's own `new` of +kind+, with the settings among +keywords+ kept by the Array it makes.
      def make(kind, *given, **keywords, &)
        settings = kind.equal?(Array) ? keywords.slice(:capacity, :width, :fast) : {}
        rest = keywords.except(*settings.keys)
        refuse_unknown_settings!(rest) if kind.equal?(Array) && Thread.current[TABLE]
        # Ruby's own `new`, which this stands in front of.
        made = Class.instance_method(:new).bind_call(kind, *given, **rest, &) # rubocop:disable VBlank/ReachAround -- Ruby's own Array.new
        table = Thread.current[TABLE]
        return made unless table

        table[made] = checked(settings, made) unless settings.empty?
        # An Array of Structs drawn as sprites is drawn where setup made it among the sprites (PerFrameVerbs#note_array_made).
        building = Builder::Session.builder
        building.note_array_made(made) if settings[:capacity] && building.respond_to?(:note_array_made)
        made
      end

      # Ruby's own error for a keyword `Array.new` does not have (`holds:`) is a TypeError about a Hash.
      # A game's author is told which settings there are instead.
      def refuse_unknown_settings!(keywords)
        return if keywords.empty?

        names = keywords.keys.map { |name| "`#{name}:`" }.join(", ")
        raise ArgumentError, "`Array.new` is given #{names}, which it does not take. " \
                             "It takes `capacity:`, `width:` and `fast:`. To fix this, remove it."
      end

      # +settings+ (a Hash) as a Given, refused where one is no setting an Array can have.
      def checked(settings, made)
        capacity = settings[:capacity]
        unless capacity.nil? || (capacity.is_a?(Integer) && capacity.positive?)
          raise ArgumentError, "`capacity:` is #{capacity.inspect}. It must be the most items the Array can hold, like `capacity: 16`."
        end
        if capacity && made.size > capacity
          raise ArgumentError, "`Array.new` makes #{made.size} items, and `capacity: #{capacity}` is less. Give it a capacity of #{made.size} or more."
        end
        width = settings.fetch(:width, :word)
        raise ArgumentError, "`width:` is #{width.inspect}. It must be :byte, :half, :unsigned_half or :word." unless WIDTHS.include?(width)

        line = Messages::AuthorSource.author_file_and_line unless settings[:fast].nil?
        Given.new(capacity: capacity, width: width, fast: settings[:fast], line: line)
      end
    end

    Array.singleton_class.prepend(ArraySettings::TakenOff)
    Array.prepend(ArraySettings::ThingVerbs)
  end
end
