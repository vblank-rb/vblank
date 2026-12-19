# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # The sound effects on the Z80 (test build only, with
          # ClockDriver.with_clock_driver_built's
          # +holds_voices+: a game that has sound effects), what Reference::Player does for them:
          #
          # * +request_effect+ (:effect_request): an effect asked for, and, where it is in a group,
          #   the one of its group that is sounding or asked for already cut off, or this one not
          #   played when it has a lower priority;
          # * +timer_wake+'s effects: a pass over the effects that outrank the song before the song
          #   walks, and one over the rest after it (:effects_pass). An effect asked for starts
          #   on this wake, one that is cut off is let go of, and on a tick of the effects' count
          #   every effect sounding walks one tick of its parts;
          # * +finish_effect+ (:effect_finish): the voices an effect holds go quiet and free.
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
            # how
            # its effects are counted.
            def emit(z, plan)
              emit_count(z, plan)
              emit_request(z)
              emit_entry(z)
              emit_passes(z)
              emit_frame(z)
              emit_start(z)
              emit_finish(z)
              emit_channel_walks(z)
            end

            # :effects_count, once a wake after the song's count
            # (Reference::Player#step_tempo_counts):
            # EFFECT_TICK one where the effects' count comes round. On the song's tempo the effects
            # tick
            # with the song; a step of a whole count or more ticks every wake.
            def emit_count(z, plan)
              z.label :effects_count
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
              z.call :rom_open
              z.load :a, [P::EFFECT_INDEX]
              z.load :e, Table::EFFECT_GROUP_AT
              z.call :effect_entry_open
              z.call :fetch
              z.or_a :a
              z.jump_relative :z, :effect_asked
              z.load [P::PITCH], :a # the group
              z.call :fetch
              z.load [P::PITCH + 1], :a # its priority
              z.load :a, P::EFFECT_CHANNELS
              z.load [P::LOOP_COUNT], :a
              z.label :effect_scan
              z.load :a, [P::LOOP_COUNT]
              z.or_a :a
              z.jump_relative :z, :effect_asked
              z.dec :a
              z.load [P::LOOP_COUNT], :a
              z.call :effect_state
              z.load :a, [:hl]
              z.rrca
              z.jump_relative :c, :effect_scan_pending # asked
              z.and_a 3
              z.cp_a 1 # sounding and not cut off
              z.jump_relative :nz, :effect_scan
              z.label :effect_scan_pending
              z.load :a, [P::LOOP_COUNT]
              z.load :e, Table::EFFECT_GROUP_AT
              z.call :effect_entry_open
              z.call :fetch
              z.load :hl, P::PITCH
              z.cp_a [:hl]
              z.jump_relative :nz, :effect_scan
              z.call :fetch
              z.load :b, :a
              z.load :a, [P::PITCH + 1]
              z.cp_a :b
              z.jump_relative :c, :effect_refused # a lower priority than the one sounding
              z.load :a, [P::LOOP_COUNT]
              z.call :effect_state
              z.res P::ASKED_BIT, [:hl]
              z.set P::STOPPING_BIT, [:hl]
              z.label :effect_asked
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_state
              z.set P::ASKED_BIT, [:hl]
              z.load :a, 1
              z.load [P::EFFECTS_ACTIVE], :a
              z.label :effect_refused
              z.call :rom_close
              z.jump :player_command_done
            end

            # :effect_state, A an effect: HL its state (EFFECT_STATE_BYTES each). Spoils A.
            # :effect_entry_open, A an effect and E a field of its entry (Z80SongTable's
            # EFFECT_*_AT): the table opened there, as :table_open leaves it. Spoils A, DE, HL, BC.
            # :effect_logged, the two bytes there (a log entry's number) put in the sound log, HL
            # and BC
            # left on the byte after.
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
              z.call :fetch
              z.load :e, :a
              z.call :fetch
              z.load :d, :a
              z.load [P::EFFECTS_BASE], :de
              z.label :effect_entry_known
              z.pop :af
              5.times { z.rlca } # the entry is 32 bytes
              z.add_a :e
              z.load :e, :a
              z.jump_relative :nc, :effect_entry_placed
              z.inc :d
              z.label :effect_entry_placed
              z.pop :hl # L the field's place
              z.load :h, 0
              z.add_hl :de
              z.ex_de_hl
              z.jump :table_open
              z.label :effect_logged
              z.call :fetch
              z.load :e, :a
              z.call :fetch
              z.load :d, :a
              z.push :hl
              z.push :bc
              z.call :log_entry
              z.pop :bc
              z.pop :hl
              z.ret
            end

            # :effects_pass_above and :effects_pass_below, one side of the song on a wake: each
            # effect
            # with something to do is walked (:effect_frame) in the order of the effects, highest
            # rank
            # first. The effects that outrank the song are the first of them (EFFECTS_ABOVE, which
            # the
            # song's head says; all of them where no song plays). An effect has something to do when
            # it is asked for or cut off, or is sounding on a wake that is a tick of the effects'
            # count
            # (Reference::Player#walk_effects_on_wake). The second pass leaves EFFECTS_ACTIVE nought
            # when none has anything left.
            def emit_passes(z)
              z.label :effects_pass_above
              z.call :effects_split
              z.load :b, :a
              z.load :c, 0
              z.jump_relative :effects_pass
              z.label :effects_pass_below
              z.call :effects_split
              z.load :c, :a
              z.load :b, P::EFFECT_CHANNELS
              z.call :effects_pass
              z.load :hl, P::EFFECT_STATE
              z.load :de, P::EFFECT_STATE_BYTES
              z.load :b, P::EFFECT_CHANNELS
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
              z.label :effects_split
              z.load :a, [P::PLAYING]
              z.or_a :a
              z.load :a, P::EFFECT_CHANNELS
              z.ret :z
              z.load :a, [P::EFFECTS_ABOVE]
              z.ret
              z.label :effects_pass
              z.load :a, :b
              z.load [P::EFFECT_END], :a
              z.load :a, :c
              z.call :effect_state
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

            # :effect_frame, the effect EFFECT_INDEX names, once in a wake
            # (Reference::Player#play_effect_frame):
            # one cut off is let go of; one asked for starts from its first note; one sounding that
            # has run its length is let go of; and one sounding walks a tick of its parts.
            def emit_frame(z)
              z.label :effect_frame
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_state
              z.bit P::STOPPING_BIT, [:hl]
              z.jump_relative :z, :effect_frame_stopped
              z.res P::STOPPING_BIT, [:hl]
              z.call :effect_finish
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_state
              z.label :effect_frame_stopped
              z.bit P::ASKED_BIT, [:hl]
              z.jump_relative :z, :effect_frame_going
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
              z.call :effect_walk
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
            # logged,
            # and each of its parts' channel records set up as the table says (EFFECT_PART_BYTES of
            # the
            # table are all that is read for one: the rest of a record starts the same for every
            # part).
            # It then sounds for its length.
            def emit_start(z)
              z.label :effect_start
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_state
              z.push :hl
              z.pop :ix
              z.load :a, [P::EFFECT_INDEX]
              z.load :e, Table::EFFECT_RANK_AT
              z.call :effect_entry_open
              z.call :fetch
              z.load [P::LOAD_RANK], :a
              z.call :fetch # how many parts: the flags' high bits, with the state sounding
              z.load [P::HIT_ENTRY], :a
              4.times { z.rlca }
              z.or_a 1 << P::RUNNING_BIT
              z.load [:ix, P::STATE_FLAGS], :a
              z.call :fetch
              z.load [:ix, P::STATE_SLOT], :a
              z.call :fetch
              z.load [:ix, P::STATE_LEFT], :a
              z.call :fetch
              z.load [:ix, P::STATE_LEFT + 1], :a
              z.call :fetch # [:sound_effect, name]
              z.load :e, :a
              z.call :fetch
              z.load :d, :a
              z.call :fetch
              z.load [P::PITCH], :a
              z.call :fetch
              z.load [P::PITCH + 1], :a
              z.call :log_entry
              z.load :de, [P::PITCH]
              z.call :table_open
              z.push :hl
              z.push :bc
              z.load :l, [:ix, P::STATE_SLOT]
              z.load :h, P::EFFECT_CHANNEL_BASE >> 8
              z.push :hl
              z.pop :ix
              z.pop :bc
              z.pop :hl
              z.load :a, [P::HIT_ENTRY]
              z.load [P::LOOP_COUNT], :a
              z.label :effect_start_part
              z.load :a, [P::LOOP_COUNT]
              z.or_a :a
              z.ret :z
              z.dec :a
              z.load [P::LOOP_COUNT], :a
              z.call :fetch
              z.load [:ix, P::PART_WAIT], :a
              z.call :fetch
              z.load [:ix, P::PART_WAIT + 1], :a
              z.call :fetch
              z.load :e, :a
              z.call :fetch
              z.load :d, :a
              z.call :fetch
              z.load [:ix, P::PART_INFO], :a
              z.call :fetch
              z.load [:ix, P::PART_VOLUME], :a
              z.load :a, [P::LOAD_RANK]
              z.load [:ix, P::CHANNEL_RANK], :a
              z.load [:ix, P::CHANNEL_FLAGS], 0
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
              z.jump_relative :effect_start_part
            end

            # :effect_finish (Reference::Player#finish_effect), the effect EFFECT_INDEX names: no
            # longer
            # sounding, and each voice it holds, in the order the voices were first held in, let go
            # of: its owner freed, its wobble and tone shapes stopped, the voice written silent and
            # [:note, name, 0] and [:voice, channel, name, 0, 0] logged (and [:noise, nil] for the
            # noise
            # voice).
            def emit_finish(z)
              z.label :effect_finish
              z.load :a, [P::EFFECT_INDEX]
              z.call :effect_state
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
              # The entries are in the entry one after another: [:note, name, 0], then one
              # [:voice, ...] for each voice, then (after the noise voice's) [:noise, nil].
              z.load :a, [P::EFFECT_INDEX]
              z.load :e, Table::EFFECT_NOTE_LOG_AT
              z.call :effect_entry_open
              z.call :effect_logged
              z.load :a, [P::PITCH]
              z.or_a :a
              z.jump_relative :z, :effect_finish_voice_entry
              z.load :d, :a
              z.label :effect_finish_skip
              z.call :fetch
              z.call :fetch
              z.dec :d
              z.jump_relative :nz, :effect_finish_skip
              z.label :effect_finish_voice_entry
              z.call :effect_logged
              z.load :a, [P::PITCH]
              z.cp_a ChipWrites::NOISE_VOICE
              z.jump_relative :nz, :effect_finish_next
              z.call :effect_logged
              z.label :effect_finish_next
              z.load :a, [P::LOOP_COUNT]
              z.inc :a
              z.load [P::LOOP_COUNT], :a
              z.jump :effect_finish_voice
            end

            # What an effect's records are walked by, which a song's are as well: :channels_step and
            # :channels_finish (IX the first record, A how many, the same loops as :song_frame's
            # in a build without effects); :effect_walk, an effect's records stepped and then
            # finished,
            # as one tick of a song is (the chip writes of every part come before the log entries
            # and
            # the reading of what follows). :effect_voice_taken, at the start of an effect's event,
            # for
            # the effect's channel IX: unless a higher rank holds the voice, what the song's note on
            # it
            # was doing by itself (a wobble, tone shapes, a fall, a fade) is over.
            def emit_channel_walks(z)
              [[:channels_step, :part_step], [:channels_finish, :part_finishing]].each do |name, routine|
                z.label name
                z.load [P::LOOP_COUNT], :a
                z.label :"#{name}_next"
                z.load :a, [P::LOOP_COUNT]
                z.or_a :a
                z.ret :z
                z.dec :a
                z.load [P::LOOP_COUNT], :a
                z.call routine
                z.load :de, P::CHANNEL_BYTES
                z.add_index :ix, :de
                z.jump_relative :"#{name}_next"
              end
              z.label :effect_walk
              z.push :ix
              z.push :af
              z.call :channels_step
              z.pop :af
              z.pop :ix
              z.load :b, :a
              z.load :a, [P::PENDING_PARTS]
              z.or_a :a
              z.ret :z
              z.load :a, :b
              z.call :channels_finish
              z.xor_a :a
              z.load [P::PENDING_PARTS], :a
              z.ret
              z.label :effect_voice_taken
              z.push :hl
              z.push :bc
              z.call :owner_of_part
              z.load :a, [:hl]
              z.and_a P::RANK_PLACE_MASK
              z.load :e, :a
              z.load :a, [:ix, P::CHANNEL_RANK]
              z.and_a P::RANK_PLACE_MASK
              z.cp_a :e
              z.jump_relative :c, :effect_voice_kept # a higher rank holds it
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
              z.label :effect_voice_kept
              z.pop :bc
              z.pop :hl
              z.ret
            end
          end
        end
      end
    end
  end
end
