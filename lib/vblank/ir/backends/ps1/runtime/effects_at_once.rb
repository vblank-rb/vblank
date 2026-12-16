# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # The cap on the sound effects running at once (`sound_driver effects_at_once:`), in a
          # game whose driver names one: which of the effects asked for start on a wake
          # (Reference::Player#within_effects_at_once).
          #
          # An effect held back keeps its Music::ASKED, so it is asked for again on every wake that
          # looks. An effect of a group, or one already running, is never held back and takes no
          # room. The room is what is left beside the effects of no group running as the wake
          # begins, dealt out highest rank first.
          #
          # Only a request or an effect's end can change the answer, and each sets DUE, so any
          # other wake is one test of that word, however many effects wait.
          module EffectsAtOnce
            DUE = "rt sfx admit due"
            ROOM = "rt sfx room"

            module_function

            def reserve(memory) = [DUE, ROOM].each { |name| memory.reserve(name, 4) }

            def any?(memory) = memory.reserved?(DUE)

            # A request taken or an effect ended. Uses t0.
            def emit_admission_due(asm, at, memory)
              return unless any?(memory)

              asm.li(:t0, 1)
              asm.sw(:t0, at.call(DUE), :gp)
            end

            # To +otherwise+ on a wake with nothing to deal out; on one with something, each
            # effect's ASKED_NOW set to whether it starts, and on to +done+. Keeps ra.
            def emit_admit_call(asm, at, otherwise:, done:)
              asm.lw(:t0, at.call(DUE), :gp)
              asm.beq(:t0, :zero, otherwise)
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.jal("rt_sfx_admit")
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 4)
              asm.b(done)
            end

            # rt_sfx_admit, for a game of +count+ effects of which +most+ of no group can run.
            def emit(asm, at, count, most)
              asm.label("rt_sfx_admit")
              Music.enter(asm)
              asm.sw(:zero, at.call(DUE), :gp)
              asm.li(:t0, most)
              asm.sw(:t0, at.call(ROOM), :gp)
              each_ranked(asm, at, count, "count") { emit_count_one(asm, at) }
              each_ranked(asm, at, count, "deal") { emit_deal_one(asm, at) }
              Music.leave(asm)
            end

            def each_ranked(asm, at, count, step)
              asm.sw(:zero, at.call(Music::WALK), :gp)
              asm.label("rt_sfx_admit_#{step}")
              asm.jal("rt_sfx_select_ranked")
              yield
              Music.emit_count_up(asm, at, Music::WALK)
              asm.sltiu(:t1, :t0, count)
              asm.bne(:t1, :zero, "rt_sfx_admit_#{step}")
            end

            # The effect selected takes one of the room where it is of no group and running.
            def emit_count_one(asm, at)
              past = "rt_sfx_admit_counted"
              Music.emit_field(asm, at, :t0, Music::RECORD, PS1::Music::EFFECT_GROUP)
              asm.bne(:t0, :zero, past)
              asm.lw(:t1, at.call(Music::STATE), :gp)
              asm.lw(:t0, Music::RUNNING, :t1)
              asm.beq(:t0, :zero, past)
              asm.lw(:t0, at.call(ROOM), :gp)
              asm.blez(:t0, past)
              asm.addiu(:t0, :t0, -1)
              asm.sw(:t0, at.call(ROOM), :gp)
              asm.label(past)
            end

            # The effect selected starts where it was asked for and is of a group, running
            # already, or there is room, and is left asked for otherwise.
            def emit_deal_one(asm, at)
              starts = "rt_sfx_admit_starts"
              waits = "rt_sfx_admit_waits"
              dealt = "rt_sfx_admit_dealt"
              asm.lw(:t1, at.call(Music::STATE), :gp)
              asm.lw(:t0, Music::ASKED, :t1)
              asm.beq(:t0, :zero, waits)
              Music.emit_field(asm, at, :t0, Music::RECORD, PS1::Music::EFFECT_GROUP)
              asm.bne(:t0, :zero, starts)
              asm.lw(:t0, Music::RUNNING, :t1)
              asm.bne(:t0, :zero, starts)
              asm.lw(:t0, at.call(ROOM), :gp)
              asm.blez(:t0, waits)
              asm.addiu(:t0, :t0, -1)
              asm.sw(:t0, at.call(ROOM), :gp)
              asm.label(starts)
              asm.li(:t0, 1)
              asm.sw(:t0, Music::ASKED_NOW, :t1)
              asm.sw(:zero, Music::ASKED, :t1)
              asm.b(dealt)
              asm.label(waits)
              asm.sw(:zero, Music::ASKED_NOW, :t1)
              asm.label(dealt)
            end
          end
        end
      end
    end
  end
end
