# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # +text+, a class's name, in snake case: `FieldSelect` is `field_select`, and `NPCBall` is `npc_ball`.
    def self.snake_case(text) = text.gsub(/([a-z\d])([A-Z])/, '\1_\2').gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').downcase
  end
end
