# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # The sound effects of a game with many of them, played by one set of routines from tables.
          #
          # Runtime::Effects writes each effect's routines out for it, which is quick to play and
          # takes the better part of a kilobyte of the part of the cartridge always in view for
          # each effect. A game that does not fit that way (GBC#roomier_view) keeps every effect's
          # notes and a row describing it in the banks, as the cartridges of the console's own games
          # keep theirs, and these routines read the row with its bank in view. In view stay these
          # routines, the same however many effects there are, and six bytes an effect.
          #
          # It plays what Runtime::Effects plays, step for step in the same order (Reference::Player).
          #
          # An effect's row (GBC::Music#emit_effect_row): whether it keeps its voices (one), how many
          # frames it lasts (two), how many parts it has (one), then for each part its voice, its
          # tone, how many notes (two) and where they are (two).
          #
          # What each effect keeps while it plays is Effects' STATE_BYTES and two for each part, in
          # STATE_STRIDE bytes of STATES, so where is a shift of its number.
          #
          # What is awake. A frame has only so many cycles and most effects are quiet on most of
          # them, so a frame does not look at every effect to find that out. AWAKE lists the effects
          # asked for or sounding, highest rank first: how many, then for each its rank and its
          # number. An effect joins as it is asked for (rt_sfx_wake) and leaves when it has nothing
          # more to do (rt_sfx_sweep), so a frame's work follows what is sounding and not how many
          # effects the game has, and with nothing sounding a frame reads one byte.
          module EffectTable
            STATES = "rt sfx states"
            STATE_STRIDE = 16
            STATE_SHIFT = 4
            NOW = "rt sfx now"
            AWAKE = "rt sfx awake"
            AWAKE_ENTRY_BYTES = 2
            AWAKE_NUMBER = 1 # An entry's effect, after its rank

            # What NOW holds: the effect being played and what is read of it often.
            NUMBER = 0
            RANK = 1
            BANK = 2
            STATE_AT = 3 # Two bytes
            ROW_AT = 5 # Two bytes
            PART = 7
            CURSOR_AT = 8 # Two bytes
            # The effect asked for, the effect a walk has reached, and how far a walk over AWAKE has gone.
            ASKED_FOR = 10
            WALKED = 11
            AWAKE_AT = 12
            # How many entries a wake's asks have put on the end of AWAKE, out of rank order until
            # rt_sfx_sort_awake has run.
            PENDING = 13
            # The frame before which nothing of the effect being played is due, worked out as a pass
            # walks its parts (see NEXT_QUIET).
            NEXT_DUE = 14 # Two bytes
            # Whether an effect has finished since the last sweep of AWAKE. Finishing is the only
            # way an effect in AWAKE comes to have nothing to do, so a sweep with none finished
            # finds nothing to close up.
            FINISHED = 16
            NOW_BYTES = 17

            # What an effect keeps beside Effects' bytes: the frame before which it has nothing to
            # play, two bytes after the fourth part's cursor. An effect of more parts than that has
            # no room for it, and a game with one does without (see emit_quiet_frame).
            NEXT_QUIET = 13
            MOST_PARTS_WITH_NEXT_QUIET = (NEXT_QUIET - Effects::CURSORS) / 2

            # A row of "music_sfx_index", in view, by the effect's number.
            INDEX_BYTES = 6
            INDEX_RANK = 3
            INDEX_GROUP = 4
            INDEX_PRIORITY = 5

            ROW_TOTAL = 1
            ROW_PARTS = 3
            ROW_FIRST_PART = 4
            ROW_PART_BYTES = 6
            PART_COUNT = 2
            PART_NOTES = 4

            module_function

            def in_use?(memory) = memory.reserved?(STATES)

            def reserve(memory, effects)
              memory.reserve(Effects::HOLDERS, 4)
              memory.reserve(Effects::TUNE_RANK, 1)
              reserve_by_effect(memory, STATES, STATE_STRIDE * effects.length)
              memory.reserve(NOW, NOW_BYTES)
              reserve_by_effect(memory, AWAKE, 1 + (AWAKE_ENTRY_BYTES * effects.length))
            end

            # A place that grows with the number of effects. A game with a request list keeps it in
            # the sound program's own bank (Runtime::SoundBank), where its wakes and asks put it in
            # view. The states must be there. The rest go there while there is room, and else where
            # everything else is, which every bank reads. A game with no request list plays its
            # effects from the blank and keeps them all there. Each reader takes the address from
            # Memory, so it does not care which.
            def reserve_by_effect(memory, name, bytes)
              in_bank = DriverTimer.requests?(memory) && (name == STATES || memory.sound_bank_room?(bytes))
              return memory.reserve_in_sound_bank(name, bytes) if in_bank

              memory.reserve(name, bytes)
            end

            # +_by_rank+ is what Runtime::Effects takes in the same place: here AWAKE keeps the order.
            def emit(asm, memory, effects, _by_rank, slides: false, pans: false, fades: false, bytes: GBC::Music::NOTE_BYTES)
              keeps = effects.any?(&:keeps_voices)
              Effects.emit_claim(asm, memory, fades)
              Effects.emit_claim_keeping(asm, memory) if keeps
              Effects.emit_tune_rank(asm, memory)
              Effects.emit_note(asm, memory, slides, pans)
              emit_places(asm, memory)
              emit_sides(asm, memory)
              emit_sweep(asm, memory)
              quiet = effects.all? { |effect| effect.parts.length <= MOST_PARTS_WITH_NEXT_QUIET }
              emit_frame(asm, memory, quiet)
              emit_part(asm, memory, keeps, bytes, quiet)
              emit_finish(asm, memory, effects)
              emit_ask(asm, memory)
            end

            # The routines that return where things are, which everything below leans on.
            def emit_places(asm, memory)
              now = memory[NOW]
              asm.label("rt_sfx_index") # A = an effect: HL at its row of the index
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.add_hl(:hl)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.add_hl(:hl)
              asm.add_hl(:de)
              asm.load(:de, "music_sfx_index")
              asm.add_hl(:de)
              asm.ret

              # A shifted up by STATE_SHIFT across two bytes: a turn of the nibbles, then each half
              # masked.
              asm.label("rt_sfx_state") # A = an effect: HL at what it keeps
              raise "rt_sfx_state turns the nibbles of the number, which is a shift of four" unless STATE_SHIFT == 4

              emit_state_address(asm, memory)
              asm.ret

              # rt_sfx_asleep(A = an effect): Z when it is not asked for, stopping or running, and
              # HL left at its ASKED. Keeps BC.
              asm.label("rt_sfx_asleep")
              asm.call("rt_sfx_state")
              asm.load(:a, [:hli]) # ASKED
              asm.or_a([:hl]) # STOPPING
              asm.inc(:hl)
              asm.or_a([:hl]) # RUNNING
              asm.dec(:hl)
              asm.dec(:hl) # which touches no flag
              asm.ret

              asm.label("rt_sfx_state_now") # HL at what the effect being played keeps
              asm.load(:a, [now + STATE_AT])
              asm.load(:l, :a)
              asm.load(:a, [now + STATE_AT + 1])
              asm.load(:h, :a)
              asm.ret

              asm.label("rt_sfx_row_now") # HL at the row of the effect being played
              asm.load(:a, [now + ROW_AT])
              asm.load(:l, :a)
              asm.load(:a, [now + ROW_AT + 1])
              asm.load(:h, :a)
              asm.ret

              asm.label("rt_sfx_part_row") # HL at the row's entry for the part being played
              asm.load(:a, [now + PART])
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.add_hl(:hl)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.add_hl(:hl)
              asm.add_hl(:de)
              asm.load(:a, [now + ROW_AT])
              asm.load(:e, :a)
              asm.load(:a, [now + ROW_AT + 1])
              asm.load(:d, :a)
              asm.add_hl(:de)
              asm.load(:de, ROW_FIRST_PART)
              asm.add_hl(:de)
              asm.ret

              # rt_sfx_load(A = an effect): it is the effect being played, and its bank in view.
              asm.label("rt_sfx_load")
              asm.load([now + NUMBER], :a)
              asm.push(:af)
              asm.call("rt_sfx_state")
              asm.load(:a, :l)
              asm.load([now + STATE_AT], :a)
              asm.load(:a, :h)
              asm.load([now + STATE_AT + 1], :a)
              asm.pop(:af)
              asm.call("rt_sfx_index")
              asm.load(:a, [:hli])
              asm.load([now + ROW_AT], :a)
              asm.load(:a, [:hli])
              asm.load([now + ROW_AT + 1], :a)
              asm.load(:a, [:hli])
              asm.load([now + BANK], :a)
              asm.load(:b, :a)
              asm.load(:a, [:hl])
              asm.load([now + RANK], :a)
              asm.load(:a, :b)
              asm.select_rom_bank_unnoted
              asm.ret

              asm.label("rt_sfx_bank_back") # the game's bank in view again
              asm.load(:a, [memory[Music::BANK_NOTED]])
              asm.select_rom_bank_unnoted
              asm.ret
            end

            # HL at what effect A keeps. It is rt_sfx_state's work, and written in line where a
            # call to it would cost more than the sound of one effect can spare (emit_quiet_frame).
            def emit_state_address(asm, memory)
              asm.swap(:a)
              asm.load(:h, :a)
              asm.and_a(0xF0)
              asm.load(:l, :a)
              asm.load(:a, :h)
              asm.and_a(0x0F)
              asm.load(:h, :a)
              asm.load(:de, memory[STATES])
              asm.add_hl(:de)
            end

            # rt_sfx_above and rt_sfx_below, as Runtime::Effects says them, a walk over AWAKE. The
            # walk leaves the list as it is, and rt_sfx_below goes on into rt_sfx_sweep, which clears
            # it of whatever the two walks finished.
            def emit_sides(asm, memory)
              { "above" => :nc, "below" => :c }.each do |side, skip|
                asm.label("rt_sfx_#{side}")
                asm.load(:hl, memory[AWAKE])
                asm.load(:a, [:hli])
                asm.and_a(:a)
                asm.ret(:z)
                asm.load(:b, :a)
                asm.label("rt_sfx_#{side}_each")
                asm.load(:a, [:hli])
                asm.load(:c, :a)
                asm.load(:a, [:hli])
                asm.load(:e, :a)
                asm.load(:a, [memory[Effects::TUNE_RANK]])
                asm.cp_a(:c)
                asm.jump_relative(skip, "rt_sfx_#{side}_past")
                asm.push(:hl)
                asm.push(:bc)
                asm.load(:a, :e)
                asm.call("rt_sfx_frame")
                asm.pop(:bc)
                asm.pop(:hl)
                asm.label("rt_sfx_#{side}_past")
                asm.dec(:b)
                asm.jump_relative(:nz, "rt_sfx_#{side}_each")
                asm.ret if side == "above"
              end
            end

            # rt_sfx_sweep: AWAKE closed up over every effect with nothing left to do, which keeps
            # the rest in their order. It is only reached with something in the list.
            def emit_sweep(asm, memory)
              asm.label("rt_sfx_sweep")
              asm.load(:a, [memory[NOW] + FINISHED])
              asm.and_a(:a)
              asm.ret(:z)
              asm.xor_a(:a)
              asm.load([memory[NOW] + FINISHED], :a)
              asm.load(:hl, memory[AWAKE])
              asm.load(:a, [:hli])
              asm.load(:b, :a)
              asm.load(:c, 0) # how many stay
              asm.load(:d, :h) # DE = where the next to stay goes
              asm.load(:e, :l)
              asm.label("rt_sfx_sweep_each")
              asm.push(:de)
              asm.push(:hl)
              asm.inc(:hl)
              asm.load(:a, [:hl])
              asm.call("rt_sfx_asleep")
              asm.pop(:hl)
              asm.pop(:de)
              asm.jump_relative(:z, "rt_sfx_sweep_gone")
              asm.inc(:c)
              AWAKE_ENTRY_BYTES.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.jump_relative("rt_sfx_sweep_past")
              asm.label("rt_sfx_sweep_gone")
              AWAKE_ENTRY_BYTES.times { asm.inc(:hl) }
              asm.label("rt_sfx_sweep_past")
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_sfx_sweep_each")
              asm.load(:a, :c)
              asm.load([memory[AWAKE]], :a)
              asm.ret
            end

            # rt_sfx_frame(A = an effect in AWAKE): one frame of it, Runtime::Effects#emit_frame's.
            # A run of the cartridge reads the effect starting at rt_sfx_started, in A.
            def emit_frame(asm, memory, quiet)
              now = memory[NOW]
              asm.label("rt_sfx_frame")
              if quiet
                emit_quiet_frame(asm, memory)
                asm.label("rt_sfx_frame_loaded")
                asm.load(:a, [now + NUMBER])
              end
              asm.call("rt_sfx_load")
              asm.call("rt_sfx_frame_in_view")
              asm.jump("rt_sfx_bank_back")

              asm.label("rt_sfx_frame_in_view")
              asm.call("rt_sfx_state_now")
              asm.inc(:hl) # STOPPING
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_sfx_frame_not_stopped")
              asm.xor_a(:a)
              asm.load([:hl], :a)
              asm.call("rt_sfx_finish")
              asm.label("rt_sfx_frame_not_stopped")
              asm.call("rt_sfx_state_now")
              asm.load(:a, [:hl]) # ASKED
              EffectsAtOnce.emit_test_to_start(asm, memory)
              asm.jump_relative(:z, "rt_sfx_frame_sounding")
              if DriverTimer.counts?(memory)
                asm.call("rt_timer_may_start")
                asm.jump_relative(:nz, "rt_sfx_frame_starts")
                asm.call("rt_sfx_state_now")
                asm.jump_relative("rt_sfx_frame_sounding")
                asm.label("rt_sfx_frame_starts")
                asm.call("rt_sfx_state_now")
                asm.xor_a(:a)
              end
              asm.xor_a(:a)
              asm.load([:hli], :a)
              asm.inc(:hl)
              asm.load(:a, memory.reserved?(Music::EFFECTS_STARTING) ? Effects::STARTED_THIS_FRAME : 1)
              asm.load([:hli], :a) # RUNNING
              asm.xor_a(:a)
              (STATE_STRIDE - Effects::FRAME).times { asm.load([:hli], :a) }
              asm.load(:a, [now + NUMBER])
              asm.label("rt_sfx_started")
              asm.jump("rt_sfx_frame_play")
              asm.label("rt_sfx_frame_sounding")
              if DriverTimer.counts?(memory)
                asm.load(:a, [memory[DriverTimer::EFFECT_TICK]])
                asm.and_a(:a)
                asm.ret(:z)
              end
              asm.inc(:hl)
              asm.inc(:hl)
              Effects.emit_left_while_starting(asm, memory, "rt_sfx_frame_ticking") if memory.reserved?(Music::EFFECTS_STARTING)
              asm.load(:a, [:hli]) # RUNNING
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:b, [:hl]) # BC = its frame
              asm.call("rt_sfx_row_now")
              asm.inc(:hl) # ROW_TOTAL
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:d, [:hl])
              asm.load(:a, :b)
              asm.cp_a(:d)
              asm.jump_relative(:c, "rt_sfx_frame_play")
              asm.jump(:nz, "rt_sfx_finish")
              asm.load(:a, :c)
              asm.cp_a(:e)
              asm.jump(:nc, "rt_sfx_finish")
              asm.label("rt_sfx_frame_play")
              if quiet
                # Nothing is due before the effect's last frame, until a part says it is
                # (rt_sfx_part).
                asm.call("rt_sfx_row_now")
                asm.inc(:hl) # ROW_TOTAL
                asm.load(:a, [:hli])
                asm.load([now + NEXT_DUE], :a)
                asm.load(:a, [:hl])
                asm.load([now + NEXT_DUE + 1], :a)
              end
              asm.xor_a(:a)
              asm.load([now + PART], :a)
              asm.label("rt_sfx_frame_part")
              asm.call("rt_sfx_row_now")
              asm.load(:de, ROW_PARTS)
              asm.add_hl(:de)
              asm.load(:b, [:hl])
              asm.load(:a, [now + PART])
              asm.cp_a(:b)
              asm.jump_relative(:nc, "rt_sfx_frame_parts_done")
              asm.call("rt_sfx_part")
              asm.load(:hl, now + PART)
              asm.inc([:hl])
              asm.jump_relative("rt_sfx_frame_part")
              asm.label("rt_sfx_frame_parts_done")
              if quiet
                asm.call("rt_sfx_state_now")
                asm.load(:de, NEXT_QUIET)
                asm.add_hl(:de)
                asm.load(:a, [now + NEXT_DUE])
                asm.load([:hli], :a)
                asm.load(:a, [now + NEXT_DUE + 1])
                asm.load([:hl], :a)
              end
              asm.call("rt_sfx_state_now")
              asm.load(:de, Effects::FRAME)
              asm.add_hl(:de)
              asm.inc([:hl])
              asm.ret(:nz)
              asm.inc(:hl)
              asm.inc([:hl])
              asm.ret
            end

            # The first thing rt_sfx_frame does, for an effect that is sounding and has no note due:
            # add one to its frame and go, with no bank switched and its row not read. A retail
            # driver does the same for a channel between notes, a counter taken down and a return
            # (pret's pokered, audio/engine_1.asm, Audio1_UpdateMusic's per-channel loop, which
            # reads the channel's note delay and goes on to the next channel until the delay is
            # spent). Here the delay is the frame the effect is next due at, NEXT_QUIET of its
            # state, which the last full frame of the effect left (rt_sfx_frame_play, rt_sfx_part).
            # Any state but plainly sounding goes on to the full frame at rt_sfx_frame_loaded, with
            # the effect's number in NOW.
            def emit_quiet_frame(asm, memory)
              now = memory[NOW]
              asm.load([now + NUMBER], :a)
              emit_state_address(asm, memory)
              asm.load(:a, [:hli]) # ASKED
              asm.or_a([:hl]) # STOPPING
              asm.jump(:nz, "rt_sfx_frame_loaded")
              asm.inc(:hl)
              if DriverTimer.counts?(memory)
                asm.load(:a, [memory[DriverTimer::EFFECT_TICK]])
                asm.and_a(:a)
                asm.ret(:z)
              end
              if memory.reserved?(Music::EFFECTS_STARTING)
                asm.load(:a, [memory[Music::EFFECTS_STARTING]])
                asm.and_a(:a)
                asm.jump(:nz, "rt_sfx_frame_loaded")
              end
              asm.load(:a, [:hli]) # RUNNING, which is 1 when it is sounding with no start to be left
              asm.dec(:a)
              asm.jump(:nz, "rt_sfx_frame_loaded")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hl])
              asm.load(:d, :a) # DE = its frame
              asm.load(:bc, NEXT_QUIET - Effects::FRAME - 1)
              asm.add_hl(:bc)
              asm.load(:a, :e)
              asm.sub_a([:hl])
              asm.inc(:hl)
              asm.load(:a, :d)
              asm.sbc_a([:hl])
              asm.jump(:nc, "rt_sfx_frame_loaded") # its frame is the one it is due at, or past it
              asm.load(:bc, 0x10000 - (NEXT_QUIET + 1 - Effects::FRAME))
              asm.add_hl(:bc)
              asm.inc([:hl])
              asm.ret(:nz)
              asm.inc(:hl)
              asm.inc([:hl])
              asm.ret
            end

            # rt_sfx_part: the part being played: its next note, if this is its frame, the part moved
            # on past it and the note played if the voice is the effect's to take
            # (Runtime::Effects#emit_effect_part). A holds the bank as the note goes to rt_sfx_note,
            # which is how a run of the cartridge tells two banks' notes at one address apart.
            def emit_part(asm, memory, keeps, bytes, quiet)
              now = memory[NOW]
              asm.label("rt_sfx_part")
              asm.call("rt_sfx_state_now")
              asm.load(:a, [now + PART])
              asm.add_a(:a)
              asm.add_a(Effects::CURSORS)
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.add_hl(:de)
              asm.load(:a, :l)
              asm.load([now + CURSOR_AT], :a)
              asm.load(:a, :h)
              asm.load([now + CURSOR_AT + 1], :a)
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:d, [:hl]) # DE = which note is next
              asm.push(:de)
              asm.call("rt_sfx_part_row")
              asm.pop(:de)
              PART_COUNT.times { asm.inc(:hl) }
              asm.load(:a, [:hli])
              asm.cp_a(:e)
              asm.jump_relative(:nz, "rt_sfx_part_more")
              asm.load(:a, [:hl])
              asm.cp_a(:d)
              asm.ret(:z) # no more notes
              asm.label("rt_sfx_part_more")
              asm.push(:de) # rt_sfx_part_row takes DE, and the next note's number is in it
              asm.call("rt_sfx_part_row")
              asm.load(:de, PART_NOTES)
              asm.add_hl(:de)
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:b, [:hl]) # BC = where its notes are
              asm.pop(:hl)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.push(:bc)
              Music.emit_times_note_bytes(asm, bytes)
              asm.pop(:de)
              asm.add_hl(:de) # HL = the note
              asm.push(:hl)
              asm.call("rt_sfx_state_now")
              asm.load(:de, Effects::FRAME)
              asm.add_hl(:de)
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:d, [:hl]) # DE = the effect's frame
              asm.pop(:hl)
              if quiet
                asm.load(:a, [:hli])
                asm.load(:c, :a)
                asm.load(:a, [:hli])
                asm.load(:b, :a) # BC = the note's frame
                asm.load(:a, :e)
                asm.cp_a(:c)
                asm.jump_relative(:nz, "rt_sfx_part_later")
                asm.load(:a, :d)
                asm.cp_a(:b)
                asm.jump_relative(:nz, "rt_sfx_part_later")
              else
                asm.load(:a, :e)
                asm.cp_a([:hl])
                asm.ret(:nz)
                asm.inc(:hl)
                asm.load(:a, :d)
                asm.cp_a([:hl])
                asm.ret(:nz)
                asm.inc(:hl)
              end
              asm.push(:hl) # the note, past its frame
              asm.load(:a, [now + CURSOR_AT])
              asm.load(:l, :a)
              asm.load(:a, [now + CURSOR_AT + 1])
              asm.load(:h, :a)
              asm.inc([:hl])
              asm.jump_relative(:nz, "rt_sfx_part_counted")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.label("rt_sfx_part_counted")
              if quiet
                asm.xor_a(:a) # a note plays here, so the next frame is looked at in full
                asm.load([now + NEXT_DUE], :a)
                asm.load([now + NEXT_DUE + 1], :a)
              end
              asm.call("rt_sfx_part_row")
              part = memory[Music::PART]
              asm.load(:a, [:hli])
              asm.load([part], :a)
              asm.load(:a, [:hl])
              asm.load([part + 1], :a)
              if keeps
                asm.call("rt_sfx_row_now")
                asm.load(:a, [:hl])
                asm.load(:b, :a)
              end
              asm.pop(:hl)
              asm.load(:a, [now + RANK])
              asm.load(:c, :a)
              if keeps
                asm.load(:a, :b)
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_sfx_part_claims")
                asm.call("rt_claim_keeping")
                asm.jump_relative("rt_sfx_part_claimed")
                asm.label("rt_sfx_part_claims")
              end
              asm.call("rt_claim")
              asm.label("rt_sfx_part_claimed") if keeps
              asm.ret(:c)
              asm.load(:a, [now + BANK])
              asm.jump("rt_sfx_note")
              emit_part_later(asm, memory) if quiet
            end

            # rt_sfx_part_later: the part's next note is not at this frame (BC = its frame, DE = the
            # effect's). One after this frame is what the effect is next due at when it is the
            # soonest, so NEXT_DUE keeps the least of them; one before it can never be played, as
            # the full frame's equality test says, and holds nothing back.
            def emit_part_later(asm, memory)
              now = memory[NOW]
              asm.label("rt_sfx_part_later")
              asm.load(:a, :c)
              asm.sub_a(:e)
              asm.load(:a, :b)
              asm.sbc_a(:d)
              asm.ret(:c)
              asm.load(:hl, now + NEXT_DUE)
              asm.load(:a, :c)
              asm.sub_a([:hl])
              asm.inc(:hl)
              asm.load(:a, :b)
              asm.sbc_a([:hl])
              asm.ret(:nc)
              asm.load([:hl], :b)
              asm.dec(:hl)
              asm.load([:hl], :c)
              asm.ret
            end

            # rt_sfx_finish: the effect being played is over, and every voice it still holds goes
            # quiet and is nobody's (Runtime::Effects#emit_finish). A voice two parts share is
            # let go once, since the second time nobody holds it at this rank. A run of the cartridge
            # reads each voice let go at rt_sfx_free, the effect in B and the voice in C.
            def emit_finish(asm, memory, effects)
              now = memory[NOW]
              holders = memory[Effects::HOLDERS]
              asm.label("rt_sfx_finish")
              asm.load(:a, 1)
              asm.load([now + FINISHED], :a)
              asm.call("rt_sfx_state_now")
              asm.inc(:hl)
              asm.inc(:hl)
              asm.xor_a(:a)
              asm.load([:hl], :a) # RUNNING
              asm.load([now + PART], :a)
              EffectsAtOnce.emit_admission_due(asm, memory)
              asm.label("rt_sfx_finish_part")
              asm.call("rt_sfx_row_now")
              asm.load(:de, ROW_PARTS)
              asm.add_hl(:de)
              asm.load(:b, [:hl])
              asm.load(:a, [now + PART])
              asm.cp_a(:b)
              asm.ret(:nc)
              asm.call("rt_sfx_part_row")
              asm.load(:c, [:hl]) # the voice
              asm.load(:a, :c)
              asm.dec(:a)
              asm.add_a(holders & 0xFF)
              asm.load(:l, :a)
              asm.load(:a, holders >> 8)
              asm.adc_a(0)
              asm.load(:h, :a)
              asm.load(:a, [now + RANK])
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_sfx_finish_kept")
              asm.xor_a(:a)
              asm.load([:hl], :a)
              asm.load(:a, [now + NUMBER])
              asm.load(:b, :a)
              asm.label("rt_sfx_free")
              asm.call("rt_sfx_silence")
              asm.label("rt_sfx_finish_kept")
              asm.load(:hl, now + PART)
              asm.inc([:hl])
              asm.jump("rt_sfx_finish_part")

              asm.label("rt_sfx_silence") # C = a voice
              effects.flat_map { |effect| effect.parts.map(&:voice) }.uniq.sort.each do |voice|
                asm.load(:a, :c)
                asm.cp_a(voice)
                asm.jump(:nz, "rt_sfx_silence_not_#{voice}")
                Music.emit_silence(asm, memory, voice)
                asm.ret
                asm.label("rt_sfx_silence_not_#{voice}")
              end
              asm.ret
            end

            # rt_sfx_ask(A = an effect) and rt_sfx_now, Runtime::Effects#emit_ask's, in the
            # frame's interrupt held off. rt_sfx_decide sees to the effect's group and, unless it
            # is not to be played, answers with no carry and the effect marked asked for.
            def emit_ask(asm, memory)
              requests = DriverTimer.requests?(memory)
              requests ? emit_timer_ask(asm, memory) : emit_blank_ask(asm, memory)

              emit_decide(asm, memory, requests)
              emit_wake(asm, memory)
              emit_start_here(asm, memory)
              emit_sort_awake(asm, memory) if requests
            end

            def emit_blank_ask(asm, memory)
              asm.label("rt_sfx_ask")
              asm.di
              asm.call("rt_sfx_decide")
              asm.reti

              asm.label("rt_sfx_now")
              asm.di
              asm.call("rt_sfx_decide")
              asm.jump_relative(:nc, "rt_sfx_now_starts")
              asm.reti
              asm.label("rt_sfx_now_starts")
              Clips.emit_timer_let_in_around(asm, memory) { asm.call("rt_sfx_start_here") }
              asm.reti
            end

            # ...and on a driver's timer: the asking goes on the program's list, and a wake decides
            # it (rt_sfx_ask_apply, the effect in E). One asked for `this_frame: true` has the whole
            # list acted on first, and starts whether or not this is a tick.
            def emit_timer_ask(asm, memory)
              memory.in_game_view do
                asm.label("rt_sfx_ask")
                asm.load(:c, :a)
                asm.load(:b, DriverTimer::EFFECT)
                asm.di
                asm.call("rt_timer_send")
                asm.reti

                asm.label("rt_sfx_now")
                asm.load(:c, :a)
                if DriverTimer.stamps_calls?(memory)
                  emit_timer_effect_call(asm, memory)
                else
                  asm.di
                  emit_timer_effect_here(asm, memory)
                end
              end

              asm.label("rt_sfx_ask_apply")
              asm.load(:a, :e)
              asm.jump("rt_sfx_decide")
            end

            # rt_sfx_now where calls are stamped (DriverTimer#emit_call_made), C the effect: heard
            # from the moment of the call, and started by a wake.
            def emit_timer_effect_call(asm, memory)
              DriverTimer.emit_call(asm, memory) do
                asm.call("rt_timer_call_level")
                asm.load(:b, DriverTimer::EFFECT)
                asm.call(DriverTimer.call_send_of(memory))
                asm.call(:z, "rt_timer_call_made")
              end
            end

            # rt_sfx_now where the effect starts at the call, the list acted on first.
            def emit_timer_effect_here(asm, memory)
              SoundBank.around(asm, memory) do # start_here walks what the effects keep
                asm.push(:bc)
                asm.call("rt_timer_drain_all") # makes room for it
                asm.pop(:bc)
                asm.load(:b, DriverTimer::EFFECT)
                asm.call("rt_timer_send")
                asm.call("rt_timer_drain_all")
                unless DriverTimer.blank?(memory)
                  asm.load(:a, 1)
                  asm.load([memory[DriverTimer::EFFECT_TICK]], :a)
                end
                # rt_sfx_start_here walks AWAKE, and the effect asked for may have been held back.
                # The ones put back with it are held back again on the next wake.
                asm.call("rt_sfx_admit_rejoin") if EffectsAtOnce.any?(memory)
                if DriverTimer.blank?(memory) # a recording's samples go on, as in a game with no list
                  Clips.emit_timer_let_in_around(asm, memory) { asm.call("rt_sfx_start_here") }
                else
                  asm.call("rt_sfx_start_here")
                end
              end
              asm.reti
            end

            # The one of its group sounding is asked for or running, so it is awake: the walk is over
            # AWAKE, not over every effect, and costs what is sounding, however many effects the game
            # declares. No two of a group are asked for or running and not stopping at once, so the
            # order of the walk does not change which it finds.
            def emit_decide(asm, memory, requests)
              now = memory[NOW]
              asm.label("rt_sfx_decide")
              asm.load([now + ASKED_FOR], :a)
              asm.call("rt_sfx_index")
              asm.load(:de, INDEX_GROUP)
              asm.add_hl(:de)
              asm.load(:b, [:hl]) # B = its group
              asm.inc(:hl)
              asm.load(:c, [:hl]) # C = its priority
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_sfx_decide_asked")
              asm.xor_a(:a)
              asm.load([now + AWAKE_AT], :a)
              asm.label("rt_sfx_decide_each")
              asm.load(:a, [now + AWAKE_AT])
              asm.load(:hl, memory[AWAKE])
              asm.cp_a([:hl])
              asm.jump_relative(:nc, "rt_sfx_decide_asked")
              # HL = that entry's effect: past AWAKE's count, the place's entries, and the entry's rank.
              # Must change with AWAKE_ENTRY_BYTES: the place is doubled with one add.
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.add_hl(:hl)
              asm.load(:de, memory[AWAKE] + 1 + AWAKE_NUMBER)
              asm.add_hl(:de)
              asm.load(:a, [:hl])
              asm.load([now + WALKED], :a)
              asm.call("rt_sfx_index")
              asm.load(:de, INDEX_GROUP)
              asm.add_hl(:de)
              asm.load(:a, [:hl])
              asm.cp_a(:b)
              asm.jump_relative(:nz, "rt_sfx_decide_next")
              asm.load(:a, [now + WALKED])
              asm.call("rt_sfx_state")
              asm.load(:a, [:hli]) # ASKED
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_sfx_decide_current")
              asm.load(:a, [:hli]) # STOPPING
              asm.load(:e, :a)
              asm.load(:a, [:hl]) # RUNNING
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_sfx_decide_next")
              asm.load(:a, :e)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_sfx_decide_current")
              asm.label("rt_sfx_decide_next")
              asm.load(:hl, now + AWAKE_AT)
              asm.inc([:hl])
              asm.jump_relative("rt_sfx_decide_each")
              # The one of its group sounding: of higher priority, it keeps on and carry marks it.
              asm.label("rt_sfx_decide_current")
              asm.load(:a, [now + WALKED])
              asm.call("rt_sfx_index")
              asm.load(:de, INDEX_PRIORITY)
              asm.add_hl(:de)
              asm.load(:a, :c)
              asm.cp_a([:hl])
              asm.ret(:c)
              asm.load(:a, [now + WALKED])
              asm.call("rt_sfx_state")
              asm.xor_a(:a)
              asm.load([:hli], :a) # ASKED
              asm.load(:a, 1)
              asm.load([:hl], :a) # STOPPING
              asm.label("rt_sfx_decide_asked")
              asm.load(:a, [now + ASKED_FOR])
              asm.call("rt_sfx_asleep")
              asm.load(:c, :a)
              asm.load(:a, 1)
              asm.load([:hl], :a) # ASKED
              EffectsAtOnce.emit_admission_due(asm, memory)
              asm.load(:a, :c)
              asm.and_a(:a) # no carry
              asm.ret(:nz) # it was awake, so it is in AWAKE
              # ...and on, with carry clear, to where the effect joins AWAKE: with a request list a
              # wake decides every ask in turn, so each is put on the end in constant time and
              # rt_sfx_sort_awake puts them in rank order once; with none, in its place at the call.
              asm.jump("rt_sfx_append") if requests
            end

            # rt_sfx_wake: the effect asked for joins AWAKE in its place by rank. The new entry walks
            # down the list, changing places with each entry of lower rank it meets, and the entry
            # it is carrying at the end takes the free place. No two effects share a rank.
            def emit_wake(asm, memory)
              now = memory[NOW]
              asm.label("rt_sfx_wake")
              asm.load(:a, [now + ASKED_FOR])
              asm.call("rt_sfx_index")
              asm.load(:de, INDEX_RANK)
              asm.add_hl(:de)
              asm.load(:e, [:hl]) # D, E = the entry being carried: its number and rank
              asm.load(:a, [now + ASKED_FOR])
              asm.load(:d, :a)
              asm.load(:hl, memory[AWAKE])
              asm.load(:b, [:hl])
              asm.inc([:hl])
              asm.inc(:hl)
              asm.label("rt_sfx_wake_each")
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_sfx_wake_place")
              asm.load(:a, [:hl])
              asm.cp_a(:e)
              asm.jump_relative(:nc, "rt_sfx_wake_past")
              asm.load([:hl], :e)
              asm.load(:e, :a)
              asm.inc(:hl)
              asm.load(:a, [:hl])
              asm.load([:hl], :d)
              asm.load(:d, :a)
              asm.dec(:hl)
              asm.label("rt_sfx_wake_past")
              AWAKE_ENTRY_BYTES.times { asm.inc(:hl) }
              asm.dec(:b)
              asm.jump_relative("rt_sfx_wake_each")
              asm.label("rt_sfx_wake_place")
              asm.load([:hl], :e)
              asm.inc(:hl)
              asm.load([:hl], :d)
              asm.ret # A is 0, carry clear
            end

            # rt_sfx_append (with a request list): the effect asked for goes on the end of AWAKE,
            # out of rank order, and PENDING counts it. The group walk of rt_sfx_decide does not
            # care about the order. Carry is clear and A is 0 as rt_sfx_wake leaves them.
            #
            # rt_sfx_sort_awake: once a wake has acted on its requests, the PENDING entries are
            # put in their places by rank, each as rt_sfx_wake does.
            #
            # A retail Game Boy sound driver takes a request with a store and works out what to
            # play when its driver next runs: pret's pokered asks for a sound with one
            # `ld [wNewSoundID], a` (home/audio.asm, PlayMusic and PlayDefaultMusicCommon), and
            # PlaySound reads wNewSoundID and hands it to Audio1_PlaySound (audio/engine_1.asm),
            # which stores it in wSoundID and, for an effect, walks the effect's channels
            # (.sfxChannelLoop) comparing its ID with the one in wChannelSoundIDs for each. This
            # is the same split: the ask a constant-time mark, and the work done when the driver
            # runs. Unlike that driver, which holds one request and plays the better one per
            # channel, every ask here must still start and be logged, as the interpreter's player
            # does.
            def emit_sort_awake(asm, memory)
              now = memory[NOW]
              awake = memory[AWAKE]
              asm.label("rt_sfx_append")
              asm.load(:hl, awake)
              asm.load(:a, [:hl])
              asm.inc([:hl])
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.add_hl(:hl)
              asm.load(:de, awake + 1)
              asm.add_hl(:de)
              asm.push(:hl)
              asm.load(:a, [now + ASKED_FOR])
              asm.call("rt_sfx_index")
              asm.load(:de, INDEX_RANK)
              asm.add_hl(:de)
              asm.load(:a, [:hl])
              asm.load(:e, :a)
              asm.load(:a, [now + ASKED_FOR])
              asm.load(:d, :a)
              asm.pop(:hl)
              asm.load([:hl], :e)
              asm.inc(:hl)
              asm.load([:hl], :d)
              asm.load(:hl, now + PENDING)
              asm.inc([:hl])
              asm.xor_a(:a)
              asm.ret

              asm.label("rt_sfx_sort_awake")
              asm.load(:a, [now + PENDING])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:b, :a)
              asm.xor_a(:a)
              asm.load([now + PENDING], :a)
              asm.load(:a, [now + ASKED_FOR]) # which rt_sfx_start_here reads
              asm.push(:af)
              asm.load(:hl, awake)
              asm.load(:a, [:hl])
              asm.sub_a(:b)
              asm.load([:hl], :a) # the entries in order
              asm.label("rt_sfx_sort_each")
              asm.load(:hl, awake)
              asm.load(:a, [:hl])
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.add_hl(:hl)
              asm.load(:de, awake + 1 + AWAKE_NUMBER)
              asm.add_hl(:de)
              asm.load(:a, [:hl])
              asm.load([now + ASKED_FOR], :a)
              asm.push(:bc)
              asm.call("rt_sfx_wake")
              asm.pop(:bc)
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_sfx_sort_each")
              asm.pop(:af)
              asm.load([now + ASKED_FOR], :a)
              asm.ret
            end

            # Runtime::Effects#emit_start_here: every effect awake in rank order, the one asked for
            # taking its first frame and every other waiting to be stopped stopped.
            def emit_start_here(asm, memory)
              now = memory[NOW]
              asm.label("rt_sfx_start_here")
              asm.load(:hl, memory[AWAKE])
              asm.load(:a, [:hli])
              asm.load(:b, :a)
              asm.label("rt_sfx_start_each")
              asm.inc(:hl)
              asm.load(:a, [:hli])
              asm.push(:hl)
              asm.push(:bc)
              asm.load(:hl, now + ASKED_FOR)
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_sfx_start_other")
              asm.call("rt_sfx_frame")
              asm.jump_relative("rt_sfx_start_past")
              asm.label("rt_sfx_start_other")
              asm.load([now + WALKED], :a)
              asm.call("rt_sfx_state")
              asm.inc(:hl) # STOPPING
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_sfx_start_past")
              asm.xor_a(:a)
              asm.load([:hl], :a)
              asm.load(:a, [now + WALKED])
              asm.call("rt_sfx_load")
              asm.call("rt_sfx_finish")
              asm.call("rt_sfx_bank_back")
              asm.label("rt_sfx_start_past")
              asm.pop(:bc)
              asm.pop(:hl)
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_sfx_start_each")
              asm.jump("rt_sfx_sweep")
            end
          end
        end
      end
    end
  end
end
