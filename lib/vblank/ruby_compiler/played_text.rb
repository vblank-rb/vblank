# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The room of one played text: a list of character codes, a byte each, and the list's own length. It is made again
    # where the line that makes the text runs (MadeArrayRoom), so a text that per-frame code builds is a String of its own on
    # every pass, as Ruby's is.
    #
    # ### The room
    #
    # The build knows the most characters the text can hold: what its pieces can come to (a whole number is at most 11
    # characters, a sign and ten digits), and what a `<<` after it adds. So no push checks that the room is full, as an
    # Array's does where the build cannot count (ArrayGrowth). A line that would add to the text on rounds only the game
    # counts is refused (PlayedTexts#refuse_append_in_loop!), which is what keeps that count true.
    class TextRoom < MadeArrayRoom
      # Characters in the text at most so far.
      attr_reader :most

      TEXT_SETTINGS = ArraySettings::Given.new(capacity: nil, width: :byte, fast: nil).freeze

      def initialize(builder, record)
        @most = 0
        super(builder, record, kind: :number, sized: true)
      end

      # The room has room for +count+ more characters.
      def grow_by(count) = @most += count

      def capacity = [@most, 1].max

      def guessed? = false

      # A String is made again wherever its line runs, as Ruby's is, so there is nothing to warn of.
      def note_made_again = nil

      # The list of character codes, declared where the game starts.
      def list
        declare if @list.nil?
        @list
      end

      # +code+, a number, put at the end. Nothing checks the room: the build counted what the text can hold.
      def push(code, _place = nil, making: false) # rubocop:disable Lint/UnusedMethodArgument -- MadeArrayRoom#push's words
        declare if @list.nil?
        @added_to = true
        push_item(code)
      end

      # The room is known once the program is finished, whatever lines add to it (ArrayGrowth), so only the statements that set
      # it aside learn how much.
      def note_most_added(_most)
        @added_to = true
        @made.each { |made| made.set_operand(:capacity, capacity) }
      end

      def unneeded_full_stops = []
    end

    # What played text is: a String the game works out as it plays, kept as characters in a TextRoom. It is what `"HP #{hp}"`
    # gives where a number in it is the game's, and what `to_s`, `+`, `*`, `center`, `format` and `String#%` give from one.
    #
    # Ruby's String is what it answers as: a number is as many characters as its digits, and the words after it move with
    # it. The console draws it as a list of character codes (`draw_text` of a list).
    class PlayedText
      # +room+ is its TextRoom, and +depth+ how many loops the game runs are open where it was made.
      attr_reader :room, :depth

      # What it was made from: Strings and the numbers the game works out, in order, or nil where
      # it was made another way. A place given the text keeps these as a template
      # (Kinds::Template).
      attr_accessor :pieces

      def initialize(room, depth)
        @room = room
        @depth = depth
      end

      # How many characters it holds now, a number the game reads.
      def size = room.list.length

      # The most characters it can hold.
      def most = room.most

      def inspect = "played text"
    end
  end
end
