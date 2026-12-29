# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        class Lowering
          # The sums a turned shape is drawn with, written as the processor's own loops in place of
          # the statements the routine holds. Mixed into Lowering.
          #
          # Each drawing of a shape drawn with `facing:` moves the viewer into the shape's arrows
          # (IR::PlaceDrawing#stance_statements), and each drawing of a lit one then sets the light
          # of its sides (IR::ShapeLight). Written out as statements, every product of those loads
          # its two numbers from main RAM, which has no data cache, so each load waits. Here the
          # numbers that stay the same are loaded once into registers and stay there.
          #
          # Every product is the same as the statement's: MULT leaves all 64 bits of it, and the 32
          # that start sixteen bits up are kept (psx-spx, "CPU Multiply/Divide Opcodes"). The maths
          # chip can multiply a matrix by a vector in fewer cycles, but it takes 16-bit numbers and
          # rounds the sum of three products, not each one, so its answers differ in their lowest
          # bits (psx-spx, "GTE Coordinate Calculation Commands"). The processor keeps the sums
          # exact.
          #
          # The variables the statements would set are set here too, to what they would hold.
          # The routines are listed, with why, in IR::PlaceDrawing::OWN_WAYS.
          module PlaceTurning
            # Registers for the three arrows of a shape, or of the light's way.
            ARROW_REGISTERS = %i[t0 t1 t2 t3 t4 t5 t6 t7 t8].freeze
            VECTOR_REGISTERS = %i[a0 a1 a2].freeze

            private

            # The body that stands in for the statements of the routine +name+, or nil.
            def turned_sums_of(name)
              @turned_sums ||= @program.walk.select { _1.kind == :draw_place }.map(&:place).uniq.flat_map do |place|
                [[PlaceDrawing.stance_routine_of(place), -> { emit_place_stance(place) }],
                 ([PlaceDrawing.light_sides_routine_of(place), -> { emit_light_sides(place) }] if light_by_slots?(place))]
              end.compact.to_h
              @turned_sums[name]
            end

            # Is +place+ a turned copy lit by pointing its picture slots, in a list of whole
            # words from a table of halves?
            def light_by_slots?(place)
              slots = PlaceDrawing.name_of(place, :slots)
              table = @tables[PlaceDrawing.name_of(place, :light_table)]
              return false unless table && @lists.key?(slots) && !@lists.key?(PlaceDrawing.name_of(place, :point_lights))
              return false if @lists_dropped_from_front.include?(slots) || !light_steps_of(place)

              slot = slot_place(@lists.fetch(slots))
              @plan.table_keeping(table).first == 2 && slot.width == 4 && slot.scale == 1
            end

            # The steps of light the sides routine's statements set, or nil where they set none.
            def light_steps_of(place) = sides_routine_number(place, :light_steps)

            # The light of a side level with the way to the light: what the sides routine's
            # statements set, or the one of a game that gives no `sunlight`.
            def light_level_of(place) = sides_routine_number(place, :light_level) || ShapeLight::PLAIN_LIGHT.level

            # The number the sides routine of +place+ sets its variable +part+ to, or nil.
            def sides_routine_number(place, part)
              name = PlaceDrawing.name_of(place, part)
              routine = @funcs[PlaceDrawing.light_sides_routine_of(place)]
              routine&.children&.find { _1.kind == :set && _1.var == name }&.value&.value
            end

            # The viewer moved into the shape's arrows: its spot measured from the shape's along
            # each of them, then each of its own arrows.
            def emit_place_stance(place)
              part = ->(name) { PlaceDrawing.name_of(place, name) }
              arrows = ARROW_REGISTERS.each_slice(3).to_a
              PlaceDrawing::ARROWS.zip(arrows).each do |arrow, registers|
                PlaceDrawing::AXES.zip(registers).each do |axis, register|
                  emit_load_variable(part.call(:"stance_#{arrow}_#{axis}"), register)
                end
              end
              emit_spot_from_stance(part)
              emit_along_arrows(arrows, PlaceDrawing::AXES.map { part.call(:"viewer_#{_1}") })
              PlaceDrawing::ARROWS.each do |viewer_arrow|
                parts = PlaceDrawing::AXES.map { part.call(:"viewer_#{viewer_arrow}_#{_1}") }
                parts.zip(VECTOR_REGISTERS).each { |name, register| emit_load_variable(name, register) }
                emit_along_arrows(arrows, parts, held: PlaceDrawing::MEASURED_ARROW_VARS.map { part.call(_1) })
              end
            end

            # Where the viewer stands from the shape's spot, into the vector registers.
            def emit_spot_from_stance(part)
              PlaceDrawing::AXES.zip(VECTOR_REGISTERS, PlaceDrawing::VIEWER_FROM_STANCE_VARS).each do |axis, register, held|
                emit_load_variable(part.call(:"viewer_#{axis}"), register)
                emit_load_variable(part.call(:"stance_#{axis}"), :v1)
                @asm.subu(register, register, :v1)
                emit_store(part.call(held), register)
              end
            end

            # How far the vector reaches along each arrow, into the variables +into+, and into
            # +held+ too where given.
            def emit_along_arrows(arrows, into, held: nil)
              arrows.each_with_index do |arrow, k|
                # The arrow first: MULT is quicker the smaller its first number (psx-spx).
                emit_dot(arrow, VECTOR_REGISTERS)
                emit_store(held[k], :v0) if held
                emit_store(into[k], :v0)
              end
            end

            # The three products of +one+ and +two+ (three registers each) added, into v0. +one+
            # holds the smaller numbers, which MULT is quicker to begin with.
            def emit_dot(one, two)
              Runtime::Faces.emit_mul_fix(@asm, :v0, one[0], two[0], 16)
              (1..2).each do |k|
                Runtime::Faces.emit_mul_fix(@asm, :v1, one[k], two[k], 16)
                @asm.addu(:v0, :v0, :v1)
              end
            end

            # Each lit side's slot pointed at its color's picture at the side's step of light
            # (IR::ShapeLight#slot_statements), the light of a side worked by the maths chip.
            def emit_light_sides(place)
              table = PlaceDrawing.name_of(place, :light_table)
              list = @lists.fetch(PlaceDrawing.name_of(place, :slots))
              sides = @tables.fetch(table).values.length / ShapeLight::SLOT_ROW
              first = list.capacity - sides
              emit_light_numbers(place)
              emit_table_address(:a0, table)
              @asm.li(:a1, first_slot_at(list) + (first * 4))
              @asm.li(:a2, first)
              @asm.li(:a3, sides)
              emit_each_side
              emit_side_counts(place, sides)
            end

            # The light's way along the shape's arrows made the first row of the chip's light
            # matrix, the light of a side level with it the number MVMVA adds (psx-spx, "GTE
            # Coordinate Calculation Commands"), and the loop's numbers in t3 to t6. The matrix's
            # other rows hold whatever they held: only the first sum is read.
            def emit_light_numbers(place)
              right, up, ahead = %i[light_right light_up light_ahead].map { PlaceDrawing.name_of(place, _1) }
              emit_load_variable(right, :t0)
              emit_load_variable(up, :t1)
              emit_load_variable(ahead, :t2)
              @asm.andi(:t0, :t0, 0xFFFF)
              @asm.sll(:t1, :t1, 16)
              @asm.or(:t0, :t0, :t1)
              @asm.ctc2(:t0, :l11_12)
              @asm.ctc2(:t2, :l13_21)
              @asm.li(:t0, light_level_of(place))
              @asm.ctc2(:t0, :rbk)
              @asm.li(:t3, ShapeLight::FULL)
              @asm.li(:t4, ShapeLight::PLAIN_LIGHT.darkest)
              @asm.li(:t5, light_steps_of(place))
              emit_store(PlaceDrawing.name_of(place, :light_steps), :t5)
              emit_store(PlaceDrawing.name_of(place, :light_level), :t0) if sides_routine_number(place, :light_level)
              @asm.li(:t6, ShapeLight::FULL / 2)
            end

            def emit_table_address(register, table)
              return @asm.li(register, @rooms.address_of(table)) if @rooms.room_of(table)

              @asm.la(register, table_label(table))
            end

            # a0 the side's row, a1 its slot's address, a2 its slot's number, a3 the sides left.
            # A row is four halves, the first three the way the side looks, which the chip takes
            # as its vector as they lie.
            def emit_each_side
              top = fresh_label("light side")
              not_above = fresh_label("light not above")
              not_below = fresh_label("light not below")
              @asm.label(top)
              @asm.lwc2(:vxy0, 0, :a0)
              @asm.lwc2(:vz0, 4, :a0)
              @asm.lh(:s6, 6, :a0)
              @asm.addiu(:a0, :a0, ShapeLight::SLOT_ROW * 2)
              @asm.subu(:s6, :s6, :a2)
              @asm.gte(GTE.command_word(:mvmva, matrix: :light, translation: :background))
              @asm.mfc2(:v0, :mac1)
              @asm.addiu(:a3, :a3, -1)
              @asm.slt(:v1, :t3, :v0)
              @asm.beq(:v1, :zero, not_above)
              @asm.move(:v0, :t3)
              @asm.label(not_above)
              @asm.slt(:v1, :v0, :t4)
              @asm.beq(:v1, :zero, not_below)
              @asm.move(:v0, :t4)
              @asm.label(not_below)
              @asm.mult(:v0, :t5)
              @asm.mflo(:v0)
              @asm.addu(:v0, :v0, :t6)
              @asm.sra(:v0, :v0, 12)
              @asm.addu(:v0, :v0, :s6)
              @asm.sw(:v0, 0, :a1)
              @asm.addiu(:a1, :a1, 4)
              @asm.addiu(:a2, :a2, 1)
              @asm.bgtz(:a3, top)
            end

            # What the statements' loop leaves in its two variables: the last side, and its row.
            def emit_side_counts(place, sides)
              @asm.li(:v0, sides - 1)
              emit_store(PlaceDrawing.name_of(place, :light_index), :v0)
              @asm.li(:v0, (sides - 1) * ShapeLight::SLOT_ROW)
              emit_store(PlaceDrawing.name_of(place, :light_at), :v0)
            end
          end
        end
      end
    end
  end
end
