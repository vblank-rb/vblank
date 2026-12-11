# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The settings `Array.new` takes for an Array the game keeps, `capacity:`, `width:` and `fast:`.
    # Setup is real Ruby, and Ruby's `Array.new` refuses these keywords. So while a game's setup runs
    # on the compiler, on the thread that runs it, `Array.new` takes them off, makes Ruby's own Array,
    # and keeps them by that Array. Any other call is Ruby's own.
    module ArraySettings
      # What one `Array.new` was given. +capacity+ is the most items the Array may hold, or nil.
      # +blocked_by+ is the background the Array's things were told to stop against (`blocked_by`
      # below), or nil.
      Given = Data.define(:capacity, :width, :fast, :blocked_by) do
        def initialize(capacity:, width:, fast:, blocked_by: nil) = super
      end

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

      # `blocked_by(background)` of an Array made with `capacity:` while a game's setup runs: its
      # things, where they are drawn as sprites, stop against the background's solid tiles, as a
      # pool's do (DSL::Pool#blocked_by). It is no method of Ruby's Array, so an Array that is not
      # one the game keeps, or any call outside a build, is the NoMethodError Ruby gives.
      module Blocking
        def blocked_by(background)
          table = Thread.current[TABLE]
          given = table&.[](self)
          unless given&.capacity
            raise NoMethodError.new("undefined method 'blocked_by' for an instance of Array", :blocked_by,
                                    receiver: self)
          end

          table[self] = given.with(blocked_by: background)
          self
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
    Array.prepend(ArraySettings::Blocking)
  end
end
