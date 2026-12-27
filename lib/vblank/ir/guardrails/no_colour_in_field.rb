# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a name that is no colour, given to a field that a draw reads as a colour:
        #
        # > At <line>, a field gets <name>, which is not a colour. The line at <line> draws in that
        # > field. If it draws a thing that holds <name>, the game stops.
        #
        # A field can hold a name such as `:none` to say that a thing is not drawn. So the game is
        # built, and there is no warning where the draw is under a test of the game's own, such as
        # `unless thing.color == :none`. With no test, the name is most likely a mistake: use the
        # name of a colour.
        #
        #--
        # Reports from data rather than from the tree: PerFrameVerbs#colours_fields_cannot_draw,
        # found by StateFlow. Two Arrays of one Struct class keep their fields in one store, so a
        # name one gives is taken as one the other can hold, and a draw of the other is warned about
        # too.
        #++
        class NoColourInField
          NAME = :no_colour_in_field
          PLAIN_NAME = "a name that is no colour in a field a draw reads"
          TOPIC = :sprites

          # One warning: the +name+ written at +written+, drawn in by +verb+ at +drawn+.
          Note = Data.define(:name, :written, :verb, :drawn)

          def initialize(notes)
            @notes = notes
          end

          def detect(_program)
            @notes.map { |note| Finding.new(check: NAME, severity: :warning, message: message(note), node: :program) }
          end

          private

          def message(note)
            "At #{note.written}, a field gets `#{note.name.inspect}`, which is not a colour. The line at #{note.drawn} " \
              "draws in that field with `#{note.verb}`. If it draws a thing that holds `#{note.name.inspect}`, the game " \
              "stops. To fix this, use one of these colours: #{Graphics::Color::PRESETS.keys.map(&:inspect).join(', ')}. " \
              "Or test the field before you draw."
          end
        end
      end
    end
  end
end
