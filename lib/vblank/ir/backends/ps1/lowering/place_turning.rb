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
          # A lit shaped place's faces are coloured again where its points' light has changed
          # (Runtime::PlaceLoop, rt_place_relight). A line finds that by comparing a word a point,
          # which every line of the place pays, changed or not. Where the game adds no light to
          # the points, the sides routine alone writes them and it runs only when the way to the
          # light has changed, so it counts its runs and a line compares that one word.
          #
          # The variables the statements would set are set here too, to what they would hold.
          # The routines are listed, with why, in IR::PlaceDrawing::OWN_WAYS.
          module PlaceTurning
            # Registers for the three arrows of a shape, or of the light's way.
            ARROW_REGISTERS = %i[t0 t1 t2 t3 t4 t5 t6 t7 t8].freeze
            VECTOR_REGISTERS = %i[a0 a1 a2].freeze

            # Is there a line whose colours are written again by a count of its light's changes
            # (#light_changes_counted?) rather than by comparing the light?
            def loop_counts_light_changes? = place_faces.lines.any? { |line| line.lit && light_changes_counted?(line.place) }

            private

            # Does the sides routine of +place+ count its runs: it lights the points on the maths
            # chip, runs only when the light changes (the game adds none, and no timer's handler
            # draws the place), nothing else writes them, and every line the loop draws lit reads
            # them, rather than a run's copy?
            def light_changes_counted?(place)
              (@light_changes_counted ||= {}).fetch(place) do
                lines = place_faces.lines.select { _1.place == place && _1.lit && place_faces.takes?(_1) }
                lights = PlaceDrawing.name_of(place, :point_lights)
                @light_changes_counted[place] = !lines.empty? && lines.all? { _1.point_lights&.to_sym == lights.to_sym } &&
                                                light_by_points?(place) && !game_adds_light?(place) &&
                                                !sides_run_by_handler?(place) && written_by_sides_alone?(place, lights)
              end
            end

            # Does the game add light of its own to the points of +place+'s declared place?
            def game_adds_light?(place) = list_written?(light_point_lists(place).last)

            def sides_run_by_handler?(place)
              handlers = @tick_handlers.values
              Reach.routines_called_from(@program, handlers).include?(PlaceDrawing.light_sides_routine_of(place))
            end

            def written_by_sides_alone?(place, lights)
              sides = {}.compare_by_identity
              @funcs.fetch(PlaceDrawing.light_sides_routine_of(place)).walk { sides[_1] = true }
              others = @program.walk.reject { |node| node.kind == :list_new || sides.key?(node) }
              !Accesses.names(*others.map(&:own_lists_written)).include?(lights.to_sym)
            end

            # Where the runs of +place+'s sides routine are counted: a word that starts at nought,
            # as the light and the colours of the records do.
            def light_changes(place)
              (@light_changes ||= {})[place] ||= @memory.reserve("the changes to the light of #{place}", 4)
            end

            # The body that stands in for the statements of the routine +name+, or nil.
            def turned_sums_of(name)
              @turned_sums ||= @program.walk.select { _1.kind == :draw_place }.map(&:place).uniq.flat_map do |place|
                [[PlaceDrawing.stance_routine_of(place), -> { emit_place_stance(place) }],
                 light_sides_way(place)]
              end.compact.to_h
              @turned_sums[name]
            end

            # The routine that lights the sides of +place+ and the body that stands in for its
            # statements, or nil where the statements are kept.
            def light_sides_way(place)
              body = if light_by_slots?(place) then -> { emit_light_sides(place) }
                     elsif light_by_points?(place) then -> { emit_light_points(place) }
                     end
              [PlaceDrawing.light_sides_routine_of(place), body] if body
            end

            # Is +place+ a turned copy lit by writing light on its points, in lists of whole words,
            # as long as they were made, from a table of ways in halves and one of points in words?
            def light_by_points?(place)
              ways, table = %i[light_ways light_table].map { @tables[PlaceDrawing.name_of(place, _1)] }
              lists = light_point_lists(place)
              return false unless ways && table && lists.all? { whole_words_as_made?(_1) }

              @plan.table_keeping(ways).first == 2 && @plan.table_keeping(table).first == 4
            end

            # The lists a lit copy's points are lit with: the level of each way, the copy's light
            # for each point, and the light the game adds to each point of the place.
            def light_point_lists(place)
              declared = place.to_s.delete_suffix(Messages::MadeNames::SPLIT_PLACE_END)
              [PlaceDrawing.name_of(place, :light_levels), PlaceDrawing.name_of(place, :point_lights),
               PlaceDrawing.name_of(declared, :point_lights)]
            end

            # Is +name+ a list of words one after another, always as long as it was made?
            def whole_words_as_made?(name)
              list = @lists[name]
              return false unless list && @lists_of_fixed_length.include?(name) && !@lists_dropped_from_front.include?(name)

              slot = slot_place(list)
              slot.width == 4 && slot.stride == 4 && slot.scale == 1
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

            # Each point's light written from the light of the way its side looks
            # (IR::ShapeLight#point_statements), the ways lit by the maths chip three at a time:
            # they are the three rows of its light matrix, the way to the light the vector it
            # multiplies, and the light of a side level with it the background colour, which is
            # added before the sum is shifted (psx-spx, "GTE Coordinate Calculation Commands",
            # MVMVA). So each answer is the statements' to the bit.
            def emit_light_points(place)
              part = ->(name) { PlaceDrawing.name_of(place, name) }
              ways = @tables.fetch(part.call(:light_ways)).values.length / ShapeLight::WAY_ROW
              points = @tables.fetch(part.call(:light_table)).values.length / ShapeLight::POINT_ROW
              emit_ways_lit(place, ways)
              emit_points_lit(place, points)
              emit_change_counted(light_changes(place)) if light_changes_counted?(place)
              @asm.li(:v0, points - 1)
              emit_store(part.call(:light_index), :v0)
              @asm.li(:v0, (points - 1) * ShapeLight::POINT_ROW)
              emit_store(part.call(:light_at), :v0)
            end

            # The registers three ways are loaded into, as their nine halves lie.
            WAY_HALF_REGISTERS = %i[t0 t1 t2 t3 t4 t7 t8 t9 s0].freeze

            # The light of each of +ways+ ways into the levels list: the sum held to the least
            # and most a side gets, as a corner holds it, sixteen times that and no more than
            # the lightest.
            def emit_ways_lit(place, ways)
              level, least, most = ShapeLight.point_level_numbers(@funcs.fetch(PlaceDrawing.light_sides_routine_of(place)).children)
              brightest = [most * 16, Nodes::FillFace::LIGHTEST].min
              darkest = (least * 16).clamp(0, brightest)
              emit_way_to_light(place)
              %i[rbk gbk bbk].each do |register|
                @asm.li(:t0, level)
                @asm.ctc2(:t0, register)
              end
              emit_table_address(:a0, PlaceDrawing.name_of(place, :light_ways))
              @asm.li(:a1, first_slot_at(@lists.fetch(PlaceDrawing.name_of(place, :light_levels))))
              @asm.li(:t5, darkest)
              @asm.li(:t6, brightest)
              emit_each_three_ways(ways / 3) if ways >= 3
              emit_three_ways(ways % 3) unless (ways % 3).zero?
            end

            # The way to the light along the shape's arrows made the chip's vector V0.
            def emit_way_to_light(place)
              right, up, ahead = %i[light_right light_up light_ahead].map { PlaceDrawing.name_of(place, _1) }
              emit_load_variable(right, :t0)
              emit_load_variable(up, :t1)
              emit_load_variable(ahead, :t2)
              @asm.andi(:t0, :t0, 0xFFFF)
              @asm.sll(:t1, :t1, 16)
              @asm.or(:t0, :t0, :t1)
              @asm.mtc2(:t0, :vxy0)
              @asm.mtc2(:t2, :vz0)
            end

            def emit_each_three_ways(threes)
              top = fresh_label("light ways")
              @asm.li(:a2, threes)
              @asm.label(top)
              emit_three_ways(3)
              @asm.addiu(:a2, :a2, -1)
              @asm.bgtz(:a2, top)
            end

            # The light of the three ways at a0, or of the first +count+ of them where the table
            # ends among the three, into the levels at a1. Each is moved past.
            def emit_three_ways(count)
              halves = WAY_HALF_REGISTERS.each_with_index.map { |register, i| i < count * 3 ? register : :zero }
              halves.each_with_index { |register, i| @asm.lhu(register, i * 2, :a0) unless register == :zero }
              emit_light_matrix(halves)
              @asm.addiu(:a0, :a0, count * ShapeLight::WAY_ROW * 2)
              @asm.nop
              @asm.gte(GTE.command_word(:mvmva, matrix: :light, translation: :background))
              %i[v0 v1 s1].first(count).zip(%i[mac1 mac2 mac3]).each { |register, mac| @asm.mfc2(register, mac) }
              %i[v0 v1 s1].first(count).each_with_index { |register, i| emit_corner_level(register, i * 4) }
              @asm.addiu(:a1, :a1, count * 4)
            end

            # The nine halves in +halves+ made the light matrix, two to a register and the last
            # alone.
            def emit_light_matrix(halves)
              halves.first(8).each_slice(2).zip(%i[l11_12 l13_21 l22_23 l31_32]).each do |(low, high), register|
                @asm.sll(:s2, high, 16)
                @asm.or(:s2, :s2, low)
                @asm.ctc2(:s2, register)
              end
              @asm.ctc2(halves.last, :l33)
            end

            # A way's sum in +register+ made the light a corner holds, between t5 and t6, and put
            # +offset+ bytes past a1.
            def emit_corner_level(register, offset)
              not_below = fresh_label("light level not below")
              not_above = fresh_label("light level not above")
              @asm.sll(register, register, 4)
              @asm.slt(:s2, register, :t5)
              @asm.beq(:s2, :zero, not_below)
              @asm.move(register, :t5)
              @asm.label(not_below)
              @asm.slt(:s2, :t6, register)
              @asm.beq(:s2, :zero, not_above)
              @asm.move(register, :t6)
              @asm.label(not_above)
              @asm.sw(register, offset, :a1)
            end

            # Each of +points+ points given the light of its side's way less the light its faces
            # hold, and the light the game adds to the point it was made from; a point of no
            # shape's lit side only the last. Where the game adds none, the last is nought.
            def emit_points_lit(place, points)
              levels, lights, added = light_point_lists(place).map { first_slot_at(@lists.fetch(_1)) }
              table = PlaceDrawing.name_of(place, :light_table)
              emit_table_address(:a0, table)
              @asm.li(:a1, lights)
              @asm.li(:a3, levels)
              @asm.li(:t9, points)
              adds = game_adds_light?(place)
              @asm.li(:a2, added) if adds
              unlit = @tables.fetch(table).values.each_slice(ShapeLight::POINT_ROW).any? { |way, _, _| way.negative? }
              emit_each_point(added: adds, unlit: unlit)
            end

            # a0 the point's row (its way, the point it was made from, the light its faces hold),
            # a1 its light's slot, a2 the game's lights where it adds any (+added+), a3 the ways'
            # levels, t9 the points left. +unlit+ is whether a point is of no shape's lit side.
            def emit_each_point(added:, unlit:)
              top = fresh_label("light point")
              not_lit = fresh_label("light point unlit")
              @asm.label(top)
              @asm.lw(:t0, 0, :a0)
              @asm.lw(:t2, 8, :a0)
              added ? emit_game_light : @asm.move(:t1, :zero)
              @asm.bltz(:t0, not_lit) if unlit
              @asm.sll(:t0, :t0, 2)
              @asm.addu(:t0, :t0, :a3)
              @asm.lw(:t0, 0, :t0)
              @asm.addiu(:a0, :a0, ShapeLight::POINT_ROW * 4) # in the load's wait
              @asm.subu(:t0, :t0, :t2)
              @asm.addu(:t1, :t1, :t0)
              if unlit
                @asm.b("#{not_lit} lit")
                @asm.label(not_lit)
                @asm.addiu(:a0, :a0, ShapeLight::POINT_ROW * 4)
                @asm.label("#{not_lit} lit")
              end
              @asm.sw(:t1, 0, :a1)
              @asm.addiu(:t9, :t9, -1)
              @asm.bgtz(:t9, top) { @asm.addiu(:a1, :a1, 4) }
            end

            # t1 = the light the game adds to the point the one at a0 was made from.
            def emit_game_light
              @asm.lw(:t1, 4, :a0)
              @asm.nop
              @asm.sll(:t1, :t1, 2)
              @asm.addu(:t1, :t1, :a2)
              @asm.lw(:t1, 0, :t1)
            end

            def emit_change_counted(count)
              @asm.li(:v0, count)
              @asm.lw(:v1, 0, :v0)
              @asm.nop
              @asm.addiu(:v1, :v1, 1)
              @asm.sw(:v1, 0, :v0)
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
