# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        class Lowering
          # SOUND, lowered for a Genesis: each sound statement the chip writes its entry of the interpreter's
          # sound log means (ChipWrites), each made by a call of the runtime's (Runtime::Sound), and then the
          # entry's number added to the cartridge's own sound log (rt_sound_log), which a run reads back as
          # the interpreter's words (#sound_entries). Mixed into Lowering.
          module Sound
            STATEMENT_KINDS = %i[
              enable_sound beep noise wave stop_wave play_song stop_music hold_music play_from_list
              play_sound_effect play_sample stop_sample
            ].freeze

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

            # Whether +program+ makes any sound.
            def self.sounds?(program) = program.walk.any? { |node| STATEMENT_KINDS.include?(node.kind) }

            # Whether +program+ plays songs, and so carries their player (Runtime::Music).
            def self.songs?(program)
              program.walk.any? { |node| %i[song play_song stop_music hold_music play_from_list play_sound_effect].include?(node.kind) }
            end

            # Whether +program+ makes a sound of its own on the chips (`beep`, `noise`,
            # `stop_wave`), which the Z80's song player takes as requests (Runtime::ClockPlayer).
            def self.own_sounds?(program)
              kinds = program.walk.map(&:kind)
              return :wave if kinds.include?(:wave)

              kinds.intersect?(%i[beep noise stop_wave])
            end

            # Whether +program+ holds its music, so its player looks (Runtime::Music::TUNE_HELD).
            def self.holds_music?(program) = program.walk.any? { |node| node.kind == :hold_music }

            # What the plays and the recordings are to the author, for a cartridge too full for them.
            PLAYS = M68000::Holding.new(what: "the game's recordings", fix: "play fewer different recordings, or shorter ones")

            # Whether a song of +program+ has a part that plays a recording.
            def self.recorded_song_parts?(program)
              program.walk.any? { |node| node.kind == :song && node.voices.any? { |part| IR::Tunes.part_kind(part) == :recorded } }
            end

            # Whether +program+ plays recordings, of its own or as a song's part, and so carries their count and
            # the sound processor's program (Runtime::Recordings).
            def self.samples?(program)
              program.walk.any? { |node| node.kind == :play_sample } ||
                program.walk.any? { |node| node.kind == :song && node.voices.any? { |part| IR::Tunes.part_kind(part) == :recorded } }
            end

            # Whether the Z80 plays this game's recorded song parts: it plays the songs (the test
            # build of the clock driver), and every recording in the game is a song part's.
            def self.z80_recorded_parts?(program)
              return false unless Runtime::ClockDriver.wanted? && Runtime::ClockDriver.plays_songs? && Runtime::ClockDriver.reads_rom?

              kinds = program.walk.map(&:kind)
              !kinds.intersect?(%i[play_sample stop_sample]) && samples?(program)
            end

            # The table of the game's plays, one row each (Runtime::Recordings), labelled "recording_plays", and
            # each recording it plays, as the bytes the DAC takes: from nought to 255, the middle quiet.
            def recordings_sections
              table = M68000.new("recording plays", holds: PLAYS)
              table.label("recording_plays")
              @plays.each do |name, length, back, advance, logged, step, side|
                Runtime::Recordings.emit_row(table, start: recording_label(name), length: length, back: back, advance: advance, logged: logged,
                                                    name: @samples.keys.index(name), step: step, side: (side if @sides))
              end
              table.data_words(0) if @plays.empty? # a label has to be somewhere
              [table.section, *@plays.map { |name, *| recording_kept_as(name) }.uniq.map { |name| recording_section(name) }]
            end

            # The label of the bytes a play of recording +name+ reads.
            def recording_label(name) = "recording #{recording_kept_as(name)}"

            # The recording whose bytes the cartridge keeps for +name+: the first one declared with the
            # same samples. A row of the table carries everything else about a play (how fast it is
            # read, where it goes back to, and which recording it is to the game), so recordings
            # declared under several names with the same samples read one copy of them.
            def recording_kept_as(name)
              bytes = @samples.fetch(name).bytes
              @samples.each_key.find { |other| @samples.fetch(other).bytes == bytes }
            end

            def recording_section(name)
              asm = M68000.new(recording_label(name), holds: PLAYS)
              asm.label(recording_label(name))
              asm.data_bytes(@samples.fetch(name).bytes.unpack("c*").map { |sample| sample + 128 })
              asm.section
            end

            # The recordings' names, by the number a place playing one keeps (Runtime::Recordings).
            def recording_names = @samples.keys

            # Whether a song has a part that plays a recording.
            def recorded_parts? = @music.recorded_parts?

            # The row a note of a recorded part plays (Reference::Mixer#start_music_note): recording +name+ read at
            # +frequency+, from its start, back to where it holds from at its end. Nothing is logged as it comes
            # round. A Genesis plays a recording all or nothing, so a loudness is the log's alone, and a shape
            # is one thing it does not do yet. Its number in "recording_plays". +chip_envelope+ is
            # another console's sound chip's bytes for the shape, which nothing here reads. +pan+ is where
            # the note sits between the speakers: the sixth FM voice, which the DAC plays through, sounds from
            # the left, the right or both, so the nearest of the three (Audio::Pan.side_of). +walks+ asks for a
            # row whose place is walked a sample at a time, for a part with a note that glides: every place here is.
            # A glide that names no side of its own (+keeps_side+) keeps the note's: its row's side is
            # Runtime::Recordings::SIDE_KEPT. A loudness is the log's alone here, kept or not (+keeps_loudness+).
            # +fade_out+ (Audio::Score's +note_fade_out+) is in the notes' shapes already; a recording here has none.
            def recorded_note_row(name, frequency, _volume, envelope = nil, chip_envelope: nil, pan: nil, walks: false,
                                  keeps_loudness: false, keeps_side: false, fade_out: nil)
              _ = [walks, keeps_loudness, fade_out]
              info = Assets::Sample.of(declared_sample(name))
              shape = envelope || info.envelope
              if shape && !shape.plain?
                raise NotMadeYet.new("The song part that plays #{name.inspect} has a shape (`envelope:`). The Genesis build does not make " \
                                     "that yet.", part: "recordings with a shape")
              end

              side = keeps_side ? Runtime::Recordings::SIDE_KEPT : SPEAKER_BITS_BY_SIDE.fetch(Audio::Pan.side_of(pan))
              play_row(name, frequency, info.loop_length, Runtime::Recordings::NOT_LOGGED, side: side)
            end

            # The speakers' bits of the sixth FM voice for each side Audio::Pan.side_of names (nil both).
            SPEAKER_BITS_BY_SIDE = { nil => ChipWrites::BOTH_SPEAKERS, left: ChipWrites::LEFT_SPEAKER, right: ChipWrites::RIGHT_SPEAKER }.freeze

            def declared_sample(name) = @samples.fetch(name) { raise LoweringError, "the instrument #{name.inspect} is not declared" }

            # Every entry of the sound log the cartridge can write, by the number it writes.
            def sound_entries = @sound_entries.dup

            # What the writes for this game's sound-log entries are worked out with.
            def sound_voicing = ChipWrites::Voicing.new(parts: @music.parts, effects: @music.effect_names)

            # The section of the game's songs (Genesis::Music), each note's sound-log entries numbered among
            # the rest.
            def music_section
              words = @music.words(sound_voicing, recordings: self) { |entry| sound_entry_number(entry) }
              @music.section(words)
            end

            # The songs as the Z80 reads them (Z80SongTable), for a game built with the Z80 clock
            # driver and its cartridge reader.
            def z80_song_section = Genesis::Z80SongTable.new(@program).section { |entry| sound_entry_number(entry) }

            # Whether the songs' notes in the section #music_section made are narrow
            # (SongTable.kind_entry).
            def narrow_song_notes? = @music.narrow_notes?

            # Whether the table of #music_section keeps notes as kinds, and what the table came to
            # in each form (Music::TableChoice).
            def kind_notes? = @music.kind_notes?
            def song_table = @music.table_choice

            private

            def prepare_sound
              @sound_entries = []
              @sound_entry_numbers = {}
              @defined_sounds = @program.walk.select { |node| node.kind == :define_sound }.to_h { |node| [node.name, node.effect] }
              @music = Genesis::Music.new(@program, song_notes: @song_notes)
              if Runtime::ClockDriver.plays_songs?
                refuse_unmade_z80_song_parts!
                refuse_too_many_ring_requests!
                refuse_waves_faster_than_wakes_carry!
              end
              @samples = @program.walk.select { |node| node.kind == :sample }.to_h { |node| [node.name, node] }
              @plays = [] # each play's row of "recording_plays"
              # A game with a recorded note off the middle names each play's side (Runtime::Recordings::SIDES).
              @sides = IR::Tunes.recorded_pans?(@program)
            end

            # What the Z80 song player (Runtime::ClockPlayer) does not make yet, in plain words. The
            # songs' own table refuses what its notes ask (Z80SongTable). This refuses what the
            # game asks around them.
            def refuse_unmade_z80_song_parts!
              Genesis::Z80SongTable.new(@program).data
              recorded = Lowering::Sound.recorded_song_parts?(@program)
              asked = {
                "a song part that plays a recording, in a game with sound effects (the sound processor does not have the time to start an effect and a recorded note together)" => recorded && @music.effects?,
                "a song part that plays a recording, in a game that sets the music volume" => recorded && Genesis::Music.follows_level?(@program),
                "a song part that plays a recording, in a game that makes a `wave` (the sound processor does not have the time to write the wave and start a recorded note together)" => recorded && Lowering::Sound.own_sounds?(@program) == :wave,
                "a song part that plays a recording, in a game that plays recordings of its own (`play_sample`)" => recorded && @program.walk.any? { |node| %i[play_sample stop_sample].include?(node.kind) },
                "sound effects, in a player built without room for them" => @music.effects? && !Runtime::ClockDriver.holds_voices?,
                "sound effects that start on a tick of the effects' count (`effects_start: :on_next_tick`)" => @music.effects? && IR::Tunes.effects_start_on_tick?(@program),
                "a song asked for with `this_frame: true`" => @program.walk.any? { |node| %i[play_song play_from_list].include?(node.kind) && node.this_frame },
                "a song that starts the sound effects' count" => !IR::Tunes.effect_count_at_song_start(@program).nil?
              }.find { |_, found| found }&.first
              return unless asked

              raise NotMadeYet.new("This game uses #{asked}. The Genesis song player on the sound processor does not make that yet. " \
                                   "To fix this, take it out of the game.", part: asked)
            end

            # A game that can ask more sound requests in one pass than the Z80's ring can hold
            # (see SoundRequestsPerPass) is refused, in plain words, rather than built to lose the
            # pass's sound.
            def refuse_too_many_ring_requests!
              plan = Runtime::Wakes.plan_of(@program)
              waiting = SoundRequestsPerPass.batches_waiting(plan.wake, Runtime::Wakes.lines_a_frame)
              left_over = Lowering::Sound.own_sounds?(@program) == :wave ? SoundRequestsPerPass.wave_bytes_left_over(wave_requests_asked_per_pass) : 0
              allowed = SoundRequestsPerPass.most_allowed(waiting, left_over: left_over)
              asked = SoundRequestsPerPass.new(@program) { |node| requests_asked_by(node) }.most_asked + (Runtime::ClockDriver.follows_level? ? 1 : 0)
              return if asked <= allowed

              raise LoweringError, "This game can ask for #{asked} sound requests in one pass. The Genesis sound processor " \
                                   "can take #{allowed} in one pass with the sound driver it has. The sounds that do not fit " \
                                   "would be lost. To fix this, ask for fewer sounds in one pass, " \
                                   "or wake the sound driver more often."
            end

            # The requests of wave writes a wave statement puts in the ring.
            def wave_write_requests(node) = node.kind == :wave ? wave_changes_of([:wave, wave_params(node)]).each_slice(4).count : 0

            def wave_requests_per_pass
              SoundRequestsPerPass.new(@program) { |node| wave_write_requests(node) }
            end

            # The most requests of wave writes the game can ask in one pass.
            def wave_requests_asked_per_pass = wave_requests_per_pass.most_asked

            # The sound processor carries out a wave's writes four requests a wake
            # (ClockDriver#emit_take_batches), whatever else a wake does. A wave the code makes on
            # every pass for as long as the game runs is more than the wakes carry if the waves
            # asked on a pass are more than the wakes between two passes carry. A game that makes
            # them now and then, or only at a burst the ring holds (#refuse_too_many_ring_requests!)
            # is built, since the wakes drain a burst before the next. A loop that counts as many
            # times as a variable says is a number of waves the build cannot know, and is refused.
            def refuse_waves_faster_than_wakes_carry!
              return unless Lowering::Sound.own_sounds?(@program) == :wave

              refuse_wave_in_uncounted_loop!
              plan = Runtime::Wakes.plan_of(@program)
              asked = wave_requests_per_pass.per_pass_rate
              carried = SoundRequestsPerPass.wave_requests_carried_per_pass(plan.wake, Runtime::Wakes.lines_a_frame)
              return if asked <= carried

              rate = IR::Tunes.effect_interrupt_rate(@program).to_r
              needed = (rate * asked / carried).ceil
              raise LoweringError, "This game makes a wave on every pass. At #{wake_rate_text(rate)} wakes a second, the sound processor " \
                                   "can play only #{(carried / 2.0).floor(1)} of a wave on a pass, so the waves would pile up and be lost. " \
                                   "To fix this, make the sound driver wake at least #{needed} times a second " \
                                   "(`sound_driver interrupts_per_second: #{needed}`), or make the wave less often."
            end

            def wake_rate_text(rate) = rate.denominator == 1 ? rate.numerator : rate.to_f

            def refuse_wave_in_uncounted_loop!
              loop_node = @program.walk.find do |node|
                node.kind == :repeat && node.count.kind != :int && node.each.any? { |inner| inner.kind == :wave }
              end
              return unless loop_node

              raise LoweringError, "This game makes a `wave` in a loop that repeats as many times as a variable says. " \
                                   "The build cannot know how many waves that is, so it cannot know that the sound processor " \
                                   "can play them. To fix this, make the wave outside the loop, or repeat a fixed number of times."
            end

            # How many requests the statement +node+ puts in the ring: a song, an effect or a stop
            # is one; a beep, a noise or a wave is each of its chip writes, its log entry and the
            # stops of what a song's note on its voice was doing (#emit_game_sound_on).
            def requests_asked_by(node)
              case node.kind
              when :play_song, :stop_music, :hold_music, :play_from_list, :play_sound_effect then 1
              when :beep then game_sound_stops + entry_requests([:beep, beep_effect(node)])
              when :noise then entry_requests([:noise, noise_hit(node)])
              when :wave then game_sound_stops + entry_requests([:wave, wave_params(node)])
              when :stop_wave then game_sound_stops + entry_requests([:stop_wave])
              else 0
              end
            end

            def entry_requests(entry)
              return wave_changes_of(entry).each_slice(4).count + 1 if entry.first == :wave && Runtime::ClockDriver.plays_songs?

              ChipWrites.for_entry(entry, sound_voicing).size + 1
            end

            # What a wave sends the FM chip beyond the voice's setup: the writes that differ from
            # wave to wave.
            def wave_changes_of(entry)
              writes = ChipWrites.wave_changes(entry.last)
              raise LoweringError, "a wave writes #{writes.inspect}, which is not the FM chip's first part alone" unless writes.all? { |write| write.first == :fm && write[1] < 0x100 }

              writes
            end

            def game_sound_stops
              [Genesis::Music.wobbles?(@program), Genesis::Music.steps_shapes?(@program), Genesis::Music.swells_under_level?(@program)].count(true)
            end

            # The row of a play of +name+ at +frequency+, going +back+ at its end and logging +logged+ as it comes
            # round: how fast it is read as the interpreter works it out (IR::Mixing.step), and how far that goes
            # in a frame, and the speakers it plays from, both for the game's own. Its number.
            def play_row(name, frequency, back, logged, side: ChipWrites::BOTH_SPEAKERS)
              declared = declared_sample(name)
              info = Assets::Sample.of(declared)
              clock = Console::GENESIS.sample_clock(declared.rate)
              step = IR::Mixing.step(info, frequency, clock.rate)
              row = [name, info.length, back, step * clock.samples_a_frame, logged, Runtime::Recordings.z80_step(step, clock.rate), side]
              @plays << row unless @plays.include?(row)
              @plays.index(row)
            end

            # Reference#exec_play_sample (Reference::Mixer#start).
            def emit_play_sample(node)
              info = Assets::Sample.of(declared_sample(node.name))
              frequency = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(node.pitch || info.note || :C4)
              back = node.loop ? (info.loop_length.positive? ? info.loop_length : info.length) : 0
              row = play_row(node.name, frequency, back, sound_entry_number([:sample, node.name]))
              runtime_call("rt_recordings_play", [Build.int(row)])
            end

            # Reference#exec_stop_sample (Reference::Mixer#stop): the recording's place freed, or the place.
            def emit_stop_sample(node)
              name = node.name ? @samples.keys.index(node.name) : Runtime::Recordings::ALL
              runtime_call("rt_recordings_stop", [Build.int(name), Build.int(sound_entry_number([:stop_sample]))])
            end

            # Reference#exec_play_song: the tune named, from the next frame or from here.
            def emit_play_song(node)
              runtime_call(node.this_frame ? "rt_music_play_now" : "rt_music_play", [Build.int(@music.number(node.name))])
            end

            def emit_stop_music(_node) = runtime_call("rt_music_stop", [])
            def emit_hold_music(node) = runtime_call(node.held ? "rt_music_hold_tune" : "rt_music_release_tune", [])

            # Reference#exec_play_from_list: the song at the place the game works out, of the list.
            def emit_play_from_list(node)
              routine = node.this_frame ? "rt_music_play_from_list_now" : "rt_music_play_from_list"
              runtime_call(routine, [node.which, Build.int(@music.list_number(node.name))])
            end

            # Reference#exec_play_sound_effect: the effect at the place the game works out, of the list.
            def emit_play_sound_effect(node)
              runtime_call(node.this_frame ? "rt_sfx_play_now" : "rt_sfx_play", [node.which, Build.int(@music.effect_list_number(node.name))])
            end

            # Reference#exec_wave's entry.
            def wave_params(node) = { shape: node.shape, frequency: node.frequency, volume: node.volume }

            def emit_wave(node)
              emit_game_sound_on(Reference::Player::WAVE_CHANNEL)
              emit_sound_entry([:wave, wave_params(node)])
            end

            def emit_stop_wave(_node)
              emit_game_sound_on(Reference::Player::WAVE_CHANNEL)
              emit_sound_entry([:stop_wave])
            end

            # Reference::Player#game_sound_on: a note of a song's wobbles no more on +channel+.
            def emit_game_sound_on(channel)
              sound_call("rt_music_stop_wobble", [Build.int(channel)]) if Genesis::Music.wobbles?(@program)
              sound_call("rt_music_stop_shapes", [Build.int(channel)]) if Genesis::Music.steps_shapes?(@program)
              sound_call("rt_music_stop_swell", [Build.int(channel)]) if Genesis::Music.swells_under_level?(@program)
            end

            # A routine of the game's own sound: made now, or, in a game whose sound is on a
            # driver's timer, put in the queue to be made as the pass ends (Runtime::Wakes::DEFER).
            def sound_call(name, args) = runtime_call(sound_on_wakes? ? "#{Runtime::Wakes::DEFER}#{name}" : name, args)

            # Whether the game's sound plays on a driver's timer: the same games Genesis#build_try
            # gives a wake plan.
            def sound_on_wakes? = Runtime::Wakes.wanted?(@program)

            # Reference#exec_enable_sound.
            def emit_enable_sound(_node)
              runtime_call("rt_sound_on", [])
              emit_sound_entry([:enabled])
            end

            # Reference#exec_beep: the beep resolved as the interpreter resolves it.
            def emit_beep(node)
              emit_game_sound_on(Reference::Player::BEEP_CHANNEL)
              emit_sound_entry([:beep, beep_effect(node)])
            end

            def beep_effect(node)
              VBlank::Audio::Sound.resolve_effect(node.tone, duty: node.duty, decay: node.decay,
                                                             volume: node.volume, defined: @defined_sounds)
            end

            # Reference#exec_noise: the hit resolved as the interpreter resolves it.
            def emit_noise(node)
              emit_sound_entry([:noise, noise_hit(node)])
            end

            def noise_hit(node)
              VBlank::Audio::Sound.resolve_noise(node.preset, pitch: node.pitch, decay: node.decay,
                                                              volume: node.volume, metallic: node.metallic)
            end

            # +entry+'s chip writes, then its number into the cartridge's sound log.
            def emit_sound_entry(entry)
              return emit_wave_entry(entry) if entry.first == :wave && Runtime::ClockDriver.plays_songs?

              ChipWrites.for_entry(entry, sound_voicing).each do |write|
                command, *numbers = Runtime::Sound.command_for(write)
                sound_call(Runtime::Sound::ROUTINES.fetch(command), numbers.map { |number| Build.int(number) })
              end
              sound_call("rt_sound_log", [Build.int(sound_entry_number(entry))])
            end

            # A wave's chip writes, four to a request where the Z80 plays the songs (the ring holds
            # a page, and a wave is about thirty writes: ClockPlayer#emit_own_fm_pairs). Each number
            # is two writes, a register and its value each, high byte first; a pair that is no write
            # has the register ClockPlayer::FM_PAIR_NONE.
            def emit_wave_entry(entry)
              writes = wave_changes_of(entry)

              # The entry goes first, so it is logged on the wake that takes the batch while the
              # writes go on over a few (ClockDriver#emit_take_batches); the interpreter logs only
              # the entry, at the pass end. The registers every wave sets alike were written once
              # as the game started (Runtime::Wakes#emit_start).
              sound_call("rt_sound_log", [Build.int(sound_entry_number(entry))])
              Runtime::ClockPlayer.fm_pair_requests(writes).each do |numbers|
                sound_call("rt_fm_write_pairs", numbers.map { |number| Build.int(number) })
              end
            end

            # The number the cartridge's sound log keeps +entry+ as, the next one the first time.
            def sound_entry_number(entry) = @sound_entry_numbers[entry] ||= (@sound_entries << entry).size - 1
          end
        end
      end
    end
  end
end
