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
          # (IR::PlaceDrawing#stance_statements). Written out as statements, every product of that
          # loads its two numbers from main RAM, which has no data cache, so each load waits. Here
          # the numbers that stay the same are loaded once into registers and stay there.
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
            # Registers for the three arrows of a shape.
            ARROW_REGISTERS = %i[t0 t1 t2 t3 t4 t5 t6 t7 t8].freeze
            VECTOR_REGISTERS = %i[a0 a1 a2].freeze

            private

            # The body that stands in for the statements of the routine +name+, or nil.
            def turned_sums_of(name)
              @turned_sums ||= @program.walk.select { _1.kind == :draw_place }.map(&:place).uniq.to_h do |place|
                [PlaceDrawing.stance_routine_of(place), -> { emit_place_stance(place) }]
              end
              @turned_sums[name]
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
          end
        end
      end
    end
  end
end
