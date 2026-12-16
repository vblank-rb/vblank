# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # The sound effects' player, beside the song's (Music): the same steps as Reference::Player's, in
          # its order.
          #
          # The game asks for an effect (rt_sfx_play); on the next frame it starts from its first note, plays
          # each note once as its frame comes, and at its end lets go of the voices it still holds. The song
          # and the effects share the AdLib's voices, and who sounds on one is settled by rank
          # (SongTable, "Who sounds on a voice"): a note takes a voice whose holder's rank is no higher than
          # its own, and holds it while it sounds (rt_sfx_claim). A frame plays the effects that outrank the
          # song before its parts and the rest after, so whoever writes a voice first on a frame keeps it.
          #
          # An effect in a group plays one at a time with the rest of its group: asked for while another of
          # its group is sounding or already asked for, it is not played if its priority is lower, and
          # otherwise stops that one on the next frame and starts in its place
          # (Reference::Player#request_effect).
          #
          # ### What a frame costs
          #
          # A frame with no effect asked for or sounding skips the effects altogether: a few
          # instructions. Otherwise it walks every effect in rank order once for each side of the
          # song, and each effect costs the instructions of rt_sfx_select and a few compares,
          # whatever it is doing; on a driver's timer that is a wake's cost. TestDOSSoundEffects
          # pins what a frame comes to with 64 effects.
          module Effects
            # Who holds each voice, by channel (a word from channel 0's): the holder's rank's place, nought for
            # nobody. HOLDER_ORDER is the channels in the order each was first held, as the interpreter's Hash
            # keeps them, which is the order an effect's end lets them go in; HOLDER_SEEN says which are there.
            HOLDERS = "rt sfx holders"
            HOLDER_ORDER = "rt sfx holder order"
            HOLDER_SEEN = "rt sfx holder seen"
            HOLDER_END = "rt sfx holder end"
            # A claim on a voice: its channel, the rank asking, and whether the note sounds.
            CLAIM_CHANNEL = "rt sfx claim channel"
            CLAIM_RANK = "rt sfx claim rank"
            CLAIM_SOUNDS = "rt sfx claim sounds"
            # The song's rank's place, plus one, as a frame starts; nought for no song.
            TUNE_RANK = "rt sfx tune rank"
            # The effect being worked on: its number, where its record is in the art segment and where its
            # state is in the data segment.
            EFFECT = "rt sfx effect"
            RECORD = "rt sfx record"
            STATE = "rt sfx state"
            # The part being played and how many there are, that part's entry and note (art segment places).
            PART = "rt sfx part"
            PARTS = "rt sfx parts"
            ENTRY = "rt sfx entry"
            NOTE = "rt sfx note"
            # Walking the effects in rank order: where, and how many.
            WALK = "rt sfx walk"
            WALK_END = "rt sfx walk end"
            # Which side of the song a pass plays: 1 for the effects that outrank it.
            SIDE = "rt sfx side"
            # The driver's timer (Music::Timer): the effects' count of 65536ths of a tick, and
            # whether this wake is a tick.
            TEMPO_COUNT = "rt sfx tempo count"
            TICKS = "rt sfx ticks"
            # SIDE for a walk of the effects on both sides of the song.
            BOTH_SIDES = 2
            # Nought when no effect is asked for or sounding: a frame then skips both passes over the effects.
            ACTIVE = "rt sfx active"
            # ACTIVE as a frame began, which both of its passes go by.
            WALKING = "rt sfx walking"
            # An effect's end: its rank's place, where in HOLDER_ORDER it is, and the voice it is letting go.
            RELEASE_RANK = "rt sfx release rank"
            RELEASE_WALK = "rt sfx release walk"
            RELEASE_CHANNEL = "rt sfx release channel"
            # An effect asked for: its number, group and priority.
            ASKED_EFFECT = "rt sfx asked effect"
            ASKED_GROUP = "rt sfx asked group"
            ASKED_PRIORITY = "rt sfx asked priority"
            # For each group, a word from group 1's: the effect of the group asked for last and not refused,
            # one up, nought for none yet.
            GROUP_LAST = "rt sfx group last"
            # Each effect's state, STATE_BYTES apart: asked for since the last frame; to be cut off; sounding;
            # how far into it; each part's next note.
            STATES = "rt sfx states"
            ASKED_OFFSET = 0
            STOPPING_OFFSET = 4
            RUNNING_OFFSET = 8
            FRAME_OFFSET = 12
            CURSORS_OFFSET = 16
            STATE_BYTES = CURSORS_OFFSET + (SongTable::CONSOLE_PARTS * 4)
            # The voices a song or an effect plays on are the chip's own, numbered as the sound log's channels.
            CHANNELS = 5

            WORDS = [HOLDER_END, CLAIM_CHANNEL, CLAIM_RANK, CLAIM_SOUNDS, TUNE_RANK, EFFECT, RECORD, STATE, PART, PARTS,
                     ENTRY, NOTE, WALK, WALK_END, RELEASE_RANK, RELEASE_WALK, RELEASE_CHANNEL, ASKED_EFFECT,
                     ASKED_GROUP, ASKED_PRIORITY, SIDE, ACTIVE, WALKING, TEMPO_COUNT,
                     TICKS].freeze

            # A cap on the effects running at once (`effects_at_once:`), in a game whose driver
            # names one. ADMIT_DUE is 1 when an effect has been asked for or has ended since the
            # effects were last admitted, ROOM is the room left as a wake deals it out, and WAITING
            # is a word by effect, 1 while it waits for room (rt_sfx_admit).
            ADMIT_DUE = "rt sfx admit due"
            ROOM = "rt sfx room"
            CAP_WORDS = [ADMIT_DUE, ROOM].freeze
            WAITING = "rt sfx waiting"

            def self.reserve(memory, effects, capped: false)
              WORDS.each { |name| memory.reserve(name, 4) }
              if capped
                CAP_WORDS.each { |name| memory.reserve(name, 4) }
                memory.reserve(WAITING, effects * 4)
              end
              [HOLDERS, HOLDER_ORDER, HOLDER_SEEN].each { |name| memory.reserve(name, CHANNELS * 4) }
              memory.reserve(STATES, effects * STATE_BYTES)
              memory.reserve(GROUP_LAST, (effects + 1) * 4)
            end

            def self.emit(asm, memory, table_at:, timer: nil, level: false)
              at = ->(name, disp = 0) { X86.mem(nil, memory[name] + disp, size: 32) }
              word = ->(name) { X86.mem(nil, memory[name], size: 16) }
              table = ->(base, disp) { X86.mem(base, disp, seg: :es, size: 16) }
              state = ->(field) { X86.mem(:si, field, size: 32) }
              emit_requests(asm, memory, at, word, table, state, table_at, timer)
              emit_select(asm, memory, at, word, table, table_at)
              emit_passes(asm, at, word, table, state, table_at, timer)
              emit_clock(asm, at, timer) if timer
              emit_admit(asm, memory, at, word, table, state, timer.effects_at_once) if timer&.effects_at_once
              emit_frame(asm, memory, at, word, table, state, table_at, level)
              emit_finish(asm, memory, at, word, table, state, table_at)
              emit_claim(asm, memory, at)
              emit_effect_holds(asm, memory, table, table_at)
            end

            # rt_sfx_play: EAX = the place in effect list ECX, asked for from the next frame; a place outside
            # the list plays nothing. rt_sfx_play_now: the same, started here (`this_frame: true`), the way the
            # interpreter does (Reference::Player#start_effect_here): the effect plays its first frame now, and
            # an effect of its group waiting to be cut off is cut off now, in rank order.
            def self.emit_requests(asm, memory, at, word, table, state, table_at, timer = nil)
              m = SongTable
              Music.emit_request_entry(asm, "rt_sfx_play", Music::QUEUE_PLAY_EFFECT, timer)
              asm.call("rt_sfx_request")
              asm.ret

              asm.label("rt_sfx_play_now")
              asm.push(:eax)
              asm.push(:ebx)
              asm.push(:ecx)
              asm.push(:edx)
              asm.push(:esi)
              asm.push(:edi)
              asm.push(:es)
              asm.mov_segment(:dx, :art)
              asm.mov(:es, :dx)
              asm.call("rt_sfx_request")
              asm.test(:eax, :eax)
              asm.je("rt_sfx_play_now_done")
              asm.call("rt_sfx_walk_start")
              asm.label("rt_sfx_play_now_next")
              asm.call("rt_sfx_walk_select")
              asm.test(:eax, :eax)
              asm.je("rt_sfx_play_now_done")
              asm.mov(:eax, at.call(EFFECT))
              asm.cmp(:eax, at.call(ASKED_EFFECT))
              asm.jne("rt_sfx_play_now_other")
              asm.call("rt_sfx_frame")
              asm.jmp("rt_sfx_play_now_step")
              asm.label("rt_sfx_play_now_other")
              asm.mov(:si, word.call(STATE))
              asm.cmp(state.call(STOPPING_OFFSET), 0)
              asm.je("rt_sfx_play_now_step")
              asm.mov(state.call(STOPPING_OFFSET), 0)
              asm.call("rt_sfx_finish")
              asm.label("rt_sfx_play_now_step")
              asm.inc(at.call(WALK))
              asm.jmp("rt_sfx_play_now_next")
              asm.label("rt_sfx_play_now_done")
              asm.pop(:es)
              asm.pop(:edi)
              asm.pop(:esi)
              asm.pop(:edx)
              asm.pop(:ecx)
              asm.pop(:ebx)
              asm.pop(:eax)
              asm.ret

              # rt_sfx_request: the effect at place EAX (32 bits) of list ECX asked for: EAX = 1 and
              # ASKED_EFFECT its number; or EAX = nought, for a place outside the list or an effect that its
              # group's sounding one outranks (Reference::Player#request_effect). At most one effect of a group
              # is asked for or sounding and not being cut off, and GROUP_LAST names the one asked for last
              # and not refused, so no walk looks for it.
              asm.label("rt_sfx_request")
              asm.push(:ebx)
              asm.push(:ecx)
              asm.push(:edx)
              asm.push(:esi)
              asm.push(:edi)
              asm.push(:es)
              asm.mov_segment(:bx, :art)
              asm.mov(:es, :bx)
              asm.mov(:si, table.call(nil, table_at + m::EFFECT_LISTS_AT))
              asm.add(:si, table_at)
              asm.add(:cx, :cx)
              asm.add(:si, :cx)
              asm.mov(:si, table.call(:si, 0))
              asm.add(:si, table_at)
              asm.movzx(:edx, table.call(:si, 0))
              asm.cmp(:eax, :edx)
              asm.jae("rt_sfx_request_none")
              asm.add(:ax, :ax)
              asm.mov(:bx, :ax)
              asm.movzx(:eax, X86.mem(:bx, 2, index: :si, seg: :es, size: 16))
              asm.mov(at.call(ASKED_EFFECT), :eax)
              asm.call("rt_sfx_select")
              asm.mov(:di, word.call(RECORD))
              asm.movzx(:eax, table.call(:di, m::EFFECT_GROUP))
              asm.mov(at.call(ASKED_GROUP), :eax)
              asm.test(:eax, :eax)
              asm.je("rt_sfx_request_ask")
              asm.movzx(:eax, table.call(:di, m::EFFECT_PRIORITY))
              asm.mov(at.call(ASKED_PRIORITY), :eax)
              # The one of its group asked for last, if it is asked for, or sounding and not stopping.
              asm.mov(:ebx, at.call(ASKED_GROUP))
              asm.shl(:ebx, 2)
              asm.mov(:eax, X86.mem(:bx, memory[GROUP_LAST], size: 32))
              asm.test(:eax, :eax)
              asm.je("rt_sfx_request_ask")
              asm.dec(:eax)
              asm.call("rt_sfx_select")
              asm.mov(:si, word.call(STATE))
              asm.cmp(state.call(ASKED_OFFSET), 0)
              asm.jne("rt_sfx_request_current")
              asm.cmp(state.call(RUNNING_OFFSET), 0)
              asm.je("rt_sfx_request_ask")
              asm.cmp(state.call(STOPPING_OFFSET), 0)
              asm.jne("rt_sfx_request_ask")
              asm.label("rt_sfx_request_current")
              asm.mov(:di, word.call(RECORD))
              asm.movzx(:eax, table.call(:di, m::EFFECT_PRIORITY))
              asm.cmp(:eax, at.call(ASKED_PRIORITY))
              asm.ja("rt_sfx_request_none") # the one sounding outranks it
              asm.mov(state.call(ASKED_OFFSET), 0)
              asm.mov(state.call(STOPPING_OFFSET), 1)
              asm.label("rt_sfx_request_ask")
              asm.mov(:eax, at.call(ASKED_EFFECT))
              asm.call("rt_sfx_select")
              asm.mov(:si, word.call(STATE))
              asm.mov(state.call(ASKED_OFFSET), 1)
              asm.mov(at.call(ACTIVE), 1)
              asm.mov(at.call(ADMIT_DUE), 1) if timer&.effects_at_once
              asm.mov(:di, word.call(RECORD))
              asm.movzx(:eax, table.call(:di, m::EFFECT_GROUP))
              asm.test(:eax, :eax)
              asm.je("rt_sfx_request_asked")
              asm.shl(:eax, 2)
              asm.mov(:bx, :ax)
              asm.mov(:ecx, at.call(ASKED_EFFECT))
              asm.inc(:ecx)
              asm.mov(X86.mem(:bx, memory[GROUP_LAST], size: 32), :ecx)
              asm.label("rt_sfx_request_asked")
              asm.mov(:eax, 1)
              asm.jmp("rt_sfx_request_done")
              asm.label("rt_sfx_request_none")
              asm.xor(:eax, :eax)
              asm.label("rt_sfx_request_done")
              asm.pop(:es)
              asm.pop(:edi)
              asm.pop(:esi)
              asm.pop(:edx)
              asm.pop(:ecx)
              asm.pop(:ebx)
              asm.ret
            end

            # rt_sfx_select: the effect numbered EAX selected: EFFECT, STATE (where its state is) and RECORD
            # (where its record is). Changes EAX, EBX and ESI.
            def self.emit_select(asm, memory, at, _word, table, table_at)
              asm.label("rt_sfx_select")
              asm.mov(at.call(EFFECT), :eax)
              asm.mov(:ebx, :eax)
              asm.shl(:ebx, 5)
              asm.add(:bx, memory[STATES])
              asm.movzx(:ebx, :bx)
              asm.mov(at.call(STATE), :ebx)
              asm.add(:ax, :ax)
              asm.mov(:si, table.call(nil, table_at + SongTable::EFFECTS_AT))
              asm.add(:si, table_at)
              asm.add(:si, :ax)
              asm.mov(:ax, table.call(:si, 0))
              asm.add(:ax, table_at)
              asm.movzx(:eax, :ax)
              asm.mov(at.call(RECORD), :eax)
              asm.ret
            end

            # rt_sfx_walk_start: the walk of the effects in rank order, highest rank first, begun. rt_sfx_walk_select:
            # the effect at WALK selected, and the carry clear; or, past the last, the carry set. Both need ES
            # to be the art segment.
            def self.emit_walk(asm, at, table, table_at)
              asm.label("rt_sfx_walk_start")
              asm.mov(:si, table.call(nil, table_at + SongTable::BY_RANK_AT))
              asm.add(:si, table_at)
              asm.movzx(:eax, table.call(:si, 0))
              asm.mov(at.call(WALK_END), :eax)
              asm.mov(at.call(WALK), 0)
              asm.ret

              asm.label("rt_sfx_walk_select")
              asm.mov(:eax, at.call(WALK))
              asm.cmp(:eax, at.call(WALK_END))
              asm.jae("rt_sfx_walk_past")
              asm.mov(:si, table.call(nil, table_at + SongTable::BY_RANK_AT))
              asm.add(:si, table_at)
              asm.add(:ax, :ax)
              asm.mov(:bx, :ax)
              asm.movzx(:eax, X86.mem(:bx, 2, index: :si, seg: :es, size: 16))
              asm.call("rt_sfx_select")
              asm.mov(:eax, 1)
              asm.ret
              asm.label("rt_sfx_walk_past")
              asm.xor(:eax, :eax)
              asm.ret
            end

            # rt_sfx_above and rt_sfx_below: a frame's effects that outrank the song, played before its parts,
            # and the rest, after (Reference::Player#advance). An effect outranks the song when its rank's place
            # is at least TUNE_RANK. Both need ES to be the art segment.
            #
            # With a timer a side is one walk in rank order
            # (Reference::Player#walk_effects_on_wake): an effect asked for starts and one being cut
            # off stops as the walk reaches it, and on a wake with a tick every other effect
            # sounding moves on one tick. Starting them all first and moving the rest on after would
            # let a lower rank start on a voice before a higher one had played its tick there, or
            # let the voice go.
            def self.emit_passes(asm, at, word, table, state, table_at, timer)
              emit_walk(asm, at, table, table_at)
              asm.label("rt_sfx_above")
              asm.mov(at.call(ACTIVE), 0)
              asm.mov(at.call(TUNE_RANK), 0)
              asm.cmp(at.call(Music::PLAYING), 0)
              asm.je("rt_sfx_above_tune")
              asm.mov(:si, word.call(Music::SONG))
              asm.movzx(:eax, table.call(:si, SongTable::RANK))
              asm.inc(:eax)
              asm.mov(at.call(TUNE_RANK), :eax)
              asm.label("rt_sfx_above_tune")
              asm.mov(at.call(SIDE), 1)
              asm.jmp("rt_sfx_side")
              asm.label("rt_sfx_below")
              asm.mov(at.call(SIDE), 0)
              asm.label("rt_sfx_side")
              asm.call("rt_sfx_sweep")
              asm.ret

              emit_sweep(asm, at, word, table, state, timer)
            end

            # rt_sfx_clock: the effects' count of ticks added a wake's step
            # (Reference::Player#step_tempo_counts), and TICKS is 1 where it came round, a tick, and
            # nought where not. Changes EAX and ECX.
            def self.emit_clock(asm, at, timer)
              asm.label("rt_sfx_clock")
              asm.xor(:ecx, :ecx)
              asm.mov(:eax, at.call(TEMPO_COUNT))
              asm.add(:eax, timer.effect_step)
              asm.cmp(:eax, 0x10000)
              asm.jb("rt_sfx_clock_held")
              asm.sub(:eax, 0x10000)
              asm.mov(:ecx, 1)
              asm.label("rt_sfx_clock_held")
              asm.mov(at.call(TEMPO_COUNT), :eax)
              asm.mov(at.call(TICKS), :ecx)
              asm.ret
            end

            # rt_sfx_admit: which of the effects asked for start on this wake, where only +most+ of
            # no group run at once (Reference::Player#within_effects_at_once). Called before the
            # wake's sweeps, which start whatever is still marked as asked for: an effect with no
            # room has its mark taken off and waits in WAITING, and gets it back on a later wake to
            # be looked at again. The room is what is left beside the effects running as the wake
            # begins, dealt out in rank order; an effect of a group, or one already running, takes
            # none.
            #
            # Only a request or an effect's end can change the answer, so any other wake is one
            # compare, however many effects wait. Needs ES to be the art segment.
            def self.emit_admit(asm, memory, at, word, table, state, most)
              waiting = X86.mem(:bx, memory[WAITING], size: 32)
              group = lambda do
                asm.mov(:di, word.call(RECORD))
                asm.movzx(:eax, table.call(:di, SongTable::EFFECT_GROUP))
                asm.test(:eax, :eax)
              end
              index = lambda do
                asm.mov(:eax, at.call(EFFECT))
                asm.shl(:eax, 2)
                asm.mov(:bx, :ax)
              end
              asm.label("rt_sfx_admit")
              asm.cmp(at.call(ADMIT_DUE), 0)
              asm.je("rt_sfx_admit_done")
              asm.mov(at.call(ADMIT_DUE), 0)
              asm.mov(at.call(ROOM), most)
              asm.call("rt_sfx_walk_start")
              asm.label("rt_sfx_admit_count")
              asm.call("rt_sfx_walk_select")
              asm.test(:eax, :eax)
              asm.je("rt_sfx_admit_deal")
              asm.mov(:si, word.call(STATE))
              asm.cmp(state.call(RUNNING_OFFSET), 0)
              asm.je("rt_sfx_admit_counted")
              group.call
              asm.jne("rt_sfx_admit_counted")
              asm.dec(at.call(ROOM))
              asm.label("rt_sfx_admit_counted")
              asm.inc(at.call(WALK))
              asm.jmp("rt_sfx_admit_count")

              asm.label("rt_sfx_admit_deal")
              asm.call("rt_sfx_walk_start")
              asm.label("rt_sfx_admit_next")
              asm.call("rt_sfx_walk_select")
              asm.test(:eax, :eax)
              asm.je("rt_sfx_admit_done")
              asm.mov(:si, word.call(STATE))
              index.call
              asm.cmp(waiting, 0)
              asm.je("rt_sfx_admit_marked")
              asm.mov(waiting, 0)
              asm.mov(state.call(ASKED_OFFSET), 1)
              asm.label("rt_sfx_admit_marked")
              asm.cmp(state.call(ASKED_OFFSET), 0)
              asm.je("rt_sfx_admit_step")
              asm.cmp(state.call(RUNNING_OFFSET), 0)
              asm.jne("rt_sfx_admit_starts")
              group.call
              asm.jne("rt_sfx_admit_starts")
              asm.cmp(at.call(ROOM), 0)
              asm.je("rt_sfx_admit_waits")
              asm.dec(at.call(ROOM))
              asm.label("rt_sfx_admit_starts")
              # The wake walks the effects: one may have waited through a wake on which none was
              # sounding.
              asm.mov(at.call(ACTIVE), 1)
              asm.jmp("rt_sfx_admit_step")
              asm.label("rt_sfx_admit_waits")
              asm.mov(state.call(ASKED_OFFSET), 0)
              index.call
              asm.mov(waiting, 1)
              asm.label("rt_sfx_admit_step")
              asm.inc(at.call(WALK))
              asm.jmp("rt_sfx_admit_next")
              asm.label("rt_sfx_admit_done")
              asm.ret
            end

            # rt_sfx_sweep: a walk over the effects in rank order, those on SIDE of the song (or
            # every one for BOTH_SIDES), each played a frame or, on a timer, a wake.
            def self.emit_sweep(asm, at, word, table, state, timer)
              asm.label("rt_sfx_sweep")
              asm.call("rt_sfx_walk_start")
              asm.label("rt_sfx_sweep_next")
              asm.call("rt_sfx_walk_select")
              asm.test(:eax, :eax)
              asm.je("rt_sfx_sweep_done")
              asm.cmp(at.call(SIDE), BOTH_SIDES)
              asm.je("rt_sfx_sweep_play")
              asm.mov(:di, word.call(RECORD))
              asm.xor(:ebx, :ebx)
              asm.movzx(:eax, table.call(:di, SongTable::EFFECT_RANK))
              asm.cmp(:eax, at.call(TUNE_RANK))
              asm.jb("rt_sfx_sweep_side")
              asm.mov(:ebx, 1)
              asm.label("rt_sfx_sweep_side")
              asm.cmp(:ebx, at.call(SIDE))
              asm.jne("rt_sfx_sweep_step")
              asm.label("rt_sfx_sweep_play")
              timer ? emit_wake_step(asm, at, word, state) : asm.call("rt_sfx_frame")
              asm.label("rt_sfx_sweep_step")
              asm.inc(at.call(WALK))
              asm.jmp("rt_sfx_sweep_next")
              asm.label("rt_sfx_sweep_done")
              asm.ret
            end

            # The effect selected, on a wake: played if it is asked for, being cut off, or sounding
            # on a tick.
            def self.emit_wake_step(asm, at, word, state)
              asm.mov(:si, word.call(STATE))
              asm.cmp(state.call(ASKED_OFFSET), 0)
              asm.jne("rt_sfx_sweep_frame")
              asm.cmp(state.call(STOPPING_OFFSET), 0)
              asm.jne("rt_sfx_sweep_frame")
              asm.cmp(state.call(RUNNING_OFFSET), 0)
              asm.je("rt_sfx_sweep_step")
              asm.cmp(at.call(TICKS), 0)
              asm.je("rt_sfx_sweep_marked")
              asm.label("rt_sfx_sweep_frame")
              asm.call("rt_sfx_frame")
              asm.label("rt_sfx_sweep_marked")
              # One waiting for its next tick stays on the list, and the next wake goes on looking
              # at it.
              asm.mov(:si, word.call(STATE))
              asm.cmp(state.call(RUNNING_OFFSET), 0)
              asm.je("rt_sfx_sweep_step")
              asm.mov(at.call(ACTIVE), 1)
            end

            # rt_sfx_frame: one frame of the effect selected (Reference::Player#play_effect_frame). Cut off, it
            # stops first; asked for, it starts from its first note; at its end, it lets go of its voices;
            # sounding, each part plays its note whose frame has come, on the voice its rank lets it take.
            def self.emit_frame(asm, memory, at, word, table, state, table_at, level = false)
              m = SongTable
              asm.label("rt_sfx_frame")
              asm.mov(:si, word.call(STATE))
              asm.cmp(state.call(STOPPING_OFFSET), 0)
              asm.je("rt_sfx_frame_not_cut")
              asm.mov(state.call(STOPPING_OFFSET), 0)
              asm.call("rt_sfx_finish")
              asm.label("rt_sfx_frame_not_cut")
              asm.mov(:si, word.call(STATE))
              asm.cmp(state.call(ASKED_OFFSET), 0)
              asm.je("rt_sfx_frame_not_asked")
              asm.mov(state.call(ASKED_OFFSET), 0)
              asm.mov(state.call(RUNNING_OFFSET), 1)
              asm.mov(state.call(FRAME_OFFSET), 0)
              SongTable::CONSOLE_PARTS.times { |part| asm.mov(state.call(CURSORS_OFFSET + (part * 4)), 0) }
              asm.mov(:di, word.call(RECORD))
              asm.mov(:ax, table.call(:di, m::EFFECT_START_LOG))
              asm.add(:ax, table_at)
              asm.mov(:si, :ax)
              asm.call("rt_music_group")
              asm.jmp("rt_sfx_frame_sounding")
              asm.label("rt_sfx_frame_not_asked")
              asm.cmp(state.call(RUNNING_OFFSET), 0)
              asm.je("rt_sfx_frame_sounding")
              asm.mov(:di, word.call(RECORD))
              asm.movzx(:eax, table.call(:di, m::EFFECT_LENGTH))
              asm.cmp(state.call(FRAME_OFFSET), :eax)
              asm.jb("rt_sfx_frame_sounding")
              asm.call("rt_sfx_finish")
              asm.label("rt_sfx_frame_sounding")
              asm.mov(:si, word.call(STATE))
              asm.cmp(state.call(RUNNING_OFFSET), 0)
              asm.jne("rt_sfx_frame_parts")
              asm.ret
              asm.label("rt_sfx_frame_parts")
              asm.mov(:di, word.call(RECORD))
              asm.movzx(:eax, table.call(:di, m::EFFECT_PART_COUNT))
              asm.mov(at.call(PARTS), :eax)
              asm.mov(at.call(PART), 0)
              asm.label("rt_sfx_frame_part")
              asm.mov(:eax, at.call(PART))
              asm.cmp(:eax, at.call(PARTS))
              asm.jae("rt_sfx_frame_done")
              asm.shl(:ax, 4)
              asm.mov(:di, word.call(RECORD))
              asm.add(:di, :ax)
              asm.add(:di, m::EFFECT_RECORD_BYTES)
              asm.movzx(:edx, :di)
              asm.mov(at.call(ENTRY), :edx)
              # The part's next note: its place, from the part's cursor.
              asm.mov(:si, word.call(STATE))
              asm.mov(:ebx, at.call(PART))
              asm.shl(:ebx, 2)
              asm.add(:si, :bx)
              asm.mov(:eax, state.call(CURSORS_OFFSET))
              asm.movzx(:ecx, table.call(:di, m::NOTE_COUNT))
              asm.cmp(:eax, :ecx)
              asm.jae("rt_sfx_frame_next")
              asm.shl(:ax, 4)
              asm.mov(:dx, table.call(:di, m::NOTES_AT))
              asm.add(:dx, table_at)
              asm.add(:dx, :ax)
              asm.mov(:bx, :dx)
              asm.movzx(:eax, table.call(:bx, m::NOTE_FRAME))
              asm.mov(:si, word.call(STATE))
              asm.cmp(:eax, state.call(FRAME_OFFSET))
              asm.jne("rt_sfx_frame_next")
              asm.movzx(:edx, :dx)
              asm.mov(at.call(NOTE), :edx)
              asm.mov(:si, word.call(STATE))
              asm.mov(:ebx, at.call(PART))
              asm.shl(:ebx, 2)
              asm.add(:si, :bx)
              asm.inc(state.call(CURSORS_OFFSET))
              # May the note take its voice? (rt_sfx_claim)
              asm.movzx(:eax, table.call(:di, m::CHANNEL))
              asm.mov(at.call(CLAIM_CHANNEL), :eax)
              asm.mov(:di, word.call(RECORD))
              asm.movzx(:eax, table.call(:di, m::EFFECT_RANK))
              asm.mov(at.call(CLAIM_RANK), :eax)
              asm.mov(:bx, word.call(NOTE))
              asm.movzx(:eax, table.call(:bx, m::NOTE_SOUNDS))
              asm.mov(at.call(CLAIM_SOUNDS), :eax)
              asm.call("rt_sfx_claim")
              asm.test(:eax, :eax)
              asm.je("rt_sfx_frame_next")
              if level
                # The song's note on this voice is gone, so a new music volume no longer reaches it
                # (Reference::Player#play_effect_frame).
                asm.mov(:eax, at.call(CLAIM_CHANNEL))
                asm.call("rt_music_untrack")
              end
              asm.mov(:bx, word.call(NOTE))
              asm.mov(:ax, table.call(:bx, m::NOTE_HEAD))
              asm.add(:ax, table_at)
              asm.mov(:si, :ax)
              asm.call("rt_music_group")
              asm.mov(:bx, word.call(NOTE))
              asm.mov(:ax, table.call(:bx, m::NOTE_TAIL))
              asm.add(:ax, table_at)
              asm.mov(:si, :ax)
              asm.call("rt_music_group")
              if memory.reserved?(Music::CHANGES_WALK)
                asm.mov(at.call(Music::SWELL_SONG), 0) if memory.reserved?(Music::SWELL_SONG)
                asm.mov(:di, word.call(ENTRY))
                asm.mov(:bx, word.call(NOTE))
                asm.call("rt_music_note_changes")
              end
              asm.label("rt_sfx_frame_next")
              asm.inc(at.call(PART))
              asm.jmp("rt_sfx_frame_part")
              asm.label("rt_sfx_frame_done")
              asm.mov(:si, word.call(STATE))
              asm.mov(at.call(ACTIVE), 1) # still sounding: the next frame looks at the effects again
              asm.inc(state.call(FRAME_OFFSET))
              asm.ret
            end

            # rt_sfx_finish: the effect selected over (Reference::Player#finish_effect): not sounding, and every
            # voice it still holds free and quiet, in the order the voices were first held, each through its
            # part's group for letting the voice go.
            def self.emit_finish(asm, memory, at, word, table, state, table_at)
              m = SongTable
              asm.label("rt_sfx_finish")
              asm.mov(:si, word.call(STATE))
              asm.mov(state.call(RUNNING_OFFSET), 0)
              asm.mov(at.call(ADMIT_DUE), 1) if memory.reserved?(ADMIT_DUE) # its room is free
              asm.mov(:di, word.call(RECORD))
              asm.movzx(:eax, table.call(:di, m::EFFECT_RANK))
              asm.mov(at.call(RELEASE_RANK), :eax)
              asm.mov(at.call(RELEASE_WALK), 0)
              asm.label("rt_sfx_finish_next")
              asm.mov(:eax, at.call(RELEASE_WALK))
              asm.cmp(:eax, at.call(HOLDER_END))
              asm.jae("rt_sfx_finish_done")
              asm.shl(:eax, 2)
              asm.mov(:bx, :ax)
              asm.mov(:eax, X86.mem(:bx, memory[HOLDER_ORDER], size: 32))
              asm.mov(at.call(RELEASE_CHANNEL), :eax)
              asm.shl(:eax, 2)
              asm.mov(:bx, :ax)
              asm.mov(:eax, X86.mem(:bx, memory[HOLDERS], size: 32))
              asm.cmp(:eax, at.call(RELEASE_RANK))
              asm.jne("rt_sfx_finish_step")
              asm.mov(X86.mem(:bx, memory[HOLDERS], size: 32), 0)
              if memory.reserved?(Music::CHANGES_WALK)
                asm.mov(:eax, at.call(RELEASE_CHANNEL))
                asm.call("rt_music_stop_changes")
              end
              # Its part on that voice, whose group lets the voice go.
              asm.mov(:di, word.call(RECORD))
              asm.movzx(:eax, table.call(:di, m::EFFECT_PART_COUNT))
              asm.mov(at.call(PARTS), :eax)
              asm.mov(at.call(PART), 0)
              asm.label("rt_sfx_finish_find")
              asm.mov(:eax, at.call(PART))
              asm.cmp(:eax, at.call(PARTS))
              asm.jae("rt_sfx_finish_step")
              asm.shl(:ax, 4)
              asm.mov(:di, word.call(RECORD))
              asm.add(:di, :ax)
              asm.add(:di, m::EFFECT_RECORD_BYTES)
              asm.movzx(:eax, table.call(:di, m::CHANNEL))
              asm.cmp(:eax, at.call(RELEASE_CHANNEL))
              asm.je("rt_sfx_finish_found")
              asm.inc(at.call(PART))
              asm.jmp("rt_sfx_finish_find")
              asm.label("rt_sfx_finish_found")
              asm.mov(:ax, table.call(:di, m::EFFECT_RELEASE))
              asm.add(:ax, table_at)
              asm.mov(:si, :ax)
              asm.call("rt_music_group")
              asm.label("rt_sfx_finish_step")
              asm.inc(at.call(RELEASE_WALK))
              asm.jmp("rt_sfx_finish_next")
              asm.label("rt_sfx_finish_done")
              asm.ret
            end

            # rt_sfx_claim: may a note of rank CLAIM_RANK sound on CLAIM_CHANNEL? Yes (EAX = 1) when nobody
            # holding it outranks it, and then it holds the voice while it sounds (CLAIM_SOUNDS), where a rest
            # lets it go; nought otherwise (Reference::Player#claim_channel). Changes EAX, EBX and ECX.
            def self.emit_claim(asm, memory, at)
              asm.label("rt_sfx_claim")
              asm.mov(:ebx, at.call(CLAIM_CHANNEL))
              asm.shl(:ebx, 2)
              asm.mov(:eax, X86.mem(:bx, memory[HOLDERS], size: 32))
              asm.cmp(:eax, at.call(CLAIM_RANK))
              asm.ja("rt_sfx_claim_refused")
              asm.xor(:eax, :eax)
              asm.cmp(at.call(CLAIM_SOUNDS), 0)
              asm.je("rt_sfx_claim_hold")
              asm.mov(:eax, at.call(CLAIM_RANK))
              asm.label("rt_sfx_claim_hold")
              asm.mov(X86.mem(:bx, memory[HOLDERS], size: 32), :eax)
              asm.cmp(X86.mem(:bx, memory[HOLDER_SEEN], size: 32), 0)
              asm.jne("rt_sfx_claim_known")
              asm.mov(X86.mem(:bx, memory[HOLDER_SEEN], size: 32), 1)
              asm.mov(:ecx, at.call(HOLDER_END))
              asm.shl(:ecx, 2)
              asm.mov(:bx, :cx)
              asm.mov(:eax, at.call(CLAIM_CHANNEL))
              asm.mov(X86.mem(:bx, memory[HOLDER_ORDER], size: 32), :eax)
              asm.inc(at.call(HOLDER_END))
              asm.label("rt_sfx_claim_known")
              asm.mov(:eax, 1)
              asm.ret
              asm.label("rt_sfx_claim_refused")
              asm.xor(:eax, :eax)
              asm.ret
            end

            # rt_sfx_effect_holds: EAX = 1 when a sound effect holds the voice in ECX, rather than the song or
            # nobody (the holder's rank is an effect's: the table's rank kinds). Changes EAX, EBX and ESI.
            def self.emit_effect_holds(asm, memory, table, table_at)
              asm.label("rt_sfx_effect_holds")
              asm.mov(:ebx, :ecx)
              asm.shl(:ebx, 2)
              asm.mov(:eax, X86.mem(:bx, memory[HOLDERS], size: 32))
              asm.add(:ax, :ax)
              asm.mov(:si, table.call(nil, table_at + SongTable::RANK_KINDS_AT))
              asm.add(:si, table_at)
              asm.add(:si, :ax)
              asm.movzx(:eax, table.call(:si, 0))
              asm.ret
            end
          end
        end
      end
    end
  end
end
