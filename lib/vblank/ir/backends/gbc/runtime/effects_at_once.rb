# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # The cap on the sound effects running at once (`sound_driver effects_at_once:`), in a
          # game whose driver names one: which of the effects asked for start on a wake
          # (Reference::Player#within_effects_at_once).
          #
          # An effect's ASKED byte (Effects::ASKED) says which it is: ASKED_TO_START starts on the
          # wake, and WAITING is asked for and held back, which both effect players leave alone. An
          # effect of a group, or one already running, is never held back and takes no room. The
          # room is what is left beside the effects of no group running as the wake begins, dealt
          # out highest rank first.
          #
          # Only a request or an effect's end can change the answer, and each sets DUE, so any other
          # wake is one test of that byte, however many effects wait.
          #
          # Where the effects are played from their rows (EffectTable), a wake walks the list of
          # the effects awake, so one held back is taken off that list and kept in HELD_BACK, a
          # list of the same shape. A wake that is due puts them back first and takes off what is
          # still held back after.
          module EffectsAtOnce
            DUE = "rt sfx admit due"
            ROOM = "rt sfx room"
            HELD_BACK = "rt sfx held back" # Laid out as EffectTable::AWAKE
            COMPARED = "rt sfx rank compared"

            ASKED_TO_START = 1
            WAITING = 2 # Must have bit 0 clear: the players test that bit for an effect to start

            module_function

            def reserve(memory)
              memory.reserve(DUE, 1)
              memory.reserve(ROOM, 1)
            end

            # ...and what a game whose effects are played from their rows keeps too.
            def reserve_list(memory, effects)
              EffectTable.reserve_by_effect(memory, HELD_BACK, 1 + (EffectTable::AWAKE_ENTRY_BYTES * effects))
              memory.reserve(COMPARED, 1)
            end

            def any?(memory) = memory.reserved?(DUE)

            # With A an effect's ASKED, Z unless the effect is to start.
            def emit_test_to_start(asm, memory)
              any?(memory) ? asm.and_a(ASKED_TO_START) : asm.and_a(:a)
            end

            # A request taken or an effect ended. Uses A.
            def emit_admission_due(asm, memory)
              return unless any?(memory)

              asm.load(:a, 1)
              asm.load([memory[DUE]], :a)
            end

            # rt_sfx_admit, called on a wake once its ticks are known and before its effects play.
            # +by_rank+ is the game's effects, highest rank first, and +most+ the cap.
            def emit(asm, memory, by_rank, most)
              asm.label("rt_sfx_admit")
              asm.load(:a, [memory[DUE]])
              asm.and_a(:a)
              asm.ret(:z)
              asm.call("rt_timer_may_start")
              asm.ret(:z)
              asm.xor_a(:a)
              asm.load([memory[DUE]], :a)
              asm.load(:a, most.clamp(0, 255))
              asm.load([memory[ROOM]], :a)
              if EffectTable.in_use?(memory)
                emit_walk_awake(asm, memory)
              else
                emit_each(asm, memory, by_rank.reject(&:group))
              end
              emit_count_one(asm, memory)
              emit_deal_one(asm, memory)
            end

            # A game whose effects each have routines of their own: which are of no group is known
            # now.
            def emit_each(asm, memory, free)
              { "count" => free, "deal" => free }.each do |step, effects|
                effects.each do |effect|
                  asm.load(:hl, memory[Effects.effect_state_place(effect)])
                  asm.call("rt_sfx_admit_#{step}")
                end
              end
              asm.ret
            end

            # A game whose effects are played from their rows: an effect asked for or running is
            # awake, and the awake ones are listed highest rank first.
            def emit_walk_awake(asm, memory)
              %w[rejoin walk_count walk_deal].each do |step|
                asm.call("rt_sfx_admit_#{step}")
              end
              asm.jump("rt_sfx_admit_hold_back")
              emit_rejoin(asm, memory)
              emit_hold_back(asm, memory)
              %w[count deal].each do |step|
                each = "rt_sfx_admit_walk_#{step}_each"
                past = "rt_sfx_admit_walk_#{step}_past"
                asm.label("rt_sfx_admit_walk_#{step}")
                asm.load(:hl, memory[EffectTable::AWAKE])
                asm.load(:a, [:hli])
                asm.and_a(:a)
                asm.ret(:z)
                asm.load(:c, :a)
                asm.label(each)
                asm.inc(:hl) # past the entry's rank
                asm.load(:a, [:hli])
                asm.push(:hl)
                asm.push(:bc)
                asm.load(:b, :a)
                asm.call("rt_sfx_index")
                asm.load(:de, EffectTable::INDEX_GROUP)
                asm.add_hl(:de)
                asm.load(:a, [:hl])
                asm.and_a(:a)
                asm.jump_relative(:nz, past)
                asm.load(:a, :b)
                asm.call("rt_sfx_state")
                asm.call("rt_sfx_admit_#{step}")
                asm.label(past)
                asm.pop(:bc)
                asm.pop(:hl)
                asm.dec(:c)
                asm.jump_relative(:nz, each)
                asm.ret
              end
            end

            # rt_sfx_admit_rejoin: HELD_BACK merged into AWAKE and emptied. Both are in rank order,
            # so it is one merge, from the back, into the room past AWAKE's end. B and C are how
            # many of each are still to place, DE where the next byte goes.
            def emit_rejoin(asm, memory)
              awake = memory[EffectTable::AWAKE]
              held = memory[HELD_BACK]
              last_of = lambda do |count, list|
                asm.load(:l, count)
                asm.load(:h, 0)
                asm.add_hl(:hl)
                asm.push(:de)
                asm.load(:de, list - 1) # HL = the rank of the last of them
                asm.add_hl(:de)
                asm.pop(:de)
              end
              asm.label("rt_sfx_admit_rejoin")
              asm.load(:a, [held])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:c, :a)
              asm.load(:a, [awake])
              asm.load(:b, :a)
              asm.add_a(:c)
              asm.load([awake], :a)
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.add_hl(:hl)
              asm.load(:de, awake)
              asm.add_hl(:de)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.label("rt_sfx_admit_rejoin_each")
              asm.load(:a, :c)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_sfx_admit_rejoin_done")
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_sfx_admit_rejoin_held")
              last_of.(:c, held)
              asm.load(:a, [:hl])
              asm.load([memory[COMPARED]], :a)
              last_of.(:b, awake)
              asm.load(:a, [memory[COMPARED]])
              asm.cp_a([:hl])
              asm.jump_relative(:c, "rt_sfx_admit_rejoin_held")
              asm.dec(:b) # the awake one is of the lower rank, so it goes last
              asm.jump_relative("rt_sfx_admit_rejoin_move")
              asm.label("rt_sfx_admit_rejoin_held")
              last_of.(:c, held)
              asm.dec(:c)
              asm.label("rt_sfx_admit_rejoin_move")
              asm.inc(:hl)
              asm.load(:a, [:hld])
              asm.load([:de], :a)
              asm.dec(:de)
              asm.load(:a, [:hl])
              asm.load([:de], :a)
              asm.dec(:de)
              asm.jump_relative("rt_sfx_admit_rejoin_each")
              asm.label("rt_sfx_admit_rejoin_done")
              asm.xor_a(:a)
              asm.load([held], :a)
              asm.ret
            end

            # rt_sfx_admit_hold_back: every effect in AWAKE that was dealt no room moved to
            # HELD_BACK, which is empty here, and AWAKE closed up over them.
            def emit_hold_back(asm, memory)
              awake = memory[EffectTable::AWAKE]
              held = memory[HELD_BACK]
              asm.label("rt_sfx_admit_hold_back")
              asm.load(:hl, awake)
              asm.load(:a, [:hli])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:c, :a)
              asm.xor_a(:a)
              asm.load([awake], :a)
              asm.load(:de, awake + 1) # DE = where the next to stay goes
              asm.label("rt_sfx_admit_hold_each")
              asm.push(:hl)
              asm.push(:de)
              asm.inc(:hl)
              asm.load(:a, [:hl])
              asm.call("rt_sfx_state")
              asm.load(:a, [:hl]) # ASKED
              asm.pop(:de)
              asm.pop(:hl)
              asm.cp_a(WAITING)
              asm.jump_relative(:z, "rt_sfx_admit_hold_one")
              EffectTable::AWAKE_ENTRY_BYTES.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.push(:hl)
              asm.load(:hl, awake)
              asm.inc([:hl])
              asm.pop(:hl)
              asm.jump_relative("rt_sfx_admit_hold_next")
              asm.label("rt_sfx_admit_hold_one")
              asm.push(:de)
              asm.push(:hl)
              asm.load(:hl, held)
              asm.load(:a, [:hl])
              asm.inc([:hl])
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.add_hl(:hl)
              asm.load(:de, held + 1)
              asm.add_hl(:de)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.pop(:hl)
              EffectTable::AWAKE_ENTRY_BYTES.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.pop(:de)
              asm.label("rt_sfx_admit_hold_next")
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_sfx_admit_hold_each")
              asm.ret
            end

            # rt_sfx_admit_count: HL at what an effect of no group keeps. Running, it takes one of
            # the room.
            def emit_count_one(asm, memory)
              asm.label("rt_sfx_admit_count")
              Effects::RUNNING.times { asm.inc(:hl) }
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:hl, memory[ROOM])
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.ret(:z)
              asm.dec([:hl])
              asm.ret
            end

            # rt_sfx_admit_deal: HL at what an effect of no group keeps. Asked for or waiting, it
            # starts where it is running already or there is room, and waits otherwise.
            def emit_deal_one(asm, memory)
              asm.label("rt_sfx_admit_deal")
              asm.load(:a, [:hl]) # ASKED
              asm.and_a(:a)
              asm.ret(:z)
              asm.push(:hl)
              Effects::RUNNING.times { asm.inc(:hl) }
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_sfx_admit_deal_starts")
              asm.load(:hl, memory[ROOM])
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_sfx_admit_deal_waits")
              asm.dec([:hl])
              asm.label("rt_sfx_admit_deal_starts")
              asm.pop(:hl)
              asm.load(:a, ASKED_TO_START)
              asm.load([:hl], :a)
              asm.ret
              asm.label("rt_sfx_admit_deal_waits")
              asm.pop(:hl)
              asm.load(:a, WAITING)
              asm.load([:hl], :a)
              asm.ret
            end
          end
        end
      end
    end
  end
end
