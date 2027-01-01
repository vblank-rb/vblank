# frozen_string_literal: true

module VBlank
  module RubyCompiler
    class StaleFields
      # What a field holds from the line where the console changes it. A Numeric, which holds no
      # part of the game, so a look through what setup holds passes over it.
      #
      # A line of the game that asks what kind of value it is gets the answer for the number Ruby
      # left. Every question about the number itself is refused, `+` too: a sum put back in the same
      # field is right where the console only adds, and the stand-in cannot tell that from the rest.
      class StandIn < Numeric
        # What a line of the game may ask, answered by the number Ruby left. The library asks the
        # same of any value, and gets the stand-in's own answer.
        ASKED_ABOUT_KIND = %i[is_a? kind_of? instance_of? class respond_to? frozen? equal?].freeze

        # What tells one object from another, which the library asks of any value.
        ASKED_OF_ANY = %i[__id__ __send__ object_id singleton_class nil? ! freeze instance_variables instance_variable_get
                          instance_variable_set instance_variable_defined? initialize].freeze

        def initialize(left, &refuse)
          super()
          @left = left
          @refuse = refuse
        end

        # Written out as text: a method made from a block cannot run in a Ractor other than the
        # first.
        (Integer.instance_methods | Float.instance_methods | Numeric.instance_methods).each do |name|
          next if ASKED_OF_ANY.include?(name) || ASKED_ABOUT_KIND.include?(name)

          # def +(*, **, &)
          #   @refuse.call
          # end
          class_eval("def #{name}(*, **, &)\n@refuse.call\nend\n", __FILE__, __LINE__)
        end

        def is_a?(kind) = game_line?(caller_locations(1, 1)) ? @left.is_a?(kind) : super
        def kind_of?(kind) = game_line?(caller_locations(1, 1)) ? @left.kind_of?(kind) : super
        def instance_of?(kind) = game_line?(caller_locations(1, 1)) ? @left.instance_of?(kind) : super
        def class = game_line?(caller_locations(1, 1)) ? @left.class : super
        # Marshal asks for `marshal_dump` from the game's own line, and must find the refusal below.
        def respond_to?(name, all = false) = name != :marshal_dump && game_line?(caller_locations(1, 1)) ? @left.respond_to?(name, all) : super
        def frozen? = game_line?(caller_locations(1, 1)) ? @left.frozen? : super
        # Which object it is says which number it is, so a line of the game is refused.
        def equal?(other) = game_line?(caller_locations(1, 1)) ? @refuse.call : super

        # Ruby's own error for this names a Proc, which a game never wrote.
        def marshal_dump = @refuse.call

        private

        def game_line?(frames) = VBlank::RubyCompiler.game_code_path?(frames.first.path)

        def method_missing(*) = @refuse.call
        def respond_to_missing?(*) = true
      end
      private_constant :StandIn
    end
  end
end
