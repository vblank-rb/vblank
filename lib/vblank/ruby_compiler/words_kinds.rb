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
      # place is given after that would make the answer wrong, so the place refuses it
      # (WordsVariable#write).
      Words = Data.define(:handle, :strings, :source) do
        # The read is used: the Strings the place may hold are now fixed.
        def consume! = source.note_consumed
      end

      # A place that holds one of several known Strings: the number of the String, in a byte.
      class WordsVariable < Variable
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

        # Is +value+ a String the game keeps as one of several?
        def self.holds?(value) = value.instance_of?(String) || value.is_a?(Words)

        def initialize(builder, handle, site)
          super(builder, handle, :words, site: site)
          @strings = []
          @consumed = false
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
          raise Refused.not_built_yet(place, "A place that holds a String, then is given nil,") if value.nil?
          refuse_other_kind!(value, place) unless WordsVariable.holds?(value)

          known = value.is_a?(Words) ? value.strings : [value]
          if @consumed && known.any? { |each| !@strings.include?(each) }
            raise Refused.not_built_yet(place, "A String given to a place after the lines before it have used the place,")
          end

          known.each { |each| note_known(each) }
          value.consume! if value.is_a?(Words)
          @handle.store!(value.is_a?(Words) ? value.handle : @builder.words_number(value, place))
          self
        end

        def increase!(_amount) = raise(IR::InvariantError, "a String has no number to increase")
        def decrease!(_amount) = raise(IR::InvariantError, "a String has no number to decrease")
      end
    end
  end
end
