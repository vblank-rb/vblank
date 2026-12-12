# frozen_string_literal: true

module VBlank
  module RubyCompiler
    module Kinds
      # One of the Strings of the table that is words with numbers the game works out in them
      # (`"HP #{hp}"`): +parts+ are Strings, and the number of a slot (an Integer) where a number
      # goes. The place that holds it keeps the numbers in slots beside the String's number, a
      # whole number each, as they were where the text was made.
      Template = Data.define(:parts) do
        def slot_count = parts.count { |part| part.is_a?(Integer) }
      end

      # A String the game picks as it plays from Strings it knows when it is built: a place read
      # that was given `"WIN"` on one line and `"LOSE"` on another.
      #
      # ### What the console keeps
      #
      # One small number, an index into the table of Strings the build found, one numbering for the
      # whole game (PerFrameVerbs#words_number). A read that needs the text (`draw_text`, `size`)
      # is a case over the Strings the place may hold, each on its own side of a branch on the
      # number (WordsCalls); `==` with a String is one test of the number.
      #
      # +strings+ are the Strings the place may hold at the moment it is read, and +source+ the
      # place. Once a call or a test has been worked out from the read (#consume!), a String the
      # place is given after that makes the game be built again, knowing it from the start
      # (WordsVariable#write). +slots+ are the variables that hold the numbers of each Template
      # among the strings.
      Words = Data.define(:handle, :strings, :source, :slots) do
        def initialize(handle:, strings:, source:, slots: [].freeze) = super

        # The read is used: the Strings the place may hold are now fixed.
        def consume! = source.note_consumed

        # Was this String worked out from a read of +place+ (a call on it, or an answer built from
        # such an answer)? Only a String made by a call has the answer of one in its source.
        def made_from?(place) = source.is_a?(WordsVariable) && source.derived_from?(place)
      end

      # A place that holds one of several known Strings: the number of the String, in a byte.
      class WordsVariable < Variable
        # A local of the pass, or a test's answer, given +value+, a String or Words.
        def self.made(builder, name, value, place, site)
          name = builder.compiled_places.name_beside_setup(name)
          handle = builder.var(builder.reserve_free_variable_name(name), 0, width: builder.words_width)
          builder.note_variable_with_no_var_line(handle.name)
          builder.note_pass_local(handle.name)
          new(builder, handle, site).tap(&:note_set_each_pass).tap { |made| made.write(value, place) }
        end

        # A place setup left holding +start+, a String, from power-on.
        def self.started(builder, name, start, place, site)
          number = builder.words_number(start, place)
          handle = builder.var(builder.reserve_free_variable_name(name), number, width: builder.words_width)
          builder.note_variable_with_no_var_line(handle.name)
          new(builder, handle, site).tap { |made| made.note_known(start) }
        end

        # A place that holds nil at power-on or where it is made, and Strings after: nil is one more
        # entry of the table, as a String is.
        def self.holding_nil(builder, name, site, counted:)
          name = builder.reserve_free_variable_name(builder.compiled_places.name_beside_setup(name))
          handle = builder.var(name, builder.words_number(nil, nil), width: builder.words_width)
          builder.note_variable_with_no_var_line(handle.name)
          builder.note_pass_local(handle.name) unless counted
          new(builder, handle, site).tap { |made| made.note_known(nil) }.tap { |made| made.note_set_each_pass unless counted }
        end

        # What a place with no site of its own is known by from one build of the game to the next:
        # the file and line that makes it, so a String given to it after a read is named in a later
        # build (Places::WordsPlace).
        def self.site_of_line(place) = [:written_at, place.to_s].freeze

        # Is +value+ a String the game keeps as one of several?
        def self.holds?(value) = value.instance_of?(String) || value.is_a?(Words)

        # Is +value+ words with numbers the game works out in them, made from known pieces, which a
        # place keeps as a Template?
        def self.template_text?(value) = value.is_a?(PlayedText) && !value.pieces.nil?

        # Can a place that holds Strings be given +value+: a String, a picked one, or such text?
        def self.given?(value) = holds?(value) || template_text?(value)

        def initialize(builder, handle, site)
          super(builder, handle, :words, site: site)
          @strings = site ? builder.words_at(site) : []
          @consumed = false
          @being_read = 0
          @derived_from = []
          @slots = []
          make_slots(@strings.grep(Template).map(&:slot_count).max || 0)
        end

        # The variables beside the place that hold the numbers of its Templates, made as far as
        # +count+ of them.
        private def make_slots(count)
          (@slots.size...count).each do |at|
            made = @builder.var(@builder.reserve_free_variable_name(:"#{@handle.name}_slot#{at}"), 0)
            @builder.note_variable_with_no_var_line(made.name)
            @builder.note_pass_local(made.name) if @set_each_pass
            @builder.note_set_each_pass(made.name) if @set_each_pass
            @slots << made
          end
        end

        def note_set_each_pass
          super
          @slots.each do |slot|
            @builder.note_pass_local(slot.name)
            @builder.note_set_each_pass(slot.name)
          end
        end

        # The Strings the place may hold now.
        def held = @strings

        # The places a call read to work out the String this place holds: this place is an answer.
        attr_reader :derived_from

        # Was this place's String worked out from a read of +place+, or of an answer built from it?
        def derived_from?(place) = @derived_from.include?(place)

        # This place is the answer of a call on a read of +place+.
        def note_derived_from(place)
          @derived_from |= [place, *(place.derived_from if place.is_a?(WordsVariable))]
        end

        def read
          Words.new(handle: @handle, strings: @strings.dup.freeze, source: self, slots: @slots.dup.freeze)
        end

        def note_consumed
          @consumed = true
        end

        def note_known(words)
          @strings << words unless @strings.include?(words)
        end

        def write(value, place)
          return become_mixed_with_words!(value, place) if @site && !value.nil? && !WordsVariable.holds?(value) && Variable.mixable?(value)

          refuse_other_kind!(value, place) unless value.nil? || WordsVariable.given?(value)
          return write_template(value, place) if WordsVariable.template_text?(value)

          WordsVariable.refuse_growth_from_itself!(place, value, self, @strings) unless written_in_order_this_pass?
          note_derived_from(value.source) if value.is_a?(Words) && value.source.is_a?(WordsVariable) && !value.source.equal?(self)
          known = value.is_a?(Words) ? value.strings : [value]
          known.each { |each| note_given(each, place) }
          value.consume! if value.is_a?(Words)
          copy_slots(value) if value.is_a?(Words)
          @handle.store!(value.is_a?(Words) ? value.handle : @builder.words_number(value, place))
          self
        end

        # The numbers of the Templates of +words+ go into the slots of this place.
        private def copy_slots(words)
          make_slots(words.slots.size)
          words.slots.each_with_index { |slot, at| @slots[at].store!(slot) unless slot.name == @slots[at].name }
        end

        # Words with numbers in them, made from +text+'s pieces: the Template is one more String
        # of the table, and each number goes into a slot beside the String's number.
        private def write_template(text, place)
          numbers = []
          parts = text.pieces.map do |piece|
            next piece if piece.is_a?(String)
            raise Refused.not_built_yet(place, "A String that holds text the game works out in a place it is kept in,") unless piece.is_a?(DSL::Value)

            numbers << piece
            numbers.size - 1
          end
          template = Template.new(parts: parts.freeze)
          make_slots(numbers.size)
          numbers.each_with_index { |number, at| @slots[at].store!(number) }
          note_given(template, place)
          @handle.store!(@builder.words_number(template, place))
          self
        end

        # The place that holds Strings is given true or false or a whole number: it keeps the
        # number and a byte beside it from the next build on (Variable#become_mixed_words!), and
        # this build, which is built again, goes on as if nothing was written. A place already
        # known to mix is made as one, so one that reaches here then holds nil too: refused.
        private def become_mixed_with_words!(_value, place)
          if @builder.mixed_words?(@site)
            raise Refused.not_built_yet(place, "A place that holds a String or nil, then is given true or false or a whole number,")
          end

          @builder.note_mixed_words(@site)
          self
        end

        # +words+ may be held from here on. One a line has already used the place for makes the game
        # built again from the start knowing it, so each read of the place walks it.
        private def note_given(words, place)
          return if @strings.include?(words)

          WordsVariable.refuse_unending!(place) if @being_read.positive?
          @builder.note_words(@site, words) if @consumed && !written_in_order_this_pass?
          @strings << words
        end

        # Does a read before this write see only what was written before it? So it does in a local
        # made again on each pass, outside a loop the game runs: its Strings in the order of the
        # lines, so a String given after a read never reaches the read.
        private def written_in_order_this_pass?
          @set_each_pass && !@builder.walking_body&.in_played_loop?
        end

        # The place +source+ is given +value+. A String worked out from a read of that place that
        # is longer than any it holds (`label += "b"`, `label = "b" + label`) is a longer one each
        # pass, for as long as the game plays. A String that is not longer (`label.upcase`) comes
        # from Strings of a size the place already holds, so there are only so many.
        def self.refuse_growth_from_itself!(place, value, source, held)
          return unless value.is_a?(Words) && value.made_from?(source)

          longest = held.compact.map(&:size).max || 0
          refuse_unending!(place) if value.strings.compact.any? { |words| words.size > longest }
        end

        # The place is given a String made from what it holds: a longer one each pass.
        def self.refuse_unending!(place)
          raise Refused.at(place, "A String that grows as the game plays",
                           why: "The game keeps one of the Strings written in the code, and a String made " \
                                "from itself is a new one each time.",
                           fix: "To fix this, keep a number and pick the String with it, like `n += 1`, " \
                                "then `draw_text \"b\" * n`.")
        end

        # Runs the block, which works out a call from a read of the place: a String the place is
        # given in it is made from itself.
        def while_read
          reading = [self, *@derived_from.grep(WordsVariable)]
          reading.each { |place| place.change_being_read(1) }
          yield
        ensure
          reading.each { |place| place.change_being_read(-1) }
        end

        # Counts a call being worked out from this place, or from a place that is a copy of it.
        # Public for #while_read, which asks it of the places a read is a copy of.
        def change_being_read(by) = @being_read += by

        def increase!(_amount) = raise(IR::InvariantError, "a String has no number to increase")
        def decrease!(_amount) = raise(IR::InvariantError, "a String has no number to decrease")
      end
    end
  end
end
