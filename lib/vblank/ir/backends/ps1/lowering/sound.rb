# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        class Lowering
          # SOUND, lowered for a PlayStation: each sound statement makes the writes its entry of the
          # interpreter's sound log means (SPUWrites), each a call of the runtime's (Runtime::Sound), and then the
          # entry's number added to the program's own sound log (rt_sound_log), which a run reads back as the
          # interpreter's words (#sound_entries). The loops the voices play are made while building
          # (SoundMemory) and go in the program as the section "sound_memory", which the runtime copies into
          # the chip's sound memory as it starts. A game's songs and sound effects are a table (PS1::Music) its
          # player walks (Runtime::Music). Mixed into Lowering.
          module Sound
            STATEMENT_KINDS = %i[enable_sound beep noise wave stop_wave play_song stop_music hold_music play_from_list
                                 play_sound_effect play_sample stop_sample].freeze

            def emit_sound_statement(node)
              case node.kind
              when :enable_sound then emit_enable_sound(node)
              when :beep then emit_beep(node)
              when :noise then emit_noise(node)
              when :wave then emit_wave(node)
              when :stop_wave then emit_stop_wave(node)
              when :play_song then emit_play_song(node)
              when :stop_music then emit_stop_music(node)
              when :hold_music then emit_hold_music(node)
              when :play_from_list then emit_play_from_list(node)
              when :play_sound_effect then emit_play_sound_effect(node)
              when :play_sample then emit_play_sample(node)
              when :stop_sample then emit_stop_sample(node)
              else raise LoweringError, "no writer here for #{node.kind.inspect}"
              end
            end

            # Whether +program+ plays recordings of its own, and so carries their count (Runtime::Recordings).
            def self.samples?(program) = program.walk.any? { |node| node.kind == :play_sample } || recorded_parts?(program)

            # Whether a song of +program+ has a part that plays a recording, whose notes are played in
            # Runtime::Recordings' places.
            def self.recorded_parts?(program) = songs?(program) && PS1::Music.new(program).recorded_parts?

            # What the plays are to the author, for a program too full for them.
            PLAYS = R3000::Holding.new(what: "the game's recordings", fix: "play fewer different recordings")

            # The table of the game's plays, one row each (Runtime::Recordings), labelled "recording_plays";
            # and in a game with a recorded note off the middle of the speakers, each play's two sides, a word
            # a row, labelled "recording_sides" (Runtime::Recordings::SIDES).
            def recordings_section
              asm = R3000.new("recording plays", holds: PLAYS)
              asm.label("recording_plays")
              @plays.each do |row, _|
                name, back = row.first
                # Where it starts is settled last: sound memory is laid out again where some
                # recordings go with their level.
                asm.data_words(@sound_memory.start_of(SoundMemory.recording(name, back)), *row.drop(1))
              end
              asm.data_words(0) if @plays.empty? # a label has to be somewhere
              if IR::Tunes.recorded_pans?(@program)
                asm.label("recording_sides")
                @plays.each { |_, sides| asm.data_words(sides) }
              end
              asm.section
            end

            # The recordings' names, by the number a place playing one keeps (Runtime::Recordings).
            def recording_names = @samples.keys

            # Whether +program+ makes any sound.
            def self.sounds?(program) = program.walk.any? { |node| STATEMENT_KINDS.include?(node.kind) }

            # Whether +program+'s sound goes on once it is over (IR::Tunes.plays_past_end?). A beep
            # or a noise counts with a song here: the chip sounds its note until the wait at the end
            # of a pass stops it.
            def self.plays_past_end?(program) = IR::Tunes.plays_past_end?(program, also_kinds: %i[beep noise])

            # Whether +program+ plays songs, and so carries their player (Runtime::Music).
            def self.songs?(program)
              program.walk.any? { |node| %i[song play_song stop_music hold_music play_from_list play_sound_effect].include?(node.kind) }
            end

            # Whether +program+ holds its music, so its player looks (Runtime::Music::TUNE_HELD).
            def self.holds_music?(program) = program.walk.any? { |node| node.kind == :hold_music }

            # Whether +program+ asks for a song or a sound effect with `now: true`, which on
            # a sound driver's timer the runtime stamps at the call (Runtime::DriverTimer).
            def self.asks_at_call?(program)
              program.walk.any? { |node| IR::Tunes::ROW_REQUESTS.include?(node.kind) && node.at_call }
            end

            # Every entry of the sound log the program can write, by the number it writes.
            def sound_entries = @sound_entries.dup

            # What sound memory holds for this program, or nil for one that makes no sound.
            attr_reader :sound_memory

            # Whether this program makes sound, and so carries the runtime's Sound.
            def sound? = !@sound_memory.nil?

            # What the writes for this game's sound-log entries are worked out with.
            def sound_voicing = SPUWrites::Voicing.new(memory: @sound_memory, parts: @music.parts, effects: @music.effect_names)

            # The loops, as the section the runtime copies from "sound_memory" to "sound_memory_end"; and the
            # song table, for a game with songs.
            def sound_sections
              return [] unless sound?

              asm = R3000.new("sound memory", holds: TABLES_HOLDING)
              asm.label("sound_memory")
              asm.data_bytes(@sound_memory.bytes.bytes)
              asm.label("sound_memory_end")
              [asm.section, own_sounds_section, *(music_section if Sound.songs?(@program)), *(recordings_section if Sound.samples?(@program))]
            end

            # How many sound effects the game has.
            def effect_count = Sound.songs?(@program) ? @music.effect_count : 0

            private

            def prepare_sound
              @sound_entries = []
              @sound_entry_numbers = {}
              @defined_sounds = @program.walk.select { |node| node.kind == :define_sound }.to_h { |node| [node.name, node.effect] }
              @sound_memory = (SoundMemory.new(@program, encoded: @cache.facts.encoded_recordings) if Sound.sounds?(@program))
              @music = PS1::Music.new(@program)
              @samples = @program.walk.select { |node| node.kind == :sample }.to_h { |node| [node.name, node] }
              @plays = [] # each play's row of "recording_plays"
              @own_sound_records = {} # each of the game's own sounds => where its record is in "own_sounds"
              @own_sound_halves = []
            end

            # Reference#exec_play_sample (Reference::Mixer#start): a row of the table for the play — where its
            # recording starts in sound memory, the voice's pitch and volume, and the count the interpreter's
            # mix keeps for it — and the runtime handed its number.
            def emit_play_sample(node)
              info = Assets::Sample.of(declared_sample(node.name))
              frequency = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(node.pitch || info.note || :C4)
              back = node.loop ? (info.loop_length.positive? ? info.loop_length : info.length) : 0
              loudness = VBlank::Audio::Sound::MIX_LEVELS.fetch(node.volume, VBlank::Audio::Sound::MIX_LEVELS[:full])
              row = play_row(node.name, frequency, back, loudness, info.envelope, sound_entry_number([:sample, node.name]))
              note_recording_site(node.name) if back.zero?
              runtime_call("rt_recordings_play_unbroken", [Build.int(row)])
            end

            public

            # The row a note of a recorded part plays (Reference::Mixer#start_music_note, SongTable asks it):
            # recording +name+ read at +frequency+, from its start, back to where it holds from at its end (or
            # once through, for one that does not hold), at its written +volume+ as a mix's loudness, shaped by
            # +envelope+ (the note's or its part's), or by the recording's own when it has none. Nothing is
            # logged as it comes round. A Super Nintendo envelope's own bytes (+chip_envelope+) are the Super
            # Nintendo's: here the note is shaped by the nearest envelope, which +envelope+ already is. +pan+ is
            # where it sits between the speakers (an Audio::Pan, nil for the middle; Runtime::Recordings::SIDES).
            # Its number in "recording_plays".
            #
            # A glide that names no volume (+keeps_loudness+) or no side (+keeps_side+) of its own keeps the
            # note's: its row holds Runtime::Recordings::KEPT there, which the glide leaves as it was.
            # +fade_out+ (Audio::Score's +note_fade_out+) is in the notes' shapes already: a release of nought.
            def recorded_note_row(name, frequency, volume, envelope = nil, walks: false, chip_envelope: nil, pan: nil,
                                  keeps_loudness: false, keeps_side: false, fade_out: nil)
              _ = [walks, chip_envelope, fade_out]
              info = Assets::Sample.of(declared_sample(name))
              loudness = keeps_loudness ? Runtime::Recordings::KEPT : IR::Tunes.mix_loudness(volume)
              play_row(name, frequency, info.loop_length, loudness, envelope || info.envelope,
                       Runtime::Recordings::NOT_LOGGED, pan: pan, keeps_side: keeps_side)
            end

            def declared_sample(name) = @samples.fetch(name) { raise LoweringError, "the sample #{name.inspect} is not declared" }

            private

            # The row of a play of +name+ at +frequency+, going +back+ at its end, at +loudness+ out of the mix's
            # full, shaped by +envelope+ (nil or plain for none), logging +logged+ as it comes round: where its
            # recording is in sound memory, the voice's pitch, the loudness (Runtime::Recordings works the
            # voice's volume out of it, as the interpreter's mix does), and the count the
            # interpreter's mix keeps. Its number in "recording_plays", the same one for a play alike and heard
            # where +pan+ puts it alike.
            def play_row(name, frequency, back, loudness, envelope, logged, pan: nil, keeps_side: false)
              declared = declared_sample(name)
              info = Assets::Sample.of(declared)
              clock = CONSOLE.sample_clock(declared.rate)
              step = IR::Mixing.step(info, frequency, clock.rate)
              refuse_unreadable_play!(name, step, back)
              advance = step * clock.samples_a_frame
              shape = envelope unless envelope.nil? || envelope.plain?
              row = [[name, back], recording_pitch(step), loudness, info.length, back,
                     advance >> VBlank::Audio::Sound::STEP_SHIFT, advance & ((1 << VBlank::Audio::Sound::STEP_SHIFT) - 1),
                     logged, @samples.keys.index(name), shape ? shape.packed : 0]
              play = [row, keeps_side ? Runtime::Recordings::KEPT : VBlank::Audio::Pan.shares_word(pan)]
              @plays << play unless @plays.include?(play)
              @plays.index(play)
            end

            # Reference#exec_stop_sample (Reference::Mixer#stop): the recording's places freed, or every place.
            def emit_stop_sample(node)
              name = node.name ? @samples.keys.index(node.name) : Runtime::Recordings::ALL
              runtime_call("rt_recordings_stop_unbroken", [Build.int(name), Build.int(sound_entry_number([:stop_sample]))])
            end

            # The voice's pitch for a play read +step+ samples of its recording for each of the mix's, in
            # 65536ths: the chip reads 4096ths of a sample for each of its 44100 a second, which is the rate
            # the mix runs at (Console::Description#recording_voice_hz), so a sixteenth of the step.
            def recording_pitch(step) = (step / 16.0).round.clamp(1, SPUWrites::PITCH_TOP)

            # A play the chip cannot read with the interpreter's count: one read more than four times as fast
            # as the chip plays (its pitch register reads at most 3FFFh, Beetle PSX spu.c), and one so fast
            # that a single sample of the mix goes past the whole part a recording holds (the interpreter logs
            # that once, where the program's count would log each time round).
            def refuse_unreadable_play!(name, step, back)
              if step / 16.0 > SPUWrites::PITCH_TOP
                raise LoweringError, "The sample #{name.inspect} plays more than four times faster than its recording. A " \
                                     "PlayStation cannot read a recording that fast. To fix this, play it at a lower note."
              end
              return unless back.positive? && step > (back << VBlank::Audio::Sound::STEP_SHIFT)

              raise LoweringError, "The sample #{name.inspect} plays so fast that one step goes past the whole part it " \
                                   "holds. To fix this, hold it from an earlier point, or play it at a lower note."
            end

            # The section of the game's songs (PS1::Music), each note's sound-log entries numbered among the rest.
            def music_section
              words = @music.words(sound_voicing, recordings: self) { |entry| sound_entry_number(entry) }
              @music.section(words)
            end

            # Reference#exec_enable_sound: the chip let out at its loudest (rt_sound_on), then the main
            # volume the game named, if it named one (SPUWrites.main_volume_writes).
            def emit_enable_sound(_node)
              runtime_call("rt_sound_on_unbroken", [])
              emit_enabled_entry([:enabled, *@program.main_volume])
            end

            # ...its writes and its log entry, made where the game says it, the interrupt held off.
            def emit_enabled_entry(entry)
              @asm.interrupts_off
              SPUWrites.for_entry(entry, sound_voicing).each do |write|
                routine, numbers = Runtime::Sound.call_for(write)
                runtime_call(routine, numbers.map { |number| Build.int(number) })
              end
              runtime_call("rt_sound_log", [Build.int(sound_entry_number(entry))])
              @asm.interrupts_on
            end

            # Reference#exec_beep: the beep resolved as the interpreter resolves it.
            def emit_beep(node)
              effect = VBlank::Audio::Sound.resolve_effect(node.tone, duty: node.duty, decay: node.decay,
                                                                      volume: node.volume, defined: @defined_sounds)
              emit_own_sound([:beep, effect], Reference::Player::BEEP_CHANNEL)
            end

            # Reference#exec_noise: the hit resolved as the interpreter resolves it.
            def emit_noise(node)
              hit = VBlank::Audio::Sound.resolve_noise(node.preset, pitch: node.pitch, decay: node.decay,
                                                                    volume: node.volume, metallic: node.metallic)
              emit_own_sound([:noise, hit], nil)
            end

            # Reference#exec_wave's entry.
            def emit_wave(node)
              emit_own_sound([:wave, { shape: node.shape, frequency: node.frequency, volume: node.volume }], Reference::Player::WAVE_CHANNEL)
            end

            def emit_stop_wave(_node) = emit_own_sound([:stop_wave], Reference::Player::WAVE_CHANNEL)

            # Reference#exec_play_song: the tune named, for the pass's end to take up, or played
            # from here.
            def emit_play_song(node)
              emit_request_row(node)
              routine = plays_at_call?(node) ? "rt_music_play_now_here" : "rt_music_play_sent"
              runtime_call(routine, [Build.int(@music.number(node.name))])
            end

            def emit_stop_music(_node) = runtime_call("rt_music_stop_sent", [])
            def emit_hold_music(node) = runtime_call(node.held ? "rt_music_hold_tune_sent" : "rt_music_release_tune_sent", [])

            # Reference#exec_play_from_list: the song at the place the game works out, of the list.
            def emit_play_from_list(node)
              emit_request_row(node)
              routine = plays_at_call?(node) ? "rt_music_play_from_list_now_here" : "rt_music_play_from_list_sent"
              runtime_call(routine, [node.which, Build.int(@music.list_number(node.name))])
            end

            # Reference#exec_play_sound_effect: the effect at the place the game works out, of the list.
            def emit_play_sound_effect(node)
              emit_request_row(node)
              routine = plays_at_call?(node) ? "rt_sfx_play_now_here" : "rt_sfx_play_sent"
              runtime_call(routine, [node.which, Build.int(@music.effect_list_number(node.name))])
            end

            # A request sent at a screen row carries that row to the queue (Runtime::DriverTimer's
            # ROW, kept a row up so nought is none), and for a row that is a fraction how far into
            # it, in the units the driver's wakes count a line in. Only a driver's timer hears
            # anything between blanks, so no other game is told.
            def emit_request_row(node)
              return unless IR::Tunes.effect_interrupt_rate(@program)
              return emit_request_now if node.at_call
              return if node.sent_after_rows.nil?

              whole = node.sent_after_rows.floor
              store_request_word(Runtime::DriverTimer::ROW, whole + 1)
              fraction = node.sent_after_rows - whole
              return if fraction.zero?

              units = Runtime::DriverTimer.plan_of(@program).units
              units_past = (fraction * units).ceil
              # A call on the same line is one unit past its start, and this row is after it
              # (Runtime::DriverTimer.plan_of).
              units_past = [units_past, 2].max if Lowering::Sound.asks_at_call?(@program)
              store_request_word(Runtime::DriverTimer::ROW_FRACTION, units_past)
            end

            # A request with `now: true` on the timer: the music volume first, for a game
            # that sets one, then the row that has the queue stamp it with the call's line.
            def emit_request_now
              @asm.jal("rt_timer_send_level") if Music.follows_level?(@program) && Sound.songs?(@program)
              store_request_word(Runtime::DriverTimer::ROW, Runtime::DriverTimer::ROW_OF_NOW)
            end

            # Whether +node+ is played where the game asks: `now: true` with no timer, since
            # on a timer it is sent stamped with the moment of the call.
            def plays_at_call?(node) = node.at_call && !IR::Tunes.effect_interrupt_rate(@program)

            def store_request_word(place, value)
              @asm.li(:t0, value)
              @asm.sw(:t0, Runtime.at(@memory, place), :gp)
            end

            # The game's own sound, +entry+ on +channel+ (nil for one that takes no voice from a
            # song's note): asked for here, and played at the pass's end by rt_own_sound from its
            # record.
            def emit_own_sound(entry, channel)
              runtime_call("rt_own_sound_sent", [Build.int(own_sound_record(entry, channel))])
            end

            # Where +entry+'s record is in "own_sounds", in bytes, the same one for a sound asked
            # for twice. A record is halfwords: the entry's number in the sound log, the channel,
            # how many writes there are, and each write as Runtime::Sound.command_for gives it.
            def own_sound_record(entry, channel)
              @own_sound_records[entry] ||= begin
                writes = SPUWrites.for_entry(entry, sound_voicing).map { |write| Runtime::Sound.command_for(write) }
                record = [sound_entry_number(entry), channel || 0, writes.size, *writes.flatten]
                at = @own_sound_halves.size * 2
                @own_sound_halves.concat(record.map { |half| half & 0xFFFF })
                at
              end
            end

            def own_sounds_section
              asm = R3000.new("own sounds", holds: TABLES_HOLDING)
              asm.label("own_sounds")
              asm.data_halves(@own_sound_halves.empty? ? [0] : @own_sound_halves)
              asm.align
              asm.section
            end

            # The number the program's sound log keeps +entry+ as, the next one the first time.
            def sound_entry_number(entry) = @sound_entry_numbers[entry] ||= (@sound_entries << entry).size - 1
          end
        end
      end
    end
  end
end
