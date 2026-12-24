# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a handle's method or verb that reads a number can be given: a sprite's, a background's,
    # a light's or a status bar's, and `music_volume`.
    #
    # The console keeps those numbers whole. A fraction is floored where the number is only drawn
    # with. It is refused where the floor would build a game that does nothing: a step added to the
    # number (`move`, `turn`, `angle +=`), and a number the game reads back, since
    # `ship.angle = ship.angle + 0.5` would never turn the ship.
    module HandleNumbers
      # A write of a whole number that a fraction cannot be given to: +subject+, where the refusal
      # says whose write it is; +why+, what the console keeps; +fix+, the way to write it instead;
      # +written_too+, whether a fraction the game wrote is refused as one it works out is.
      WholeNumberWrite = Data.define(:subject, :why, :fix, :written_too) do
        # A step adds to the number and floors it, each pass: a step under 1 would never move, and
        # one of 1.5 would move by 1. So a fraction written in the game is refused too.
        def self.step(subject, why:, fix:) = Ractor.make_shareable(new(subject: subject, why: why, fix: fix, written_too: true))

        # A write that sets a number the game can read back. +kept+ names the number, +line+ is the
        # way to write it.
        def self.read_back(subject, why:, kept:, line:)
          fix = "To fix this, keep the #{kept} in a variable of your game and give it with `.to_i`, as in #{line}."
          Ractor.make_shareable(new(subject: subject, why: why, fix: fix, written_too: false))
        end
      end

      ON_SPRITE = " on a sprite"
      ON_BACKGROUND = " on a background"
      ON_LIGHT = " on a light"

      SPRITE_PLACE = "A sprite's place is a whole number of pixels."

      # `move` asks the walls about each step, so the fix keeps the part of a pixel and steps by
      # the whole pixels: a step as long as the way to a place the game keeps would jump a wall.
      SPRITE_PLACE_STEP = WholeNumberWrite.step(
        ON_SPRITE, why: SPRITE_PLACE,
        fix: "To fix this, keep the part of a pixel in a variable of your game: `rest += speed`, then " \
             "`hero.move rest.to_i, 0`, then `rest -= rest.to_i`.")
      SPRITE_PLACE_SET = WholeNumberWrite.step(
        ON_SPRITE, why: SPRITE_PLACE,
        fix: "To fix this, drop the fraction with `.to_i`, as in `hero.move_to across.to_i, down`.")
      SPRITE_ANGLE = WholeNumberWrite.read_back(
        ON_SPRITE, why: "A sprite's angle is a whole number of degrees.", kept: "angle",
        line: "`heading += spin` then `ship.angle = heading.to_i`")
      SPRITE_TURN = Ractor.make_shareable(SPRITE_ANGLE.with(written_too: true)) # The angle's, stepped
      BACKGROUND_ANGLE = WholeNumberWrite.read_back(
        ON_BACKGROUND, why: "A turned background's angle is a whole number of degrees.", kept: "angle",
        line: "`heading += spin` then `world.angle = heading.to_i`")
      BACKGROUND_SCROLL = WholeNumberWrite.step(
        ON_BACKGROUND, why: "A view's place is a whole number of pixels.",
        fix: "To fix this, keep the place in a variable of your game, add the fraction to it, and give " \
             "that to `scroll_to`, as in `across += speed` then `world.scroll_to across, down`.")
      BACKGROUND_MAP = WholeNumberWrite.read_back(
        ON_BACKGROUND, why: "A map's number is a whole number.", kept: "number",
        line: "`room += 0.5` then `world.show_map room.to_i`")
      LIGHT_MIDDLE = WholeNumberWrite.read_back(
        ON_LIGHT, why: "A light's middle is a whole number of pixels.", kept: "place",
        line: "`across += speed` then `light.move_to across.to_i, down`")
      LIGHT_RADIUS = WholeNumberWrite.read_back(
        ON_LIGHT, why: "A light's radius is a whole number of pixels.", kept: "radius",
        line: "`size += 0.5` then `light.radius = size.to_i`")
      LIGHT_DARK = WholeNumberWrite.read_back(
        ON_LIGHT, why: "A light's darkness is a whole number from 0 to 100.", kept: "darkness",
        line: "`shade += 0.5` then `light.dark = shade.to_i`")
      BAR_TOP = WholeNumberWrite.read_back(
        " on a status bar", why: "A status bar's top is a whole row of the screen.", kept: "row",
        line: "`row += speed` then `bar.move_to row.to_i`")
      MUSIC_LEVEL = WholeNumberWrite.read_back(
        "", why: "The music's volume is a whole number from 0 to 100.", kept: "volume",
        line: "`loud += 0.5` then `music_volume loud.to_i`")

      # The writes of each kind of handle, by the name of the method or of the assignment.
      HANDLE_WRITES = Ractor.make_shareable(
        { DSL::HardwareSprite => { move: SPRITE_PLACE_STEP, move_to: SPRITE_PLACE_SET, turn: SPRITE_TURN,
                                   :angle= => SPRITE_ANGLE, face_angle: SPRITE_ANGLE },
          DSL::Sprite => { move: SPRITE_PLACE_STEP, move_to: SPRITE_PLACE_SET },
          DSL::Background => { scroll_by: BACKGROUND_SCROLL, :angle= => BACKGROUND_ANGLE, rotate!: BACKGROUND_ANGLE,
                               show_map: BACKGROUND_MAP, show_map_now: BACKGROUND_MAP },
          DSL::Spotlight => { move_to: LIGHT_MIDDLE, :radius= => LIGHT_RADIUS, :dark= => LIGHT_DARK },
          DSL::StatusBar => { move_to: BAR_TOP } })

      # Where the numbers are in the arguments of those methods and of the others that read
      # numbers. A name or words held there cannot be read as one. `move`'s first argument is left
      # out, since it is a direction's name or a number.
      NUMBER_PLACES = Ractor.make_shareable(
        { move: [1], move_to: [0, 1], turn: [0], :angle= => [0], face_angle: [0], rotate!: [0],
          scroll_to: [0, 1], scroll_by: [0, 1], set_tile: [0, 1], music_volume: [0] })

      # The same for a handle's method called above the game's loop, by the line of the game at
      # +written_at+.
      def refuse_setup_handle_numbers!(written_at, receiver, name, arguments, keywords)
        @setup_call_line = Messages::AuthorSource.file_and_line(written_at)
        refuse_handle_numbers!(nil, receiver, name, arguments, keywords)
      ensure
        @setup_call_line = nil
      end

      private

      # Refuses what +receiver+'s method or verb +name+ cannot read as a whole number.
      def refuse_handle_numbers!(node, receiver, name, arguments, keywords)
        return unless numbers_read_by?(receiver, name)

        refuse_name_for_number!(node, name, [*arguments.values_at(*NUMBER_PLACES.fetch(name, [])), *keywords.values_at(:by)])
        refuse_fraction_write!(node, receiver, name, [*arguments, *keywords.values])
      end

      def numbers_read_by?(receiver, name)
        return name == :music_volume if receiver.equal?(@builder)

        HANDLE_WRITES.key?(receiver.class)
      end

      # Refuses a name or words among +given+, what +name+ reads as numbers: a place that holds
      # them beside a number, or one of them alone, as the walk of such a place hands it over.
      def refuse_name_for_number!(node, name, given)
        mixed = given.find { |each| mixed?(each) && (each.words? || each.symbol? || !each.fraction?) }
        refuse_two_kinds_for_verb!(node, name, mixed) if mixed

        other = given.find { |each| each.is_a?(Kinds::State) || each.is_a?(Kinds::Words) || each.is_a?(String) } or return
        other = other.is_a?(Kinds::State) ? "a name (a Symbol)" : "words"
        raise Refused.new("#{place(node)}: `#{name}` needs a number, and it is given #{other}. " \
                          "To fix this, give it a number, and keep the other value in a variable of its own.")
      end

      def whole_number_write(receiver, name)
        return (MUSIC_LEVEL if name == :music_volume) if receiver.equal?(@builder)

        HANDLE_WRITES[receiver.class]&.[](name)
      end

      # Refuses a fraction among +given+, the numbers the write +name+ of +receiver+ takes.
      # +written+ is what the game wrote, where that is not the name; +written_too+ refuses a
      # fraction written in the game where the write itself floors one.
      def refuse_fraction_write!(node, receiver, name, given, written: name, written_too: false)
        write = whole_number_write(receiver, name) or return
        any_float = written_too || write.written_too
        return unless given.any? { |number| works_out_fraction?(number) || (any_float && number.is_a?(Float)) }

        # The fraction is refused by design, so the words promise no later build of it.
        refusal = "#{place(node)}: `#{written}`#{write.subject} cannot take a number that holds a fraction."
        raise PickedNames::LineRefused.new([refusal, write.why, write.fix].join("\n"))
      end

      # Is +number+ one the game works out that holds a fraction, at this moment or another?
      def works_out_fraction?(number)
        return number.fraction? && !number.words? && !number.symbol? if mixed?(number)

        played?(number) && Kinds.of(number) == :fraction
      end
    end
  end
end
