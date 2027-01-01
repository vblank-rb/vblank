# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # The variables that only ever hold a byte or two, though the game never declared them
        # narrow, so the Color's lowering keeps each in one byte or two (Lowering::KeptVariables).
        # The Color's processor works a byte at a time, and a four-byte variable read as a list's
        # index is four loads, a bounds check through general code and a whole number made of it;
        # most of a pool's own variables (where its walk is, the slot it took, its links) never hold
        # more than a byte, and a place on the screen or a step never more than two. Keeping one
        # narrow changes nothing the game computes: every write to it is proven to give a number
        # its bytes hold exactly, -128 to 127 or -32768 to 32767 (Backends::NumberRanges says how),
        # and a read copies its sign upward to make the whole number again
        # (KeptVariables#load_kept_variable).
        #
        # A sprite is placed by the runtime from a block naming where its numbers are kept
        # (Lowering::Picture#posed_sprite_block). The runtime reads a place as the low two bytes,
        # so one the proof puts in a byte is kept in two. It reads whether a sprite is on, the scene
        # it is in and its pose as whole numbers, or as many bytes of each as the proof allows:
        # +roles+ says how many for each, the same for every sprite (Runtime::KeptSprites). A role
        # whose every variable is proven in a byte reads one byte of each, and one proven in two
        # reads two, with a byte-proven variable kept in two to give them. A role with one variable
        # the proof cannot bound stays whole, as every variable of it. The ones the lowering names
        # (+also_whole+) are kept whole too.
        class NarrowVariables
          # How the runtime reads each number of a sprite's block that is not a place or its
          # colours: +:byte+ when every variable of the role is proven in a byte, +:half+ when in
          # two, +:whole+ otherwise. Each is one width for every sprite of the game.
          Roles = Data.define(:on, :scene, :pose) do
            # How many of the bytes after a number's lowest the runtime checks to find it is where
            # it must be: three for a whole number, one for two bytes, none for one. +role+ is :on, :scene or :pose.
            def upper_bytes(role)
              { whole: 3, half: 1, byte: 0 }.fetch(to_h.fetch(role))
            end
          end

          # A scene picked by a `call` or `case` on a variable has that variable named by a statement
          # of the program (Backends::NumberRanges), so its role stays :whole: the :byte and :half
          # reads of a scene serve a variable the game picks scenes with by its writes alone.
          #
          # +also_whole+ is variables the lowering writes or reads in four bytes itself, outside
          # any statement of +program+. +masked_lists+ is as NumberRanges takes it.
          def initialize(program, also_whole: [], masked_lists: [])
            objects = program.walk.select { |node| node.kind == :object }
            places = objects.flat_map { |object| sprite_places(object) }
            colours = objects.flat_map { |object| named_variables([object.recolor]) }
            ranges = NumberRanges.new(program, also_whole: also_whole + colours, masked_lists: masked_lists)
            in_a_byte = ranges.variables_within(NumberRanges::BYTE)
            in_two = ranges.variables_within(NumberRanges::HALF) - in_a_byte
            by_role = sprite_role_variables(objects)
            @roles = Roles.new(**by_role.to_h { |role, names| [role, role_width(names, in_a_byte, in_two)] })
            whole = by_role.select { |role, _| @roles.to_h.fetch(role) == :whole }.values.flatten
            kept_in_two = by_role.select { |role, _| @roles.to_h.fetch(role) == :half }.values.flatten
            @bytes = in_a_byte - places - kept_in_two - whole
            @halves = (in_two | (places & (in_a_byte | in_two)) | (kept_in_two & in_a_byte)) - whole
          end

          # The variables kept in a byte, and those kept in two, each in the order the program first
          # writes them.
          attr_reader :bytes, :halves

          # How the runtime reads the numbers of a sprite that are not its place (Roles).
          attr_reader :roles

          private

          # The variables each role of a sprite's block is named by: whether it is on, the variable
          # picking a scene's sprites (Picture#showing_parts), and the pose.
          def sprite_role_variables(objects)
            found = { on: [], scene: [], pose: [] }
            objects.each do |object|
              on, scene = sprite_on_and_scene(object)
              found[:on] << on
              found[:scene] << scene
              found[:pose] << object.pose
            end
            found.transform_values { |numbers| named_variables(numbers).uniq }
          end

          def sprite_on_and_scene(object)
            active = object.active
            on, scene = active, nil
            if active.is_a?(Node) && active.kind == :binop && active.op == :*
              on = active.lhs
              scene = active.rhs.lhs if active.rhs.is_a?(Node) && active.rhs.kind == :binop && active.rhs.op == :==
            end
            [on, scene]
          end

          # Whole where one variable is not proven narrow, and as wide as the widest of them where
          # each is.
          def role_width(names, bytes, halves)
            return :byte if names.all? { |name| bytes.include?(name) }

            names.all? { |name| bytes.include?(name) || halves.include?(name) } ? :half : :whole
          end

          def named_variables(numbers)
            numbers.filter_map { |number| number.name if number.is_a?(Node) && number.kind == :var_ref }
          end

          # The variables a sprite's place is read from, as the low two bytes of each (Picture
          # #posed_sprite_block): kept in two bytes or four, never one.
          def sprite_places(object)
            named_variables([object.x, object.y])
          end
        end
      end
    end
  end
end
