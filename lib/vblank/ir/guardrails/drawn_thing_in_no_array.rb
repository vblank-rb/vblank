# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a Struct `drawn_as` a picture that the game makes things of and does
        # not draw:
        #
        # > <file>:<line>: nothing of <Struct> is drawn. A thing of a Struct with `drawn_as` is drawn
        # > while an Array that the game loop uses holds it. To fix this, make an Array with
        # > `things = Array.new(capacity: 16)`. Add the thing with `things << <Struct>.new(...)` in
        # > place of this line, and use `things` in `game_loop`. In a scene class, the Array is
        # > `@things`.
        #
        # An Array the loop uses that begins with nil, a number or a plain Struct says that its
        # first item must be a thing, and a constant Array the loop only reads says to copy it.
        #
        # The code reads as if it puts something on the screen, and the screen stays as it was.
        #
        #--
        # Reports from data rather than from the tree: a thing no Array holds builds nothing.
        # PerFrameVerbs#undrawn_things lists them, each a RubyCompiler::UndrawnThing.
        #++
        class DrawnThingInNoArray
          NAME = :drawn_thing_in_no_array
          PLAIN_NAME = "a Struct drawn as sprites that no Array draws"
          TOPIC = :sprites

          # @param things [Array<RubyCompiler::UndrawnThing>]
          def initialize(things)
            @things = things
          end

          def detect(_program)
            @things.map do |thing|
              Finding.new(check: NAME, severity: :warning, message: message(thing), node: :program)
            end
          end

          private

          def message(thing)
            name = thing.kind.name || "Struct"
            case thing.why
            when :first_item then first_item_message(thing, name)
            when :constant then constant_message(thing, name)
            else alone_message(thing, name)
            end
          end

          def alone_message(thing, name)
            "#{thing.place}: nothing of #{name} is drawn. A thing of a Struct with `drawn_as` is drawn while an Array " \
              "that the game loop uses holds it. To fix this, make an Array with `things = Array.new(capacity: 16)`. " \
              "Add the thing with `things << #{name}.new(...)` in place of this line, and use `things` in `game_loop`. " \
              "In a scene class, the Array is `@things`."
          end

          def first_item_message(thing, name)
            article = name.match?(/\A[AEIOU]/) ? "an" : "a"
            "#{thing.place}: the #{name} things in the Array `#{thing.written}` are not drawn. The first item of " \
              "`#{thing.written}` is #{thing.first}, and an Array is drawn only where its first item is #{article} #{name}. " \
              "To fix this, keep only #{name} things in `#{thing.written}`, and keep the other values in an Array of " \
              "their own."
          end

          def constant_message(thing, name)
            "#{thing.place}: nothing of #{name} is drawn. The game loop reads it from the constant Array " \
              "`#{thing.written}`, and a constant Array draws nothing. To fix this, copy it in setup with " \
              "`things = #{thing.written}.map(&:dup)`, and use `things` in `game_loop`."
          end
        end
      end
    end
  end
end
