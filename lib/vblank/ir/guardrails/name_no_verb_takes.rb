# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a name that a verb does not take, which the game can give it as it
        # plays:
        #
        # > At <line>, `beep` can be given `:boop`, which is no sound. If it is, the game stops.
        #
        # A game can hold a name such as `:none` to say that nothing sounds. So the game is built,
        # and there is no warning where a test of the game's own keeps the name from the line, as
        # `beep(tone) unless tone == :none` does.
        #
        #--
        # Reports from data rather than from the tree: PickedNames#names_verbs_cannot_take.
        #++
        class NameNoVerbTakes
          NAME = :name_no_verb_takes
          PLAIN_NAME = "a name that a verb does not take"
          TOPIC = :data

          # One warning: +verb+ at +line+ can be given +name+ (nil too), which it does not take.
          # A sound verb says what kind of thing it takes (+noun+) and lists them (+taken+). Any
          # other verb gives its own words for the line with the name written out (+why+).
          Note = Data.define(:name, :noun, :verb, :line, :taken, :why)

          def initialize(notes)
            @notes = notes
          end

          def detect(_program)
            @notes.map { |note| Finding.new(check: NAME, severity: :warning, message: message(note), node: :program) }
          end

          private

          def message(note)
            name = note.name.nil? ? "nil" : "`#{note.name.inspect}`"
            said = "At #{note.line}, `#{note.verb}` can be given #{name}, which "
            if note.noun
              return "#{said}is no #{note.noun}. If it is, the game stops. To fix this, use one of these: #{note.taken}. " \
                     "Or test for #{name} before this line."
            end

            "#{said}it does not take. If it is, the game stops. To fix this, test for #{name} before this line. " \
              "With #{name} written out: #{note.why}"
          end
        end
      end
    end
  end
end
