# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # The bank of work memory the sound program's big state is kept in (Memory::SOUND_BANK):
          # the request list (DriverTimer::LIST) and, where effects play from tables, what each
          # keeps while it plays (EffectTable::STATES). Together they are a large part of the 4K
          # that is always in view, which is what the game has left for its own numbers and lists.
          #
          # The console shows one bank at a time at 0xD000, so whatever reads or writes those two
          # must put this bank in view first. The wakes do that as they start, in place of the bank
          # they used to select (DriverTimer#emit_alarm_body, LineWakes#emit_check). The game's own
          # side does it around the few routines that touch the list or an effect's state, and puts
          # back what it found, so a routine that asks from inside another loses nothing.
          #
          # Must hold while the sound bank is in view: every name the code reads is in the half
          # always in view, in quick memory, or in the sound bank; and code that runs without it in
          # view names none of its places. A build where either looks up a name it cannot see is
          # stopped (Memory#in_sound_view).
          module SoundBank
            module_function

            # The bank that was in view, on the stack, and the sound bank in view. A and the flags
            # are spent; every other register is as it was.
            def emit_select(asm)
              h = Console::GBCHardware
              asm.load_high(:a, h::SVBK)
              asm.push(:af)
              asm.load(:a, Memory::SOUND_BANK)
              asm.load_high(h::SVBK, :a)
            end

            # ...and the bank that was found put back. A and the flags are spent.
            def emit_put_back(asm)
              asm.pop(:af)
              asm.load_high(Console::GBCHardware::SVBK, :a)
            end

            # What +block+ emits, with the sound bank in view, and checked as code that runs so
            # (Memory#in_sound_view). The block must leave the stack as it found it and must not
            # return or jump out.
            def around(asm, memory)
              memory.in_sound_view do
                emit_select(asm)
                yield
                emit_put_back(asm)
              end
            end

            # A routine called +name+ that runs +body+ with the sound bank in view. With
            # +answers_in_a+ the body's answer in A, and the Z flag that goes with it, come back to
            # the caller: B is spent to carry it.
            def emit_routine(asm, name, body, answers_in_a: false)
              asm.label(name)
              emit_select(asm)
              asm.call(body)
              asm.load(:b, :a) if answers_in_a
              emit_put_back(asm)
              if answers_in_a
                asm.load(:a, :b)
                asm.and_a(:a)
              end
              asm.ret
            end
          end
        end
      end
    end
  end
end
