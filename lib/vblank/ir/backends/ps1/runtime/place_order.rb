# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # A run's shapes put in the order they are drawn in, as IR::PlaceRun#order_statements
          # puts them, written for the processor: the same steps, the same numbers (wrapped to 32
          # bits where they overflow) and so the same order and groups, which a test holds it to.
          #
          # The statements keep every number in a variable and check the index of every list they
          # read, a load or a store apiece, and a load from main RAM waits (the R3000 has no data
          # cache; psx-spx, "CPU Load/Store Opcodes"). Here the numbers a loop works with stay in
          # registers, and each ball's four numbers lie together.
          #
          # It reads the middles and radii, and writes each shape's group (OWNER) and the shapes in
          # order (ORDER). The other lists are its room to work in.
          module PlaceOrder
            # Where the run's lists keep their first slots, the room for the balls, and the most
            # shapes a run holds.
            Places = Data.define(:middle_x, :middle_y, :middle_z, :radius, :balls, :keys, :parent, :alone,
                                 :owner, :order, :taken, :spare, :digits, :next_member, :capacity)

            # A ball: its middle's three numbers and its radius, a word each.
            BALL_BYTES = 16
            BALL_SHIFT = 4
            Y_OFFSET_BYTES = 4
            Z_OFFSET_BYTES = 8
            RADIUS_OFFSET_BYTES = 12

            # The stack: s0 to s7 as they were, then the scaled eye.
            SAVED = %i[s0 s1 s2 s3 s4 s5 s6 s7].freeze
            EYE_OFFSET_BYTES = SAVED.length * 4
            FRAME_BYTES = EYE_OFFSET_BYTES + 12

            # The most shapes sorted by insertion; more are sorted a digit at a time.
            MOST_INSERTED = IR::PlaceRun::MOST_INSERTION_SORTED
            DIGITS = IR::PlaceRun::KEY_DIGITS

            SIGN_BIT = 0x8000_0000

            module_function

            # The routine's instructions, for a routine that has saved its return address: the
            # number of shapes (one or more) in a0 and the eye in a1, a2 and a3. +label+ starts
            # each of its labels.
            def emit(asm, places, label)
              Writer.new(asm, places, label).emit
            end

            # One routine being written: the assembler, the places and the label its own start with.
            class Writer
              def initialize(asm, places, label)
                @asm = asm
                @places = places
                @label = label
                @marks = 0
              end

              def emit
                asm.b(mark_name(:start))
                emit_sort
                asm.label(mark_name(:start))
                emit_save
                emit_measure
                emit_scale
                emit_balls
                emit_left_edges
                emit_sweep
                emit_owners
                emit_keys
                emit_order
                emit_restore
              end

              private

              attr_reader :asm, :places

              # The numbers in TAKEN put in order by their keys, smallest first as numbers without a
              # sign, those of one key in the order they were in: t9 of them, the keys' digits t8
              # bits of them. A few are put in order one among the others (insertion); more, a
              # digit of 8 bits at a time through SPARE, an even number of digits, so they end in
              # TAKEN.
              def emit_sort
                many = fresh(:sort_many)
                asm.label(mark_name(:sort))
                asm.sltiu(:t0, :t9, MOST_INSERTED + 1)
                asm.beq(:t0, :zero, many)
                emit_insertion
                asm.label(many)
                emit_by_digits
              end

              # v0 TAKEN, v1 the keys; t0 the number being placed, t3 where it has got to.
              def emit_insertion
                each = fresh(:insert)
                down = fresh(:insert_down)
                place = fresh(:insert_place)
                done = fresh(:inserted)
                asm.li(:v0, places.taken)
                asm.li(:v1, places.keys)
                asm.sll(:t7, :t9, 1)
                asm.addu(:t7, :v0, :t7)
                asm.addiu(:t0, :v0, 2)
                asm.label(each)
                asm.beq(:t0, :t7, done)
                asm.lhu(:t1, 0, :t0)
                asm.move(:t3, :t0)
                asm.sll(:t6, :t1, 2)
                asm.addu(:t6, :v1, :t6)
                asm.lw(:t2, 0, :t6)
                asm.label(down)
                asm.beq(:t3, :v0, place)
                asm.lhu(:t4, -2, :t3)
                asm.sll(:t5, :t4, 2)
                asm.addu(:t5, :v1, :t5)
                asm.lw(:t5, 0, :t5)
                asm.sltu(:t6, :t2, :t5)
                asm.beq(:t6, :zero, place)
                asm.sh(:t4, 0, :t3)
                asm.b(down) { asm.addiu(:t3, :t3, -2) }
                asm.label(place)
                asm.sh(:t1, 0, :t3)
                asm.b(each) { asm.addiu(:t0, :t0, 2) }
                asm.label(done)
                asm.jr(:ra)
              end

              # a0 where the numbers are read and a1 where they are put, swapped each digit; a2 the
              # counts of the digits; a3 how far the digit is shifted down; v1 the keys; t9 how
              # many.
              def emit_by_digits
                pass = fresh(:pass)
                asm.li(:a0, places.taken)
                asm.li(:a1, places.spare)
                asm.li(:a2, places.digits)
                asm.li(:v1, places.keys)
                asm.move(:a3, :zero)
                asm.label(pass)
                emit_clear_counts
                emit_each_digit { emit_count_digit }
                emit_counts_to_places
                emit_each_digit { emit_place_digit }
                asm.move(:t0, :a0)
                asm.move(:a0, :a1)
                asm.move(:a1, :t0)
                asm.addiu(:a3, :a3, 8)
                asm.bne(:a3, :t8, pass)
                asm.jr(:ra)
              end

              def emit_clear_counts
                again = fresh(:clear)
                asm.move(:t0, :a2)
                asm.addiu(:t1, :a2, DIGITS * 2)
                asm.label(again)
                asm.sh(:zero, 0, :t0)
                asm.addiu(:t0, :t0, 2)
                asm.bne(:t0, :t1, again)
              end

              # The block for each number in turn: t2 the number, t4 where its digit's count is, t5
              # the count.
              def emit_each_digit
                again = fresh(:digit)
                asm.move(:t0, :a0)
                asm.sll(:t1, :t9, 1)
                asm.addu(:t1, :a0, :t1)
                asm.label(again)
                asm.lhu(:t2, 0, :t0)
                asm.addiu(:t0, :t0, 2)
                asm.sll(:t3, :t2, 2)
                asm.addu(:t3, :v1, :t3)
                asm.lw(:t3, 0, :t3)
                asm.srav(:t4, :t3, :a3)
                asm.andi(:t4, :t4, DIGITS - 1)
                asm.sll(:t4, :t4, 1)
                asm.addu(:t4, :a2, :t4)
                asm.lhu(:t5, 0, :t4)
                yield
                asm.bne(:t0, :t1, again)
              end

              def emit_count_digit
                asm.addiu(:t5, :t5, 1)
                asm.sh(:t5, 0, :t4)
              end

              def emit_place_digit
                asm.sll(:t6, :t5, 1)
                asm.addu(:t6, :a1, :t6)
                asm.sh(:t2, 0, :t6)
                emit_count_digit
              end

              # Each digit's count made the place its first number goes.
              def emit_counts_to_places
                again = fresh(:sum)
                asm.move(:t0, :a2)
                asm.addiu(:t1, :a2, DIGITS * 2)
                asm.move(:t2, :zero)
                asm.label(again)
                asm.lhu(:t3, 0, :t0)
                asm.sh(:t2, 0, :t0)
                asm.addiu(:t0, :t0, 2)
                asm.addu(:t2, :t2, :t3)
                asm.bne(:t0, :t1, again)
              end

              def mark_name(part) = "#{@label} #{part}"

              # A label of its own for one use.
              def fresh(part) = mark_name("#{part} #{@marks += 1}")

              def emit_save
                asm.addiu(:sp, :sp, -FRAME_BYTES)
                SAVED.each_with_index { |register, i| asm.sw(register, i * 4, :sp) }
                asm.move(:s0, :a0)
              end

              def emit_restore
                SAVED.each_with_index { |register, i| asm.lw(register, i * 4, :sp) }
                asm.addiu(:sp, :sp, FRAME_BYTES)
              end

              # +value+ = its distance from nought, wrapping as the statements' does. Changes +scratch+.
              def emit_absolute(value, scratch)
                asm.sra(scratch, value, 31)
                asm.xor(value, value, scratch)
                asm.subu(value, value, scratch)
              end

              # +most+ = +value+ where +value+ is the greater. Changes +scratch+.
              def emit_keep_greater(most, value, scratch)
                kept = fresh(:greater)
                asm.slt(scratch, most, value)
                asm.beq(scratch, :zero, kept)
                asm.move(most, value)
                asm.label(kept)
              end

              # s5, s6, s7 = the first shape's middle; v1 = the farthest a middle or the eye stands
              # from it along an arrow, or the greatest radius.
              def emit_measure
                asm.li(:t0, places.middle_x)
                asm.li(:t1, places.middle_y)
                asm.li(:t2, places.middle_z)
                asm.li(:t3, places.radius)
                asm.lw(:s5, 0, :t0)
                asm.lw(:s6, 0, :t1)
                asm.lw(:s7, 0, :t2)
                asm.move(:v1, :zero)
                [%i[a1 s5], %i[a2 s6], %i[a3 s7]].each do |eye, base|
                  asm.subu(:t4, eye, base)
                  emit_absolute(:t4, :t5)
                  emit_keep_greater(:v1, :t4, :t5)
                end
                again = fresh(:measure)
                asm.sll(:t9, :s0, 2)
                asm.addu(:t9, :t0, :t9) # where the x's end
                asm.label(again)
                asm.lw(:t4, 0, :t0)
                asm.lw(:t6, 0, :t1)
                asm.lw(:t7, 0, :t2)
                asm.lw(:t8, 0, :t3)
                [%i[t4 s5], %i[t6 s6], %i[t7 s7]].each do |value, base|
                  asm.subu(value, value, base)
                  emit_absolute(value, :t5)
                  emit_keep_greater(:v1, value, :t5)
                end
                emit_keep_greater(:v1, :t8, :t5)
                asm.addiu(:t0, :t0, 4)
                asm.addiu(:t1, :t1, 4)
                asm.addiu(:t2, :t2, 4)
                asm.bne(:t0, :t9, again) { asm.addiu(:t3, :t3, 4) }
              end

              # v1 = the places every number is shifted down by, so that the farthest fits
              # SCALED_REACH; the eye, scaled, onto the stack.
              def emit_scale
                again = fresh(:scale)
                found = fresh(:scaled)
                asm.move(:t0, :zero)
                asm.addiu(:t3, :zero, 30)
                asm.label(again)
                asm.srav(:t1, :v1, :t0)
                asm.slti(:t2, :t1, IR::PlaceRun::SCALED_REACH + 1)
                asm.bne(:t2, :zero, found)
                asm.beq(:t0, :t3, found)
                asm.b(again) { asm.addiu(:t0, :t0, 1) }
                asm.label(found)
                asm.move(:v1, :t0)
                [%i[a1 s5], %i[a2 s6], %i[a3 s7]].each_with_index do |(eye, base), i|
                  asm.subu(:t1, eye, base)
                  asm.srav(:t1, :t1, :v1)
                  asm.sw(:t1, EYE_OFFSET_BYTES + (i * 4), :sp)
                end
              end

              # Each shape's ball, scaled: its middle from the first's, and its radius 2 more for
              # what the shifting rounds off.
              def emit_balls
                asm.li(:t0, places.middle_x)
                asm.li(:t1, places.middle_y)
                asm.li(:t2, places.middle_z)
                asm.li(:t3, places.radius)
                asm.li(:a0, places.balls)
                asm.sll(:t9, :s0, 2)
                asm.addu(:t9, :t0, :t9)
                again = fresh(:balls)
                asm.label(again)
                asm.lw(:t4, 0, :t0)
                asm.lw(:t6, 0, :t1)
                asm.lw(:t7, 0, :t2)
                asm.lw(:t8, 0, :t3)
                [%i[t4 s5], %i[t6 s6], %i[t7 s7]].each_with_index do |(value, base), i|
                  asm.subu(value, value, base)
                  asm.srav(value, value, :v1)
                  asm.sw(value, i * 4, :a0)
                end
                asm.srav(:t8, :t8, :v1)
                asm.addiu(:t8, :t8, 2)
                asm.sw(:t8, RADIUS_OFFSET_BYTES, :a0)
                asm.addiu(:a0, :a0, BALL_BYTES)
                asm.addiu(:t0, :t0, 4)
                asm.addiu(:t1, :t1, 4)
                asm.addiu(:t2, :t2, 4)
                asm.bne(:t0, :t9, again) { asm.addiu(:t3, :t3, 4) }
              end

              # Whether the statements sort by insertion, comparing whole keys with their signs,
              # or a digit at a time, comparing the digits they sort by as numbers without one. A
              # key is stored so that comparing it without a sign gives their order.
              def signed_keys? = places.capacity <= MOST_INSERTED

              # The balls' numbers put in TAKEN by their left edges, smallest first.
              def emit_left_edges
                asm.li(:a0, places.balls)
                asm.li(:a1, places.keys)
                asm.li(:a2, places.taken)
                asm.li(:t4, SIGN_BIT) if signed_keys?
                asm.move(:t0, :zero)
                again = fresh(:edges)
                asm.label(again)
                asm.lw(:t1, 0, :a0)
                asm.lw(:t2, RADIUS_OFFSET_BYTES, :a0)
                asm.addiu(:a0, :a0, BALL_BYTES)
                asm.subu(:t1, :t1, :t2)
                asm.addiu(:t1, :t1, IR::PlaceRun::EDGE_BIAS)
                signed_keys? ? asm.xor(:t1, :t1, :t4) : asm.andi(:t1, :t1, 0xFFFF)
                asm.sw(:t1, 0, :a1)
                asm.sh(:t0, 0, :a2)
                asm.addiu(:a1, :a1, 4)
                asm.addiu(:a2, :a2, 2)
                asm.addiu(:t0, :t0, 1)
                asm.bne(:t0, :s0, again)
                asm.move(:t9, :s0)
                asm.jal(mark_name(:sort)) { asm.addiu(:t8, :zero, IR::PlaceRun::EDGE_PASSES * 8) }
              end

              # Balls joined into groups until no two groups' balls touch
              # (IR::PlaceRun#group_balls_statements).
              #
              # s0 shapes, s1 position, s2 the ball being taken, s3 where it is, s4 how many balls
              # reach far enough to be tried (in SPARE), s5 the farthest a ball dropped from them
              # reached, s6 the balls, s7 ALONE; a0 SPARE, a1 whether a ball was taken in, a2
              # PARENT; t6 to t9 the ball being taken: x, y, z, radius.
              def emit_sweep
                asm.li(:s6, places.balls)
                asm.li(:s7, places.alone)
                asm.li(:a0, places.spare)
                asm.li(:a2, places.parent)
                asm.move(:s1, :zero)
                asm.move(:s4, :zero)
                asm.li(:s5, -IR::PlaceRun::NO_EDGE)
                each = fresh(:take)
                asm.label(each)
                emit_take_ball
                emit_drop_passed
                emit_join
                asm.sll(:t0, :s4, 1)
                asm.addu(:t0, :a0, :t0)
                asm.sh(:s2, 0, :t0)
                asm.addiu(:s4, :s4, 1)
                asm.addiu(:s1, :s1, 1)
                asm.bne(:s1, :s0, each)
              end

              # s2 = the next ball by its left edge, alone and its own parent; s3, t6 to t9 its
              # numbers.
              def emit_take_ball
                asm.li(:t0, places.taken)
                asm.sll(:t1, :s1, 1)
                asm.addu(:t0, :t0, :t1)
                asm.lhu(:s2, 0, :t0)
                asm.addiu(:t2, :zero, 1)
                asm.addu(:t0, :s7, :s2)
                asm.sb(:t2, 0, :t0)
                asm.sll(:t1, :s2, 1)
                asm.addu(:t1, :a2, :t1)
                asm.sh(:s2, 0, :t1)
                asm.sll(:s3, :s2, BALL_SHIFT)
                asm.addu(:s3, :s6, :s3)
                asm.lw(:t6, 0, :s3)
                asm.lw(:t7, Y_OFFSET_BYTES, :s3)
                asm.lw(:t8, Z_OFFSET_BYTES, :s3)
                asm.lw(:t9, RADIUS_OFFSET_BYTES, :s3)
              end

              # The balls that reach no farther right than the taken one's left edge leave the ones
              # tried, the farthest right any of them reached kept.
              def emit_drop_passed
                again = fresh(:drop)
                gone = fresh(:drop_gone)
                passed = fresh(:drop_passed)
                done = fresh(:dropped)
                asm.subu(:v1, :t6, :t9) # its left edge
                asm.move(:t5, :a0)      # where the next one kept goes
                asm.move(:t0, :a0)
                asm.sll(:t1, :s4, 1)
                asm.addu(:t1, :a0, :t1)
                asm.label(again)
                asm.beq(:t0, :t1, done)
                asm.lhu(:t2, 0, :t0)
                asm.addiu(:t0, :t0, 2)
                asm.addu(:t3, :s7, :t2)
                asm.lbu(:t3, 0, :t3)
                asm.sll(:t4, :t2, BALL_SHIFT)
                asm.beq(:t3, :zero, gone)
                asm.addu(:t4, :s6, :t4)
                asm.lw(:t3, 0, :t4)
                asm.lw(:t4, RADIUS_OFFSET_BYTES, :t4)
                asm.addu(:t4, :t3, :t4) # how far right it reaches
                asm.slt(:t3, :t4, :v1)
                asm.bne(:t3, :zero, passed)
                asm.sh(:t2, 0, :t5)
                asm.b(again) { asm.addiu(:t5, :t5, 2) }
                asm.label(passed)
                emit_keep_greater(:s5, :t4, :t3)
                asm.label(gone)
                asm.b(again)
                asm.label(done)
                asm.subu(:s4, :t5, :a0)
                asm.srl(:s4, :s4, 1)
              end

              # The taken ball takes in every ball it touches, over again while it grows to take in
              # another. Where it has grown back to where a ball dropped out reached, every ball
              # before it is tried again.
              def emit_join
                pass = fresh(:join)
                joined = fresh(:joined)
                asm.addiu(:a1, :zero, 1)
                asm.label(pass)
                asm.beq(:a1, :zero, joined)
                asm.move(:a1, :zero)
                emit_try_all_again
                emit_try_active(pass)
                asm.label(joined)
              end

              def emit_try_all_again
                near = fresh(:near)
                again = fresh(:restore)
                skip = fresh(:restore_skip)
                asm.subu(:t0, :t6, :t9)
                asm.slt(:t0, :s5, :t0)
                asm.bne(:t0, :zero, near)
                asm.move(:s4, :zero)
                asm.li(:s5, -IR::PlaceRun::NO_EDGE)
                asm.li(:t0, places.taken)
                asm.sll(:t1, :s1, 1)
                asm.addu(:t1, :t0, :t1)
                asm.beq(:t0, :t1, near)
                asm.label(again)
                asm.lhu(:t2, 0, :t0)
                asm.addiu(:t0, :t0, 2)
                asm.addu(:t3, :s7, :t2)
                asm.lbu(:t3, 0, :t3)
                asm.sll(:t4, :s4, 1)
                asm.beq(:t3, :zero, skip)
                asm.addu(:t4, :a0, :t4)
                asm.sh(:t2, 0, :t4)
                asm.addiu(:s4, :s4, 1)
                asm.label(skip)
                asm.bne(:t0, :t1, again)
                asm.label(near)
              end

              # Each ball in SPARE still alone tried against the taken one, and taken in where they
              # touch; then the next pass of the join, at +pass+.
              #
              # t0 to t1 where SPARE is read and ends; t2 the ball tried, t3 where it is.
              def emit_try_active(pass)
                again = fresh(:try)
                asm.move(:t0, :a0)
                asm.sll(:t1, :s4, 1)
                asm.addu(:t1, :a0, :t1)
                asm.label(again)
                asm.beq(:t0, :t1, pass)
                asm.lhu(:t2, 0, :t0)
                asm.addiu(:t0, :t0, 2)
                asm.addu(:t3, :s7, :t2)
                asm.lbu(:t3, 0, :t3)
                asm.sll(:t4, :t2, BALL_SHIFT)
                asm.beq(:t3, :zero, again)
                asm.addu(:t3, :s6, :t4)
                asm.lw(:t4, 0, :t3)
                asm.lw(:t5, RADIUS_OFFSET_BYTES, :t3)
                asm.subu(:t4, :t4, :t6) # apart along x
                asm.addu(:t5, :t5, :t9) # the two radii
                asm.sra(:v0, :t4, 31)
                asm.xor(:v1, :t4, :v0)
                asm.subu(:v1, :v1, :v0)
                asm.slt(:v0, :t5, :v1)
                asm.bne(:v0, :zero, again)
                asm.lw(:v0, Y_OFFSET_BYTES, :t3)
                asm.lw(:v1, Z_OFFSET_BYTES, :t3)
                asm.mult(:t4, :t4)
                asm.subu(:v0, :v0, :t7)
                asm.subu(:v1, :v1, :t8)
                asm.mflo(:a3)
                asm.mult(:v0, :v0)
                asm.mflo(:v0)
                asm.addu(:a3, :a3, :v0)
                asm.mult(:v1, :v1)
                asm.mflo(:v1)
                asm.addu(:a3, :a3, :v1)
                asm.mult(:t5, :t5)
                asm.mflo(:t5)
                asm.slt(:v0, :t5, :a3)
                asm.bne(:v0, :zero, again)
                emit_merge
                asm.b(again)
              end

              # The ball tried (t2, at t3) taken into the taken one (IR::PlaceRun#merge_statements).
              def emit_merge
                asm.lw(:t4, 0, :t3)
                asm.lw(:t5, Y_OFFSET_BYTES, :t3)
                asm.lw(:v0, Z_OFFSET_BYTES, :t3)
                [%i[t4 t6], %i[t5 t7], %i[v0 t8]].each do |part, middle|
                  asm.subu(part, part, middle)
                  emit_absolute(part, :a3)
                end
                asm.addu(:v1, :t4, :t5)
                asm.addu(:v1, :v1, :v0)      # the three parts' total
                emit_keep_greater(:t4, :t5, :a3)
                emit_keep_greater(:t4, :v0, :a3) # the longest
                asm.subu(:v1, :v1, :t4)
                asm.sra(:v1, :v1, 1)
                asm.addiu(:v1, :v1, 1)
                asm.addu(:a3, :t4, :v1)      # across: the length between the middles, rounded up
                asm.lw(:t4, RADIUS_OFFSET_BYTES, :t3) # the other's radius
                asm.move(:t5, :t9)
                emit_keep_greater(:t5, :t4, :v0) # the bigger radius
                asm.addu(:v0, :t9, :t4)
                asm.subu(:v0, :v0, :t5)
                asm.addu(:v0, :a3, :v0)
                emit_keep_greater(:v0, :t5, :v1) # a radius holding both about the bigger one's middle
                asm.addiu(:v1, :a3, 1)
                asm.sra(:v1, :v1, 1)
                asm.addu(:v1, :v1, :t5)
                asm.addiu(:v1, :v1, 1)       # a radius holding both about the middle between them
                emit_choose_ball
                emit_keep_ball
              end

              # t6 to t9 = the smaller of the two balls: v0's about the bigger one's middle, or v1's
              # about the middle between them.
              def emit_choose_ball
                halfway = fresh(:halfway)
                chosen = fresh(:chosen)
                stays = fresh(:stays)
                asm.slt(:a3, :v1, :v0)
                asm.bne(:a3, :zero, halfway)
                asm.slt(:a3, :t9, :t4)
                asm.beq(:a3, :zero, stays)
                asm.lw(:t6, 0, :t3)
                asm.lw(:t7, Y_OFFSET_BYTES, :t3)
                asm.lw(:t8, Z_OFFSET_BYTES, :t3)
                asm.label(stays)
                asm.b(chosen) { asm.move(:t9, :v0) }
                asm.label(halfway)
                asm.lw(:a3, 0, :t3)
                asm.lw(:t4, Y_OFFSET_BYTES, :t3)
                asm.lw(:t5, Z_OFFSET_BYTES, :t3)
                [%i[a3 t6], %i[t4 t7], %i[t5 t8]].each do |other, middle|
                  asm.addu(middle, middle, other)
                  asm.sra(middle, middle, 1)
                end
                asm.move(:t9, :v1)
                asm.label(chosen)
              end

              # The taken ball held to MOST_GROUP_RADIUS and written back, the other now under it.
              def emit_keep_ball
                held = fresh(:held)
                asm.li(:a3, IR::PlaceRun::MOST_GROUP_RADIUS)
                asm.slt(:v0, :a3, :t9)
                asm.beq(:v0, :zero, held)
                asm.move(:t9, :a3)
                asm.label(held)
                asm.sw(:t6, 0, :s3)
                asm.sw(:t7, Y_OFFSET_BYTES, :s3)
                asm.sw(:t8, Z_OFFSET_BYTES, :s3)
                asm.sw(:t9, RADIUS_OFFSET_BYTES, :s3)
                asm.addu(:a3, :s7, :t2)
                asm.sb(:zero, 0, :a3)
                asm.sll(:a3, :t2, 1)
                asm.addu(:a3, :a2, :a3)
                asm.sh(:s2, 0, :a3)
                asm.addiu(:a1, :zero, 1)
              end

              # Each shape's group: from the last ball taken back, so a parent is named before its
              # child.
              def emit_owners
                again = fresh(:owner)
                under = fresh(:under)
                named = fresh(:named)
                asm.li(:t0, places.taken)
                asm.sll(:t1, :s0, 1)
                asm.addu(:t1, :t0, :t1)
                asm.li(:a0, places.owner)
                asm.li(:a2, places.parent)
                asm.label(again)
                asm.addiu(:t1, :t1, -2)
                asm.lhu(:t2, 0, :t1)
                asm.addu(:t3, :s7, :t2)
                asm.lbu(:t3, 0, :t3)
                asm.sll(:t4, :t2, 1)
                asm.addu(:t5, :a0, :t4) # where its group is written
                asm.beq(:t3, :zero, under)
                asm.b(named) { asm.sh(:t2, 0, :t5) }
                asm.label(under)
                asm.addu(:t6, :a2, :t4)
                asm.lhu(:t6, 0, :t6)
                asm.sll(:t6, :t6, 1)
                asm.addu(:t6, :a0, :t6)
                asm.lhu(:t6, 0, :t6)
                asm.sh(:t6, 0, :t5)
                asm.label(named)
                asm.bne(:t1, :t0, again)
              end

              # The groups' balls put in TAKEN by their keys, the farthest first: how far ahead by
              # the distance from the eye to the middle, squared, less the radius squared. s2 = how
              # many groups.
              def emit_keys
                again = fresh(:key)
                under = fresh(:key_under)
                asm.lw(:a0, EYE_OFFSET_BYTES, :sp)
                asm.lw(:a1, EYE_OFFSET_BYTES + 4, :sp)
                asm.lw(:a2, EYE_OFFSET_BYTES + 8, :sp)
                asm.li(:a3, signed_keys? ? (IR::PlaceRun::KEY_BIAS ^ SIGN_BIT) : IR::PlaceRun::KEY_BIAS)
                asm.li(:t7, places.keys)
                asm.li(:t8, places.taken)
                asm.move(:t0, :zero) # the shape
                asm.move(:v1, :zero) # groups so far
                asm.move(:t6, :s6)
                asm.label(again)
                asm.addu(:t1, :s7, :t0)
                asm.lbu(:t1, 0, :t1)
                asm.beq(:t1, :zero, under)
                asm.lw(:t1, 0, :t6)
                asm.lw(:t2, Y_OFFSET_BYTES, :t6)
                asm.lw(:t3, Z_OFFSET_BYTES, :t6)
                asm.lw(:t4, RADIUS_OFFSET_BYTES, :t6)
                asm.subu(:t1, :t1, :a0)
                asm.mult(:t1, :t1)
                asm.subu(:t2, :t2, :a1)
                asm.subu(:t3, :t3, :a2)
                asm.mflo(:t1)
                asm.mult(:t2, :t2)
                asm.mflo(:t2)
                asm.addu(:t1, :t1, :t2)
                asm.mult(:t3, :t3)
                asm.mflo(:t3)
                asm.addu(:t1, :t1, :t3)
                asm.mult(:t4, :t4)
                asm.mflo(:t4)
                asm.subu(:t1, :t1, :t4) # its power
                # KEY_BIAS less the power; with the sign bit of each key flipped where the
                # statements compare keys with their signs, which KEY_BIAS with its own sign bit
                # flipped does.
                asm.subu(:t1, :a3, :t1)
                asm.sll(:t2, :t0, 2)
                asm.addu(:t2, :t7, :t2)
                asm.sw(:t1, 0, :t2)
                asm.sll(:t2, :v1, 1)
                asm.addu(:t2, :t8, :t2)
                asm.sh(:t0, 0, :t2)
                asm.addiu(:v1, :v1, 1)
                asm.label(under)
                asm.addiu(:t0, :t0, 1)
                asm.bne(:t0, :s0, again) { asm.addiu(:t6, :t6, BALL_BYTES) }
                asm.move(:s2, :v1)
                asm.move(:t9, :v1)
                asm.jal(mark_name(:sort)) { asm.addiu(:t8, :zero, IR::PlaceRun::KEY_PASSES * 8) }
              end

              # DIGITS[g] = no member, for each group g in TAKEN.
              def emit_empty_groups
                again = fresh(:empty)
                asm.li(:t0, places.taken)
                asm.sll(:t1, :s2, 1)
                asm.addu(:t1, :t0, :t1)
                asm.li(:t2, places.digits)
                asm.ori(:t3, :zero, 0xFFFF)
                asm.label(again)
                asm.lhu(:t4, 0, :t0)
                asm.addiu(:t0, :t0, 2)
                asm.sll(:t4, :t4, 1)
                asm.addu(:t4, :t2, :t4)
                asm.bne(:t0, :t1, again) { asm.sh(:t3, 0, :t4) }
              end

              # The shapes in ORDER: each group's in turn, farthest first, its members in the order
              # written. A group's members are a list from DIGITS[its number] through NEXT, made
              # from the last shape back. The sort before counted in DIGITS, so each group's list is
              # emptied here.
              def emit_order
                emit_empty_groups
                member = fresh(:member)
                group = fresh(:group)
                walk = fresh(:walk)
                walked = fresh(:walked)
                asm.li(:a0, places.owner)
                asm.li(:a1, places.digits)
                asm.li(:a2, places.next_member)
                asm.move(:t0, :s0)
                asm.label(member)
                asm.addiu(:t0, :t0, -1)
                asm.sll(:t1, :t0, 1)
                asm.addu(:t2, :a0, :t1)
                asm.lhu(:t2, 0, :t2)
                asm.addu(:t4, :a2, :t1)
                asm.sll(:t2, :t2, 1)
                asm.addu(:t2, :a1, :t2)
                asm.lhu(:t3, 0, :t2)
                asm.sh(:t0, 0, :t2)
                asm.sh(:t3, 0, :t4)
                asm.bne(:t0, :zero, member)

                asm.li(:t0, places.taken)
                asm.sll(:t1, :s2, 1)
                asm.addu(:t1, :t0, :t1) # where the groups end
                asm.li(:t7, places.order)
                asm.ori(:t8, :zero, 0xFFFF)   # no more members
                asm.label(group)
                asm.lhu(:t2, 0, :t0)
                asm.addiu(:t0, :t0, 2)
                asm.sll(:t2, :t2, 1)
                asm.addu(:t2, :a1, :t2)
                asm.lhu(:t2, 0, :t2) # its first member
                asm.label(walk)
                asm.beq(:t2, :t8, walked)
                asm.sh(:t2, 0, :t7)
                asm.addiu(:t7, :t7, 2)
                asm.sll(:t3, :t2, 1)
                asm.addu(:t3, :a2, :t3)
                asm.lhu(:t2, 0, :t3)
                asm.b(walk)
                asm.label(walked)
                asm.bne(:t0, :t1, group)
              end
            end
          end
        end
      end
    end
  end
end
