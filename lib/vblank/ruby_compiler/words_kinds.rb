# frozen_string_literal: true

module VBlank
  module RubyCompiler
    module Kinds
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
      # (WordsVariable#write).
      Words = Data.define(:handle, :strings, :source) do
        # The read is used: the Strings the place may hold are now fixed.
        def consume! = source.note_consumed
      end

      # A place that holds one of several known Strings: the number of the String, in a byte.
      class WordsVariable < Variable
        # The most Strings one place holds: more is a String made from itself, over and over.
        MOST_STRINGS = 64

        # A local of the pass, or a test's answer, given +value+, a String or Words.
        def self.made(builder, name, value, place, site)
          name = builder.compiled_places.name_beside_setup(name)
          handle = builder.var(builder.reserve_free_variable_name(name), 0, width: :byte)
          builder.note_variable_with_no_var_line(handle.name)
          builder.note_pass_local(handle.name)
          new(builder, handle, site).tap(&:note_set_each_pass).tap { |made| made.write(value, place) }
        end

        # A place setup left holding +start+, a String, from power-on.
        def self.started(builder, name, start, place, site)
          number = builder.words_number(start, place)
          handle = builder.var(builder.reserve_free_variable_name(name), number, width: :byte)
          builder.note_variable_with_no_var_line(handle.name)
          new(builder, handle, site).tap { |made| made.note_known(start) }
        end

        # A place that holds nil at power-on or where it is made, and Strings after: nil is one more
        # entry of the table, as a String is.
        def self.holding_nil(builder, name, site, counted:)
          name = builder.reserve_free_variable_name(builder.compiled_places.name_beside_setup(name))
          handle = builder.var(name, builder.words_number(nil, nil), width: :byte)
          builder.note_variable_with_no_var_line(handle.name)
          builder.note_pass_local(handle.name) unless counted
          new(builder, handle, site).tap { |made| made.note_known(nil) }.tap { |made| made.note_set_each_pass unless counted }
        end

        # Is +value+ a String the game keeps as one of several?
        def self.holds?(value) = value.instance_of?(String) || value.is_a?(Words)

        def initialize(builder, handle, site)
          super(builder, handle, :words, site: site)
          @strings = site ? builder.words_at(site) : []
          @consumed = false
          @being_read = 0
        end

        def read
          Words.new(handle: @handle, strings: @strings.dup.freeze, source: self)
        end

        def note_consumed
          @consumed = true
        end

        def note_known(words)
          @strings << words unless @strings.include?(words)
        end

        def write(value, place)
          refuse_other_kind!(value, place) unless value.nil? || WordsVariable.holds?(value)

          known = value.is_a?(Words) ? value.strings : [value]
          known.each { |each| note_given(each, place) }
          value.consume! if value.is_a?(Words)
          @handle.store!(value.is_a?(Words) ? value.handle : @builder.words_number(value, place))
          self
        end

        # +words+ may be held from here on. One a line has already used the place for makes the game
        # built again from the start knowing it, so each read of the place walks it. A place with
        # no site to be known by cannot be built again, so a read already made refuses it.
        private def note_given(words, place)
          return if @strings.include?(words)

          WordsVariable.refuse_unending!(place) if @being_read.positive? || @strings.size >= MOST_STRINGS
          if @consumed && @site
            @builder.note_words(@site, words)
          elsif @consumed
            raise Refused.not_built_yet(place, "A String given to a place after a line has used the place,")
          end
          @strings << words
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
          @being_read += 1
          yield
        ensure
          @being_read -= 1
        end

        def increase!(_amount) = raise(IR::InvariantError, "a String has no number to increase")
        def decrease!(_amount) = raise(IR::InvariantError, "a String has no number to decrease")
      end
    end
  end
end
