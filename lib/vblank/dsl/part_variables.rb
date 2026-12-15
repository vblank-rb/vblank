# frozen_string_literal: true

module VBlank
  module DSL
    # The game variables the build made for instance variables of a part or of the game block, by
    # the name each was given. A `var` line that names one of them is refused, since one name is one
    # variable. `rom.profile` lists them (Diagnostics::InstanceVariableNumbers).
    class PartVariables # :nodoc:
      # One game variable made for an instance variable: its name, the variable, and whose it is.
      Note = Data.define(:name, :label, :part) # :nodoc:

      Made = Data.define(:owner, :label) # :nodoc:
      private_constant :Made

      def initialize
        @made = {}
      end

      # The variable named +name+ is made for +owner+'s instance variable +label+.
      def note(name, owner, label) = @made[name] = Made.new(owner, label)

      # Every variable noted, in the order made.
      def notes
        @made.map { |name, made| Note.new(name: name, label: made.label, part: part_words(made.owner)) }
      end

      # A `var` or `save_var` line names +name+, which the build has already. One made for
      # an instance variable is that part's, and the line would share it with no word.
      def refuse_var_line!(name)
        made = @made[name]
        return unless made

        Refused.refuse_at_author_line!(
          "This `var` line makes the variable :#{name}. The game has a variable with that name " \
          "already: `#{made.label}` of #{part_words(made.owner)}. One name is one variable, so this line " \
          "changes `#{made.label}` too. To fix this, give this `var` a name of its own."
        )
      end

      private

      def part_words(owner) = owner.is_a?(Builder) ? "the game block" : owner.class.name || "a part"
    end
  end
end
