# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A method call per-frame code makes, run for real while building: a verb or a handle's method
    # (Builder, `DSL::Value`, a sprite), which is how IR is made, or a pure core method on known
    # inputs (CoreEffects). The method is the one the game wrote, so it is named by the Symbol the
    # tree holds, the way Ruby applies it.
    module Calls
      module_function

      # +receiver+'s method +name+, given +arguments+ and +keywords+.
      def apply(receiver, name, arguments, keywords)
        # The game's own call, named by the game: this is Ruby applying it.
        receiver.public_send(name, *arguments, **keywords)
      end

      # Is +object+ a builder or one of the handles the DSL hands a game, whose methods are verbs
      # called with IR handles for played values?
      def verb_receiver?(object) = object.is_a?(Builder) || object.class.name.to_s.start_with?("VBlank::DSL::")
    end
  end
end
