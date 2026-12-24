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
      Given = Data.define(:capacity, :width, :fast, :blocked_by, :layer_choice) do
        def initialize(capacity:, width:, fast:, blocked_by: nil, layer_choice: nil) = super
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

        Given.new(capacity: capacity, width: width, fast: settings[:fast])
      end
    end

    Array.singleton_class.prepend(ArraySettings::TakenOff)
    Array.prepend(ArraySettings::ThingVerbs)
  end
end
