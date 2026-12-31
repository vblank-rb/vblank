# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # The sound program's part of this file is the game's own recordings: `play` and `stop`.
          #
          # ### The game's own recordings
          #
          # A play starts a recording on a voice of the sound chip and a stop keys voices off, both
          # sent to the sound unit as turns of the mailboxes, as its drivers took their sound
          # effects (the SNESdev wiki, "Audio drivers"). The turns of a pass are the blank's as the
          # pass ends, and the program holds them for its next wake, which is where
          # Reference::SoundProgram hears them. There a play takes the lowest of MOST_PLACES places
          # free, as Reference::Mixer#start does, and one that finds none is counted
          # (NOTES_DROPPED); a place with no voice is held and not heard. A place is free again when
          # its recording has run its frames out, counted once a blank (#emit_blank_mixed), or a
          # stop frees it.
          #
          # ### Eight plays between one stop and the next
          #
          # At most MOST_PLACES plays are sent between a pass's stops: eight fill every place, so a
          # ninth is a drop whatever came before, and the console counts it itself. That limit is
          # VBlank's rule, taken from the interpreter's mix, and not a habit of the console's: its
          # drivers commonly sent one or two effects a frame.
          #
          # ### What a reader is told
          #
          # The console writes the sound log's entry of each play and stop, as the interpreter logs
          # both before it looks for a place, with a tag beside it (PLAY_TAGS): the number of the
          # turn that carries it. The program writes the wake that heard each turn (HEARD_WAKES), so
          # a reader puts the entry at that wake.
          module SoundProgram
            # What the console keeps: the turns of plays and stops it has sent since it started
            # (PLAY_TURNS), those of this pass (PASS_PLAY_TURNS), its plays since its last stop
            # (PLAYS_SINCE_STOP), the stops it has sent since its last play and how many
            # (PASS_STOPS, PASS_STOP_COUNT), and the plays and stops a pass had no turn left for
            # (PLAYS_LOST), which a checked run stops on.
            PLAY_TURNS = "rt spc play turns"
            PASS_PLAY_TURNS = "rt spc pass play turns"
            PLAYS_SINCE_STOP = "rt spc plays since stop"
            PASS_STOPS = "rt spc pass stops"
            PASS_STOP_COUNT = "rt spc pass stop count"
            PLAYS_LOST = "rt spc plays lost"
            # A word beside each entry of the pass's list, and then beside its entry of the sound
            # log: for a play or a stop, the number of the last turn sent at or before it in its
            # pass (PLAY_TURN_BITS), with PLAY_DROPPED for a play the console did not send.
            PASS_LOG_TAGS = "rt spc pass log tags"
            PLAY_TAGS = "rt spc play tags"
            PLAY_TURN_BITS = 0x7FFF
            PLAY_DROPPED = 0x8000
            # The most turns of plays and stops a pass sends, and the most stops it keeps to leave a
            # repeat of one out.
            PLAY_TURNS_MOST = 32
            PASS_STOPS_MOST = 16

            # Whose a place playing a recording of the game's own is (PLACES_OWNER), as against a
            # lane one up.
            GAME_OWNER = 0xFF

            # What the program keeps, below the places (#songs_end): the turns of plays and stops it
            # has heard, two bytes, and a ring of the wake that heard each of the last
            # HEARD_TURNS_KEPT, two bytes each.
            PLAY_TURNS_HEARD = LEVELS_KEPT_AT - 2
            HEARD_TURNS_KEPT = 128
            HEARD_WAKES = PLAY_TURNS_HEARD - (HEARD_TURNS_KEPT * 2)

            # The most turns the program holds for one wake: two passes' (PLAY_TURNS_MOST). The
            # timer's slowest divider still wakes it every other frame or oftener (fullsnes, "SNES
            # APU Timers").
            SAMPLE_TURNS_HELD = PLAY_TURNS_MOST * 2

            # The program's side of the game's own recordings: +voices+ each place sounds on (nil
            # for none), and +rows+ one for each different play, [pitch, source, volume, frames, the
            # recording's number and one]. It stands in for a LanesAt where the places are counted
            # off.
            PlaysAt = Data.define(:voices, :rows) do
              def walks? = false
              def shaped? = false
            end

            # The PlaysAt of +songs+ (CompactSongs); nil for a game with no `play` or `stop`.
            def self.plays_at(songs)
              return unless songs.plays?

              PlaysAt.new(voices: Array.new(MOST_PLACES) { |place| songs.recording_voices[place] }, rows: songs.play_rows)
            end

            # What the console keeps for the game's own recordings.
            def self.reserve_plays(memory)
              [PLAY_TURNS, PASS_PLAY_TURNS, PLAYS_SINCE_STOP, PASS_STOP_COUNT, PLAYS_LOST].each { |name| memory.reserve(name, 2) }
              memory.reserve(PASS_STOPS, PASS_STOPS_MOST * 2)
              [PASS_LOG_TAGS, PLAY_TAGS].each { |name| memory.reserve_table(name, Sound::LOG_LENGTH * 2) }
            end

            # The turns heard set to nought as the program starts, for a reader.
            def self.emit_turns_heard_start(spc)
              spc.instance_eval do
                mov :a, imm(0)
                mov abs(PLAY_TURNS_HEARD), :a
                mov abs(PLAY_TURNS_HEARD + 1), :a
              end
            end

            # ### The console's side

            # rt_spc_play_recording(row, entry) and rt_spc_stop_recording(which, entry), from the
            # game's code: the play or stop listed for the sound log (+entry+, R1, its number), and
            # its turn put in the ring, to be the blank's as the pass ends. R0 is the play's row, or
            # the number of the recording to stop and one, nought for all. A, X and Y are lost.
            #
            # A play with eight sent since the pass's last stop finds every place held whatever the
            # game did before (MOST_PLACES), so it gets no turn: it is tagged as dropped. A stop
            # with no play since the same stop frees nothing, so it gets none either. A pass of more
            # turns than PLAY_TURNS_MOST counts the rest in PLAYS_LOST.
            def self.emit_recording_asked(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_play_recording")
              asm.lda(at.call(PLAYS_SINCE_STOP))
              asm.cmp(MOST_PLACES)
              asm.bcs("rt_spc_play_recording_dropped")
              asm.lda(at.call(PASS_PLAY_TURNS))
              asm.cmp(PLAY_TURNS_MOST)
              asm.bcs("rt_spc_recording_lost")
              asm.inc(at.call(PLAYS_SINCE_STOP))
              asm.stz(at.call(PASS_STOP_COUNT))
              asm.ldy(PLAY_RECORDING)
              asm.bra("rt_spc_recording_turn")
              emit_recording_stop_asked(asm, memory)
              asm.label("rt_spc_recording_turn") # Y its command
              asm.inc(at.call(PASS_PLAY_TURNS))
              asm.inc(at.call(PLAY_TURNS))
              asm.lda(asm.direct(Sound::R0))
              asm.jsr(asm.abs("rt_spc_ring_put"))
              asm.inc(at.call(PENDING))
              asm.label("rt_spc_recording_listed")
              asm.lda(at.call(PLAY_TURNS))
              asm.and_a(PLAY_TURN_BITS)
              asm.bra("rt_spc_recording_logged")
              asm.label("rt_spc_recording_lost")
              asm.inc(at.call(PLAYS_LOST))
              asm.bra("rt_spc_recording_listed")
              asm.label("rt_spc_play_recording_dropped")
              asm.lda(at.call(PLAY_TURNS))
              asm.and_a(PLAY_TURN_BITS)
              asm.ora(PLAY_DROPPED)
              asm.label("rt_spc_recording_logged") # A the tag
              emit_recording_listed(asm, memory)
            end

            # rt_spc_stop_recording (#emit_recording_asked), which goes on to the turn there.
            def self.emit_recording_stop_asked(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_stop_recording")
              asm.stz(at.call(PLAYS_SINCE_STOP))
              asm.ldx(0)
              asm.label("rt_spc_stop_recording_look")
              asm.txa
              asm.lsr
              asm.cmp(at.call(PASS_STOP_COUNT))
              asm.beq("rt_spc_stop_recording_new")
              asm.lda(memory.indexed(asm, PASS_STOPS))
              asm.cmp(asm.direct(Sound::R0))
              asm.beq("rt_spc_recording_listed") # the same stop, and no play since
              asm.inx
              asm.inx
              asm.bra("rt_spc_stop_recording_look")
              asm.label("rt_spc_stop_recording_new")
              asm.lda(at.call(PASS_PLAY_TURNS))
              asm.cmp(PLAY_TURNS_MOST)
              asm.bcs("rt_spc_recording_lost")
              asm.ldy(STOP_RECORDING)
              asm.cpx(PASS_STOPS_MOST * 2)
              asm.beq("rt_spc_recording_turn") # no room to keep it: a repeat of it is sent too
              asm.lda(asm.direct(Sound::R0))
              asm.sta(memory.indexed(asm, PASS_STOPS))
              asm.inc(at.call(PASS_STOP_COUNT))
              asm.bra("rt_spc_recording_turn")
            end

            # The end of rt_spc_play_recording and rt_spc_stop_recording: the entry (R1) and the tag
            # (A) added to the pass's list.
            def self.emit_recording_listed(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.tay
              asm.lda(at.call(PASS_LOGGED))
              asm.and_a(Sound::LOG_LENGTH - 1)
              asm.asl
              asm.tax
              asm.lda(asm.direct(Sound::R1))
              asm.sta(memory.indexed(asm, PASS_LOG_ENTRIES))
              asm.tya
              asm.sta(memory.indexed(asm, PASS_LOG_TAGS))
              asm.inc(at.call(PASS_LOGGED))
              asm.rtl
            end

            # The tag of the entry rt_sound_log has just written, on the stack, kept beside it
            # (PLAY_TAGS), in rt_spc_pass_log.
            def self.emit_play_tag_kept(asm, memory)
              asm.lda(asm.abs(memory[Sound::LOGGED]))
              asm.dec
              asm.and_a(Sound::LOG_LENGTH - 1)
              asm.asl
              asm.tax
              asm.pla
              asm.sta(memory.indexed(asm, PLAY_TAGS))
            end

            # ### The program's side

            # The program's routines and tables for +plays+ (a PlaysAt): a turn held, the turns
            # heard at a wake (recordings_heard), the places counted off at each blank and their
            # ring.
            def self.emit_recordings(spc, ports, plays)
              emit_recording_turn_held(spc, ports)
              emit_recordings_heard(spc)
              emit_recording_played(spc)
              emit_recording_stopped(spc)
              emit_places_kept(spc, plays)
              emit_places_counted(spc, plays)
              emit_blank_mixed(spc, plays)
              emit_play_tables(spc, plays)
            end

            # recording_turn, A the command of a turn of a play or a stop: it and its value held for
            # the next wake, and the turn answered.
            def self.emit_recording_turn_held(spc, ports)
              spc.instance_eval do
                label "recording_turn"
                push :a
                SoundProgram.emit_phase_mark(self, :recording_turn_begun)
                pop :a
                mov :x, abs("turns_held")
                cmp :x, imm(SAMPLE_TURNS_HELD)
                beq "recording_turn_answered"
                mov abs_x("turn_commands"), :a
                mov :a, direct(ports[2])
                mov abs_x("turn_values"), :a
                inc abs("turns_held")
                label "recording_turn_answered"
                SoundProgram.emit_phase_mark(self, :recording_turn_held)
                mov :a, direct(Sound::LAST_ANSWERED)
                mov direct(ports[0]), :a
                jmp "turn_taken"
              end
            end

            # recordings_heard, at a wake: each play and stop held, in order, the wake written for
            # each turn. A play keys its voice on as it is written, and the work before the next
            # key-on, another play's or the song's, is more than the two samples KON is looked at
            # in (fullsnes, "KON").
            def self.emit_recordings_heard(spc)
              spc.instance_eval do
                label "recordings_heard"
                mov :a, abs("turns_held")
                bne "recordings_heard_some"
                ret
                label "recordings_heard_some"
                SoundProgram.emit_phase_mark(self, :recordings_hearing)
                mov :a, imm(0)
                mov abs("turn_next"), :a
                label "recordings_heard_each"
                SoundProgram.emit_phase_mark(self, :recording_hearing)
                SoundProgram.emit_tick_held(self)
                mov :a, abs(PLAY_TURNS_HEARD) # the ring's place: the count's low seven bits, two bytes each
                asl :a
                mov :x, :a
                mov :a, direct(WAKES)
                mov abs_x(HEARD_WAKES), :a
                mov :a, direct(WAKES + 1)
                mov abs_x(HEARD_WAKES + 1), :a
                inc abs(PLAY_TURNS_HEARD)
                bne "recordings_heard_counted"
                inc abs(PLAY_TURNS_HEARD + 1)
                label "recordings_heard_counted"
                mov :x, abs("turn_next")
                mov :a, abs_x("turn_values")
                mov :y, :a
                mov :a, abs_x("turn_commands")
                cmp :a, imm(PLAY_RECORDING)
                bne "recordings_heard_stop"
                call "recording_played"
                bra "recordings_heard_next"
                label "recordings_heard_stop"
                call "recording_stopped"
                label "recordings_heard_next"
                inc abs("turn_next")
                mov :a, abs("turn_next")
                cmp :a, abs("turns_held")
                bne "recordings_heard_each"
                mov :a, imm(0)
                mov abs("turns_held"), :a
                SoundProgram.emit_phase_mark(self, :recordings_heard)
                ret
              end
            end

            # recording_played, Y the play's row: the lowest place free taken and its voice written,
            # or the play counted where no place is free (Reference::Mixer#start).
            def self.emit_recording_played(spc)
              dsp = DSPWrites
              spc.instance_eval do
                label "recording_played"
                mov :x, imm(0)
                label "recording_place_look"
                mov :a, abs_x(PLACES_HELD)
                beq "recording_place_free"
                inc :x
                cmp :x, imm(MOST_PLACES)
                bne "recording_place_look"
                inc abs(NOTES_DROPPED)
                bne "recording_played_done"
                inc abs(NOTES_DROPPED + 1)
                label "recording_played_done"
                ret
                label "recording_place_free"
                mov :a, abs_y("play_name")
                mov abs_x(PLACES_HELD), :a
                mov :a, imm(GAME_OWNER)
                mov abs_x(PLACES_OWNER), :a
                mov :a, abs_y("play_frames_low")
                mov abs_x("place_frames_low"), :a
                mov :a, abs_y("play_frames_high")
                mov abs_x("place_frames_high"), :a
                mov :a, abs_x("place_voice_registers")
                bmi "recording_played_done" # a place with no voice: held, and heard by nobody
                mov direct(Sound::DSP_ADDRESS), :a # the two volumes, registers 0 and 1
                mov :a, abs_y("play_volume")
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS) # the pitch, 2 and 3
                mov :a, abs_y("play_pitch_low")
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                mov :a, abs_y("play_pitch_high")
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS) # the source, 4
                mov :a, abs_y("play_source")
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS) # no envelope of the chip's, 5, but a fixed gain at the top, 7
                mov direct(Sound::DSP_DATA), imm(dsp::ADSR_OFF)
                inc direct(Sound::DSP_ADDRESS)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), imm(dsp::FIXED_TOP)
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF) # a voice stopped before is not held off (fullsnes, "KOFF")
                mov :a, abs_x("place_voice_bits")
                eor :a, imm(0xFF)
                and_ :a, direct(Sound::DSP_DATA)
                mov direct(Sound::DSP_DATA), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_ON)
                mov :a, abs_x("place_voice_bits")
                mov direct(Sound::DSP_DATA), :a
                ret
              end
            end

            # recording_stopped, Y the number of the recording and one, nought for all: each place
            # playing it freed and its voice keyed off (Reference::Mixer#stop).
            def self.emit_recording_stopped(spc)
              dsp = DSPWrites
              spc.instance_eval do
                label "recording_stopped"
                mov :x, imm(0)
                label "recording_stop_place"
                mov :a, abs_x(PLACES_HELD)
                beq "recording_stop_passed"
                cmp :y, imm(0)
                beq "recording_stop_free"
                mov :a, :y
                cmp :a, abs_x(PLACES_HELD)
                bne "recording_stop_passed"
                label "recording_stop_free"
                mov :a, imm(0)
                mov abs_x(PLACES_HELD), :a
                mov abs_x(PLACES_OWNER), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF)
                mov :a, abs_x("place_voice_bits")
                or_ :a, direct(Sound::DSP_DATA)
                mov direct(Sound::DSP_DATA), :a
                label "recording_stop_passed"
                inc :x
                cmp :x, imm(MOST_PLACES)
                bne "recording_stop_place"
                ret
              end
            end

            # The plays' rows, a table to each field and a byte a row, the places' tables as
            # #emit_lane_tables lays them, and the turns held for the next wake.
            def self.emit_play_tables(spc, plays)
              rows = plays.rows
              places = plays.voices.size
              { "play_pitch_low" => rows.map { |pitch, *| pitch & 0xFF }, "play_pitch_high" => rows.map { |pitch, *| pitch >> 8 },
                "play_source" => rows.map { |row| row[1] }, "play_volume" => rows.map { |row| row[2] },
                "play_frames_low" => rows.map { |row| row[3] & 0xFF }, "play_frames_high" => rows.map { |row| row[3] >> 8 },
                "play_name" => rows.map { |row| row[4] },
                "place_frames_low" => [0] * places, "place_frames_high" => [0] * places,
                "place_voice_registers" => plays.voices.map { |voice| voice ? voice << 4 : 0xFF },
                "place_voice_bits" => plays.voices.map { |voice| voice ? 1 << voice : 0 },
                "place_bits" => Array.new(places) { |place| 1 << place }, "places_free" => [(1 << places) - 1],
                "turn_commands" => [0] * SAMPLE_TURNS_HELD, "turn_values" => [0] * SAMPLE_TURNS_HELD,
                "turns_held" => [0], "turn_next" => [0] }.each do |label, bytes|
                spc.label(label)
                spc.data_bytes(bytes)
              end
            end
          end
        end
      end
    end
  end
end
