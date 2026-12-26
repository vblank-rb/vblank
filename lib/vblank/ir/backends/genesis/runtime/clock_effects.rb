# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # The sound effects on the Z80 (test build only, with
          # ClockDriver.with_clock_driver_built's +holds_voices+: a game that has sound effects),
          # what Reference::Player does for them:
          #
          # * +request_effect+ (:effect_request): an effect asked for, and, where it is in a group,
          # the one of its group that is sounding or asked for already cut off, or this one not
          # played when it has a lower priority;
          # * +timer_wake+'s effects: a pass over the effects that outrank the song before the song
          # walks, and one over the rest after it (:effects_pass). An effect asked for starts
          # on this wake, one that is cut off is let go of, and on a tick of the effects' count
          # every effect sounding walks one tick of its parts;
          # * +finish_effect+ (:effect_finish): the voices an effect holds go quiet and free.
          #
          # ### The order of a wake
          #
          # The effects above the song step their parts (each part's chip writes), then the song
          # steps its
          # parts, then the effects' notes are read on and logged, and then the song's: the chip
          # writes of
          # a wake all come before its bookkeeping (as they do for a song's parts alone), and the
          # log is in
          # the interpreter's order, which an effect outranking the song comes first in.
          #
          # An effect's parts are channel records walked by the code that walks a song's
          # (ClockPlayer :part_step), from EFFECT_CHANNEL_BASE. Each effect keeps a few bytes of
          # state (ClockPlayer::EFFECT_STATE); everything else about it is in the cartridge's table
          # (Z80SongTable's effect entries), read when it is asked for, started or finished, which
          # are the times a game's effect costs the Z80 more than a note.
          module ClockEffects
            P = ClockPlayer
            Table = Z80SongTable

            module_function

            # The routines. +plan+ is the sound wake plan (IR::Backends::SoundWakePlan) of the game:
            # how its effects are counted.
            def emit(z, plan)
              raise Z80::Error, "sound effects and the music volume share the player memory the effects take" if P.level?

              emit_count(z, plan)
              emit_request(z)
              emit_entry(z)
              emit_passes(z, plan.effects_at_once)
              emit_frame(z, plan.effects_at_once)
              emit_start(z)
              emit_finish(z, plan.effects_at_once)
              emit_channel_walks(z)
            end

            # :effects_count, once a wake after the song's count
            # (Reference::Player#step_tempo_counts): EFFECT_TICK one where the effects' count comes
            # round. On the song's tempo the effects tick with the song; a step of a whole count or
            # more ticks every wake.
            def emit_count(z, plan)
              z.label :effects_init
              z.xor_a :a
              z.load [P::LOOP_COUNT], :a
              z.label :effects_init_next
              z.load :a, [P::LOOP_COUNT]
              z.load :e, Table::EFFECT_GROUP_AT
              z.call :effect_entry_open
              P.emit_fetch(z)
              z.cp_a Table::EFFECT_LAST_GROUP
              z.jump_relative :z, :effects_init_counted
              z.load :d, :a
              P.emit_fetch(z)
              z.load :e, :a
              z.load :a, [P::LOOP_COUNT]
              z.call :effect_traits
              z.load [:hl], :d
              z.inc :l
              z.load [:hl], :e
              z.load :a, [P::LOOP_COUNT]
              z.inc :a
              z.load [P::LOOP_COUNT], :a
              z.cp_a P::EFFECT_CHANNELS
              z.jump_relative :nz, :effects_init_next
              z.label :effects_init_counted
              z.load :a, [P::LOOP_COUNT]
              z.load [P::EFFECTS_TOTAL], :a
              z.ret
              z.label :effects_init_open
              z.call :rom_open
              z.call :effects_init
              z.jump :rom_close
              z.label :effect_traits
              z.add_a :a
              z.add_a P::EFFECT_TRAITS & 0xFF
              z.load :l, :a
              z.load :h, P::EFFECT_TRAITS >> 8
              z.ret
              z.label :effects_count
              # The effects' place in the table and which are in a group are read on the first wake,
              # so that the first effect asked for does not wait for them.
              z.load :hl, [P::EFFECTS_BASE]
              z.load :a, :h
              z.or_a :l
              z.call :z, :effects_init
              if plan.on_song_tempo
                z.load :a, [P::TICK]
                z.load [P::EFFECT_TICK], :a
                z.ret
              elsif plan.effect_step >= IR::Tunes::CLOCK_MODULUS
                z.load :a, 1
                z.load [P::EFFECT_TICK], :a
                z.ret
              else
                z.xor_a :a
                z.load [P::EFFECT_TICK], :a
                z.load :hl, [P::EFFECT_TEMPO_COUNT]
                z.load :de, plan.effect_step
                z.add_hl :de
                z.load [P::EFFECT_TEMPO_COUNT], :hl
                z.ret :nc
                z.load :a, 1
                z.load [P::EFFECT_TICK], :a
                z.ret
              end
            end

            # :effect_request, A the effect asked for as the table numbers it (from 1), taken from
            # the request ring (HL and BC are pushed by :take_player_command, which this goes on to
            # the end of). An effect of a group: the first effect of its group that is asked for or
            # sounding (and not already cut off) is looked for; if there is one of a higher priority
            # the asked effect is not played, and otherwise the one found is cut off (STOPPING), at
            # the wake. Reference::Player#request_effect.
            def emit_request(z)
              z.label :effect_request
              z.dec :a
              z.load [P::EFFECT_INDEX], :a
              z.load :hl, [P::EFFECTS_BASE]
              z.load :a, :h
              z.or_a :l
              z.call :z, :effects_init_open
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_traits
              z.load :a, [:hl]
              z.or_a :a
              z.jump_relative :z, :effect_asked
              z.load :d, :a # the asked effect's group
              z.inc :l
              z.load :e, [:hl] # and priority
              z.load :c, 0
              z.load :hl, P::EFFECT_STATE
              z.label :effect_scan
              z.load :a, :c
              z.cp_a P::EFFECT_CHANNELS
              z.jump_relative :z, :effect_asked
              z.load :a, [:hl]
              z.rrca
              z.jump_relative :c, :effect_scan_pending # asked
              z.and_a 3
              z.cp_a 1 # sounding and not cut off
              z.jump_relative :nz, :effect_scan_next
              z.label :effect_scan_pending
              z.load :a, :c
              z.call :effect_traits
              z.load :a, [:hl]
              z.cp_a :d
              z.jump_relative :z, :effect_scan_group
              z.load :a, :c
              z.call :effect_state
              z.jump_relative :effect_scan_next
              z.label :effect_scan_group
              z.inc :l
              z.load :a, :e
              z.cp_a [:hl]
              z.jump_relative :c, :effect_refused # a lower priority than the one sounding
              z.load :a, :c
              z.call :effect_state
              z.res P::ASKED_BIT, [:hl]
              z.set P::STOPPING_BIT, [:hl]
              z.jump_relative :effect_asked
              z.label :effect_scan_next
              z.load :a, :l
              z.add_a P::EFFECT_STATE_BYTES
              z.load :l, :a
              z.inc :c
              z.jump_relative :effect_scan
              z.label :effect_asked
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_state
              z.set P::ASKED_BIT, [:hl]
              z.load :a, 1
              z.load [P::EFFECTS_ACTIVE], :a
              z.label :effect_refused
              z.jump :player_command_done
            end

            # HL the state of effect A, as :effect_state gives it, in line where a call and return
            # cost more than the instructions. Spoils A.
            def emit_state_address(z)
              z.add_a :a
              z.add_a :a
              z.add_a P::EFFECT_STATE & 0xFF
              z.load :l, :a
              z.load :h, P::EFFECT_STATE >> 8
            end

            # :effect_state, A an effect: HL its state (EFFECT_STATE_BYTES each). Spoils A.
            # :effect_entry_open, A an effect and E a field of its entry (Z80SongTable's
            # EFFECT_*_AT): the table opened there, as :table_open leaves it. Spoils A, DE, HL, BC.
            # :effect_logged, the two bytes there (a log entry's number) put in the sound log, HL
            # and BC left on the byte after.
            def emit_entry(z)
              z.label :effect_state
              z.add_a :a
              z.add_a :a
              z.add_a P::EFFECT_STATE & 0xFF
              z.load :l, :a
              z.load :h, P::EFFECT_STATE >> 8
              z.ret
              z.label :effect_entry_open
              z.push :de
              z.push :af
              z.load :de, [P::EFFECTS_BASE]
              z.load :a, :d
              z.or_a :e
              z.jump_relative :nz, :effect_entry_known
              z.load :de, Table::EFFECTS_PLACE_AT
              z.call :table_open
              P.emit_fetch(z)
              z.load :e, :a
              P.emit_fetch(z)
              z.load :d, :a
              z.load [P::EFFECTS_BASE], :de
              z.label :effect_entry_known
              z.pop :af
              z.load :l, :a
              z.load :h, 0
              6.times { z.add_hl :hl } # the entry is 64 bytes
              z.add_hl :de
              z.pop :de # E the field's place
              z.load :d, 0
              z.add_hl :de
              z.ex_de_hl
              z.jump :table_open
              if ClockDriver.logs_sound?
                z.label :effect_logged
                P.emit_fetch(z)
                z.load :e, :a
                P.emit_fetch(z)
                z.load :d, :a
                z.push :hl
                z.push :bc
                z.call :log_entry
                z.pop :bc
                z.pop :hl
                z.ret
              end
            end

            # :effects_pass_above and :effects_pass_below, one side of the song on a wake: each
            # effect with something to do is walked (:effect_frame) in the order of the effects,
            # highest rank first. The effects that outrank the song are the first of them
            # (EFFECTS_ABOVE, which the song's head says; all of them where no song plays). An
            # effect has something to do when it is asked for or cut off, or is sounding on a wake
            # that is a tick of the effects' count (Reference::Player#walk_effects_on_wake). The
            # second pass leaves EFFECTS_ACTIVE nought when none has anything left.
            def emit_passes(z, limit)
              z.label :effects_pass_above
              emit_room_counted(z, limit) if limit
              z.load :a, [P::EFFECTS_TOTAL]
              z.load :b, :a
              z.load :a, [P::PLAYING]
              z.or_a :a
              z.jump_relative :z, :effects_pass_above_all
              z.load :a, [P::EFFECTS_ABOVE]
              z.load :b, :a
              z.label :effects_pass_above_all
              z.load :c, 0
              z.jump_relative :effects_pass
              z.label :effects_pass_below
              emit_passes_due(z)
              z.load :a, [P::EFFECTS_TOTAL]
              z.load :b, :a
              z.load :c, :a
              z.load :a, [P::PLAYING]
              z.or_a :a
              z.jump_relative :z, :effects_pass_below_none
              z.load :a, [P::EFFECTS_ABOVE]
              z.load :c, :a
              z.label :effects_pass_below_none
              z.call :effects_pass
              z.call :effects_finish_pending
              # Only the game's own effects have a state to look at, not every one the player has
              # room for.
              z.load :hl, P::EFFECT_STATE
              z.load :de, P::EFFECT_STATE_BYTES
              z.load :a, [P::EFFECTS_TOTAL]
              z.load :b, :a
              z.load :c, 0
              z.label :effects_pass_active
              z.load :a, [:hl]
              z.and_a 7
              z.or_a :c
              z.load :c, :a
              z.add_hl :de
              z.decrement_jump_not_zero :effects_pass_active
              z.load :a, :c
              z.load [P::EFFECTS_ACTIVE], :a
              z.ret
              z.label :effects_pass
              z.load :a, :b
              z.load [P::EFFECT_END], :a
              z.load :a, :c
              emit_state_address(z)
              z.load :de, P::EFFECT_STATE_BYTES
              z.label :effects_pass_next
              z.load :a, [P::EFFECT_END]
              z.cp_a :c
              z.ret :z
              z.load :a, [:hl]
              z.and_a 7
              z.jump_relative :z, :effects_pass_skip
              z.and_a 1 << P::ASKED_BIT | 1 << P::STOPPING_BIT
              z.jump_relative :nz, :effects_pass_visit
              z.load :a, [P::EFFECT_TICK]
              z.or_a :a
              z.jump_relative :z, :effects_pass_skip
              z.label :effects_pass_visit
              z.load :a, :c
              z.load [P::EFFECT_INDEX], :a
              z.call :effect_frame
              z.load :a, [P::EFFECT_INDEX]
              z.load :c, :a
              z.call :effect_state
              z.load :de, P::EFFECT_STATE_BYTES
              z.label :effects_pass_skip
              z.add_hl :de
              z.inc :c
              z.jump_relative :effects_pass_next
            end

            # The pass below the song begins by asking whether it has anything to do: an effect
            # asked for or cut off (bit 0 and bit 2 of EFFECTS_ACTIVE, which :effect_request sets
            # and :effects_pass_active counts), or a tick of the effects, when the sounding ones
            # walk a tick and one may run its length. Otherwise it returns at once, so a wake in the
            # middle of a long effect costs two compares and not a visit to every effect. A pass
            # that does run ends by counting the effects again (:effects_pass_active), so the asked
            # ones it started are not asked on the next wake. The pass above the song has no such
            # look: it comes before the song's notes are written, which a look would put off.
            # Spoils A.
            def emit_passes_due(z)
              z.load :a, [P::EFFECT_TICK]
              z.or_a :a
              z.jump_relative :nz, :effects_due_below
              z.load :a, [P::EFFECTS_ACTIVE]
              z.and_a 1 << P::ASKED_BIT | 1 << P::STOPPING_BIT
              z.ret :z
              z.label :effects_due_below
            end

            # In a game that limits its effects (`effects_at_once:`): the room for starts this wake,
            # counted as the wake begins (Reference::Player#within_effects_at_once counts the
            # effects sounding before any of the wake's ends or starts, so an effect that ends on
            # this wake does not make room for one that starts on it).
            def emit_room_counted(z, limit)
              z.load :hl, P::EFFECTS_FREE
              z.load :a, limit
              z.sub_a [:hl]
              z.inc :l
              z.load [:hl], :a
            end

            # HL the state of an effect asked for. One that sounds already starts over, and one of a
            # group is never held, and neither takes room. Any other waits (stays asked for, and
            # the pass leaves it) where this wake has no room, and takes one of the room where it
            # has.
            def emit_start_needs_room(z)
              z.bit P::RUNNING_BIT, [:hl]
              z.jump_relative :nz, :effect_frame_starts
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_traits
              z.load :a, [:hl]
              z.or_a :a
              z.jump_relative :nz, :effect_frame_not_free
              z.load :hl, P::EFFECTS_ROOM
              z.load :a, [:hl]
              z.or_a :a
              z.ret :z
              z.dec [:hl]
              z.dec :l
              z.inc [:hl]
              z.label :effect_frame_not_free
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_state
            end

            # :effect_free_released, HL the state of a sounding effect that is ending: one of no
            # group has one fewer sounding. Keeps HL.
            def emit_free_released(z)
              z.label :effect_free_released
              z.push :hl
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_traits
              z.load :a, [:hl]
              z.or_a :a
              z.jump_relative :nz, :effect_free_released_done
              z.load :hl, P::EFFECTS_FREE
              z.dec [:hl]
              z.label :effect_free_released_done
              z.pop :hl
              z.ret
            end

            # :effect_frame, the effect EFFECT_INDEX names, once in a wake
            # (Reference::Player#play_effect_frame): one cut off is let go of; one asked for starts
            # from its first note; one sounding that has run its length is let go of; and one
            # sounding walks a tick of its parts.
            def emit_frame(z, limit)
              z.label :effect_frame # HL the effect's state
              z.bit P::STOPPING_BIT, [:hl]
              z.jump_relative :z, :effect_frame_stopped
              z.res P::STOPPING_BIT, [:hl]
              z.call :effect_finish
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_state
              z.label :effect_frame_stopped
              z.bit P::ASKED_BIT, [:hl]
              z.jump_relative :z, :effect_frame_going
              emit_start_needs_room(z) if limit
              z.label :effect_frame_starts
              z.call :effect_start
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_state
              z.jump_relative :effect_frame_walk
              z.label :effect_frame_going
              z.bit P::RUNNING_BIT, [:hl]
              z.ret :z
              z.inc :l
              z.inc :l
              z.load :a, [:hl]
              z.inc :l
              z.or_a [:hl]
              z.jump :z, :effect_finish # run its length
              z.dec :l
              z.dec :l
              z.dec :l
              z.label :effect_frame_walk
              # HL the effect's state: its parts walked, and one of its ticks counted off.
              z.push :hl
              z.load :a, [:hl]
              4.times { z.rrca }
              z.and_a 7
              z.inc :l
              z.load :l, [:hl]
              z.load :h, P::EFFECT_CHANNEL_BASE >> 8
              z.push :hl
              z.pop :ix
              z.call :channels_step
              z.pop :hl
              z.inc :l
              z.inc :l
              z.load :e, [:hl]
              z.inc :l
              z.load :d, [:hl]
              z.dec :de
              z.load [:hl], :d
              z.dec :l
              z.load [:hl], :e
              z.ret
            end

            # :effect_start, the effect EFFECT_INDEX names, asked for: its entry read, the start
            # logged, and each of its parts' channel records set up as the table says
            # (EFFECT_PART_BYTES of the table are all that is read for one: the rest of a record
            # starts the same for every part). It then sounds for its length.
            #
            # The table is read a byte at a time by :fetch, which looks at each byte for the end of
            # the cartridge window. The entry and a part's bytes are a few, so where they all lie in
            # the window (the window's last page is not the place) they are read straight, without
            # that look; a block on the last page is read by
            # :fetch, as is every block in a build made for the test of that (ClockDriver
            # +slow_reads+).
            def emit_start(z)
              z.label :effect_start # HL the effect's state
              # The notes of an effect that played before this one start are logged first.
              z.load :a, [P::PENDING_PARTS]
              z.or_a :a
              z.jump_relative :z, :effect_start_nothing_pending
              z.push :hl
              z.call :effects_finish_pending
              z.pop :hl
              z.label :effect_start_nothing_pending
              z.push :hl
              z.pop :ix
              z.load :a, [P::EFFECT_INDEX]
              z.load :e, Table::EFFECT_RANK_AT
              z.call :effect_entry_open
              if ClockDriver.slow_reads?
                z.jump_relative :effect_start_slow
              else
                z.load :a, :h
                z.cp_a 0xFF
                z.jump_relative :z, :effect_start_slow
              end
              emit_entry_fields(z, false)
              if ClockDriver.logs_sound?
                z.push :hl
                z.push :bc
                z.call :log_entry
                z.pop :bc
                z.pop :hl
              end
              z.load :de, Table::EFFECT_IMAGES_AT - Table::EFFECT_PARTS_PLACE_AT - 2
              z.add_hl :de
              z.call :effect_slot_taken
              z.load :a, [P::HIT_ENTRY]
              z.load [P::LOOP_COUNT], :a
              z.label :effect_start_part
              z.load :a, [P::LOOP_COUNT]
              z.or_a :a
              z.jump_relative :nz, :effect_start_next
              z.jump :effect_start_done
              z.label :effect_start_next
              z.dec :a
              z.load [P::LOOP_COUNT], :a
              emit_part_fields(z, false)
              z.call :effect_part_placed
              z.jump_relative :effect_start_part
              # The same read a byte at a time by :fetch, where the entry is on the window's last
              # page.
              z.label :effect_start_slow
              emit_entry_fields(z, true)
              if ClockDriver.logs_sound?
                z.push :hl
                z.push :bc
                z.call :log_entry
                z.pop :bc
                z.pop :hl
              end
              # The bytes between the entry's fields and the parts' (DE, the stream's place, is
              # kept).
              z.push :de
              z.load :e, Table::EFFECT_IMAGES_AT - Table::EFFECT_PARTS_PLACE_AT - 2
              z.label :effect_start_slow_skip
              z.call :fetch
              z.dec :e
              z.jump_relative :nz, :effect_start_slow_skip
              z.pop :de
              z.call :effect_slot_taken
              z.load :a, [P::HIT_ENTRY]
              z.load [P::LOOP_COUNT], :a
              z.label :effect_start_slow_part
              z.load :a, [P::LOOP_COUNT]
              z.or_a :a
              z.jump :z, :effect_start_done
              z.dec :a
              z.load [P::LOOP_COUNT], :a
              emit_part_fields(z, true)
              z.call :effect_part_placed
              z.jump_relative :effect_start_slow_part
              z.label :effect_start_done
              z.push :ix
              z.pop :hl
              z.load :a, [P::EFFECT_SLOTS_END]
              z.cp_a :l
              z.ret :nc
              z.load :a, :l
              z.load [P::EFFECT_SLOTS_END], :a
              z.ret
              # :effect_slot_taken: IX, which was the effect's state, the effect's first channel
              # record.
              z.label :effect_slot_taken
              z.push :hl
              z.push :bc
              z.load :l, [:ix, P::STATE_SLOT]
              z.load :h, P::EFFECT_CHANNEL_BASE >> 8
              z.push :hl
              z.pop :ix
              z.pop :bc
              z.pop :hl
              z.ret
              # :effect_part_placed, the part's bytes read (E and D where its stream goes on): the
              # rest of its channel record set, IX on to the next.
              z.label :effect_part_placed
              z.load :a, [P::LOAD_RANK]
              z.load [:ix, P::CHANNEL_RANK], :a
              z.load [:ix, P::CHANNEL_FLAGS], 1 << P::FRESH_BIT
              z.load [:ix, P::PART_PATCH], 0 # no fade of a drum's hits
              z.push :hl
              z.push :bc
              z.call :table_at
              z.load [:ix, P::PART_PLACE], :l
              z.load [:ix, P::PART_PLACE + 1], :h
              z.load [:ix, P::PART_BANK], :c
              z.load [:ix, P::PART_BANK + 1], :b
              z.pop :bc
              z.pop :hl
              z.load :de, P::CHANNEL_BYTES
              z.add_index :ix, :de
              z.ret
            end

            def emit_read(z, slow)
              if slow
                z.call :fetch
              else
                z.load :a, [:hl]
                z.inc :hl
              end
            end

            # The entry's fields from its rank on: the rank, the parts (flags' high bits, with the
            # state sounding), the slot, the length, the log entry of the start, and where the
            # parts' bytes are.
            def emit_entry_fields(z, slow)
              emit_read(z, slow)
              z.load [P::LOAD_RANK], :a
              emit_read(z, slow)
              z.load [P::HIT_ENTRY], :a
              4.times { z.rlca }
              z.or_a 1 << P::RUNNING_BIT
              z.load [:ix, P::STATE_FLAGS], :a
              emit_read(z, slow)
              z.load [:ix, P::STATE_SLOT], :a
              emit_read(z, slow)
              z.load [:ix, P::STATE_LEFT], :a
              emit_read(z, slow)
              z.load [:ix, P::STATE_LEFT + 1], :a
              emit_read(z, slow)
              z.load :e, :a
              emit_read(z, slow)
              z.load :d, :a
              emit_read(z, slow)
              z.load [P::PITCH], :a
              emit_read(z, slow)
              z.load [P::PITCH + 1], :a
            end

            def emit_part_fields(z, slow)
              emit_read(z, slow)
              z.load [:ix, P::PART_WAIT], :a
              emit_read(z, slow)
              z.load [:ix, P::PART_WAIT + 1], :a
              emit_read(z, slow)
              z.load :e, :a
              emit_read(z, slow)
              z.load :d, :a
              emit_read(z, slow)
              z.load [:ix, P::PART_INFO], :a
              emit_read(z, slow)
              z.load [:ix, P::PART_VOLUME], :a
            end

            # :effect_finish (Reference::Player#finish_effect), the effect EFFECT_INDEX names: no
            # longer sounding, and each voice it holds, in the order the voices were first held in,
            # let go of: its owner freed, its wobble and tone shapes stopped, the voice written
            # silent and [:note, name, 0] and [:voice, channel, name, 0, 0] logged (and [:noise,
            # nil] for the noise voice).
            def emit_finish(z, limit)
              z.label :effect_finish
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_state
              if limit
                z.bit P::RUNNING_BIT, [:hl]
                z.call :nz, :effect_free_released
              end
              z.res P::RUNNING_BIT, [:hl]
              z.inc :l
              z.load :a, [:hl]
              z.or_a :a
              z.ret :z # never started: it holds nothing
              z.load :l, :a
              z.load :h, P::EFFECT_CHANNEL_BASE >> 8
              z.load :de, P::CHANNEL_RANK
              z.add_hl :de
              z.load :a, [:hl]
              z.load [P::LOAD_RANK], :a
              z.xor_a :a
              z.load [P::LOOP_COUNT], :a
              z.label :effect_finish_voice
              z.load :a, [P::LOOP_COUNT]
              z.load :hl, P::ORDER_COUNT
              z.cp_a [:hl]
              z.ret :nc
              z.load :e, :a
              z.load :d, 0
              z.load :hl, P::ORDER_LIST
              z.add_hl :de
              z.load :a, [:hl]
              z.dec :a
              z.load [P::PITCH], :a # the voice
              z.load :e, :a
              z.load :hl, P::OWNERS
              z.add_hl :de
              z.load :a, [:hl]
              z.and_a 0x7F
              z.load :b, :a
              z.load :a, [P::LOAD_RANK]
              z.cp_a :b
              z.jump :nz, :effect_finish_next
              # The notes of an effect that played before this one ends are logged first, where this
              # one has a voice to let go of and so entries to log.
              z.load :a, [P::PENDING_PARTS]
              z.or_a :a
              z.jump_relative :z, :effect_finish_logs
              z.load :a, [P::LOOP_COUNT]
              z.load :hl, [P::PITCH]
              z.push :af
              z.push :hl
              z.call :effects_finish_pending
              z.pop :hl
              z.load [P::PITCH], :hl
              z.pop :af
              z.load [P::LOOP_COUNT], :a
              z.load :a, [P::PITCH]
              z.load :e, :a
              z.load :d, 0
              z.load :hl, P::OWNERS
              z.add_hl :de
              z.label :effect_finish_logs
              z.load :a, [:hl]
              z.and_a 1 << P::OWNER_SEEN_BIT
              z.load [:hl], :a # free
              z.load :a, [P::PITCH]
              z.call :voice_record_offset
              z.load :e, :a
              z.load :hl, P::VOICE_RECORDS + P::RECORD_WOBBLE + P::WOBBLE_ACTIVE
              z.add_hl :de
              z.load [:hl], 0 # no wobble (the swing is kept)
              z.load :hl, P::VOICE_RECORDS + P::RECORD_SHAPES + P::SHAPE_FLAGS
              z.add_hl :de
              z.load [:hl], 0
              z.load :a, [P::PITCH]
              3.times { z.rrca }
              z.or_a 0x9F
              z.load [P::PSG], :a
              # The entries are in the entry one after another: [:note, name, 0], then one [:voice,
              # ...] for each voice, then (after the noise voice's) [:noise, nil].
              if ClockDriver.logs_sound?
                z.load :a, [P::EFFECT_INDEX]
                z.load :e, Table::EFFECT_NOTE_LOG_AT
                z.call :effect_entry_open
                z.call :effect_logged
                z.load :a, [P::PITCH]
                z.or_a :a
                z.jump_relative :z, :effect_finish_voice_entry
                z.load :d, :a
                z.label :effect_finish_skip
                P.emit_fetch(z)
                P.emit_fetch(z)
                z.dec :d
                z.jump_relative :nz, :effect_finish_skip
                z.label :effect_finish_voice_entry
                z.call :effect_logged
                z.load :a, [P::PITCH]
                z.cp_a ChipWrites::NOISE_VOICE
                z.jump_relative :nz, :effect_finish_next
                z.call :effect_logged
              end
              z.label :effect_finish_next
              z.load :a, [P::LOOP_COUNT]
              z.inc :a
              z.load [P::LOOP_COUNT], :a
              z.jump :effect_finish_voice
              emit_free_released(z) if limit
            end

            # What an effect's records are walked by, which a song's are as well: :channels_step and
            # :channels_finish (IX the first record, A how many, the same loops as :song_frame's in
            # a build without effects); :effect_walk, an effect's records stepped and then finished,
            # as one tick of a song is (the chip writes of every part come before the log entries
            # and the reading of what follows). :effect_voice_taken, at the start of an effect's
            # event, for the effect's channel IX: unless a higher rank holds the voice, what the
            # song's note on it was doing by itself (a wobble, tone shapes, a fall, a fade) is over.
            def emit_channel_walks(z)
              [[:channels_step, :part_step], [:channels_finish, :part_finishing]].each do |name, routine|
                z.label name
                z.load [P::LOOP_COUNT], :a
                z.label DerivedNames.sub_label(name, :next)
                z.load :a, [P::LOOP_COUNT]
                z.or_a :a
                z.ret :z
                z.dec :a
                z.load [P::LOOP_COUNT], :a
                z.call routine
                z.load :de, P::CHANNEL_BYTES
                z.add_index :ix, :de
                z.jump_relative DerivedNames.sub_label(name, :next)
              end
              # :effects_finish_pending: every effect part that has made its chip writes this wake
              # reads its entries and logs them, in the order of the effects (the order Reference
              # logs them in), once whatever else walked before has written.
              z.label :effects_finish_pending
              z.load :a, [P::PENDING_PARTS]
              z.or_a :a
              z.ret :z
              z.load :ix, P::EFFECT_CHANNEL_BASE
              z.load :a, [P::EFFECT_SLOTS_END]
              z.sub_a P::EFFECT_CHANNEL_BASE & 0xFF
              4.times { z.rrca }
              z.and_a 0x0F
              z.call :channels_finish
              z.xor_a :a
              z.load [P::PENDING_PARTS], :a
              z.ret
              z.label :effect_event_started
              z.load :a, [:ix, P::PART_INFO]
              z.and_a 3
              z.add_a P::OWNERS & 0xFF
              z.load :e, :a
              z.load :d, P::OWNERS >> 8
              z.load :a, [:de]
              z.load :d, :a # the owner byte
              # The first event of an effect that has started (again) ends what the voice was doing
              # even where the voice is the effect's own, since its last run left it so: bit 5 of D.
              z.bit P::FRESH_BIT, [:ix, P::CHANNEL_FLAGS]
              z.jump_relative :z, :effect_event_known
              z.res P::FRESH_BIT, [:ix, P::CHANNEL_FLAGS]
              z.set 5, :d
              z.label :effect_event_known
              z.load :a, :d
              z.and_a P::RANK_PLACE_MASK
              z.load :e, :a
              z.load :a, [:ix, P::CHANNEL_RANK]
              z.and_a P::RANK_PLACE_MASK
              z.cp_a :e
              z.ret :c # a higher rank holds the voice
              # The voice has nothing going on it where nobody has held it, and where this effect
              # holds it already has only what its own notes set (their stream clears it itself).
              z.bit P::OWNER_SEEN_BIT, :d
              z.ret :z
              z.load :a, [:ix, P::CHANNEL_RANK]
              z.load :e, :a
              z.load :a, :d
              z.and_a 0x5F
              z.cp_a :e
              z.jump_relative :nz, :effect_event_ends
              z.bit 5, :d
              z.ret :z
              z.label :effect_event_ends
              # No voice is falling, fading, wobbling or stepping shapes: there is nothing to end.
              z.load :a, [P::FALLING]
              z.load :e, :a
              z.load :a, [P::FADING]
              z.or_a :e
              z.load :e, :a
              z.load :a, [P::STEPPING]
              z.and_a (1 << P::SHAPING_BIT) | (1 << P::WOBBLING_BIT)
              z.or_a :e
              z.ret :z
              z.push :hl
              z.push :bc
              z.load :a, [:ix, P::PART_INFO]
              z.and_a 3
              z.call :voice_record_offset
              z.load :e, :a
              z.load :d, 0
              z.load :hl, P::VOICE_RECORDS
              z.add_hl :de
              z.push :ix
              z.push :hl
              z.pop :ix
              [P::RECORD_WOBBLE + P::WOBBLE_ACTIVE, P::RECORD_SHAPES + P::SHAPE_FLAGS, P::RECORD_FALL + P::FALL_COUNT,
               P::RECORD_FADE + P::FADE_STEP].each { |offset| z.load [:ix, offset], 0 }
              z.pop :ix
              z.pop :bc
              z.pop :hl
              z.ret
              # :effect_held_voices: A a bit for each voice a sound effect holds (the song does not
              # silence those). Spoils B and HL, keeps C.
              z.label :effect_held_voices
              z.load :hl, P::OWNERS + P::RECORD_VOICES - 1
              z.load :b, P::RECORD_VOICES
              z.xor_a :a
              z.label :effect_held_voice
              z.add_a :a
              z.bit 6, [:hl]
              z.jump_relative :z, :effect_held_voice_not
              z.or_a 1
              z.label :effect_held_voice_not
              z.dec :hl
              z.decrement_jump_not_zero :effect_held_voice
              z.ret
              # :voice_held_still, A a voice: the carry set where the tune is held and the voice is
              # not an effect's (the interpreter's held_still?): its wobble and its shapes stand
              # still. Spoils A, D, E, H and L.
              z.label :voice_held_still
              z.load :e, :a
              z.load :a, [P::HELD]
              z.or_a :a
              z.ret :z
              z.load :d, 0
              z.load :hl, P::OWNERS
              z.add_hl :de
              z.bit 6, [:hl]
              z.scf
              z.ret :z
              z.or_a :a
              z.ret
            end
          end
        end
      end
    end
  end
end
