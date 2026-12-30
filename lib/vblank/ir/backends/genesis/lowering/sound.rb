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
              return emit_sound_statement_unticked(node) unless Runtime::Sound.blank_ticks?(@memory)

              # The blank interrupt moves the sound on while a pass runs
              # (Runtime::Frame#emit_blank_tick), and leaves it alone for as long as this is set: a
              # statement is a few calls into the chips and the sound log, and a frame of the player
              # must not fall between them.
              @asm.move(:w, @asm.imm(1), runtime_at(Runtime::Sound::STATEMENT_RUNNING))
              emit_sound_statement_unticked(node)
              @asm.clr(:w, runtime_at(Runtime::Sound::STATEMENT_RUNNING))
            end

            def emit_sound_statement_unticked(node)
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

            # Whether +program+ makes any sound, or has a song. A song carries its player, which
            # calls the sound routines, so a game that declares one and never plays it carries them.
            def self.sounds?(program)
              program.walk.any? { |node| node.kind == :song || STATEMENT_KINDS.include?(node.kind) }
            end

            # Whether +program+'s sound goes on once it is over (IR::Tunes.plays_past_end?). A beep
            # or a noise counts with a song here: the chip sounds its note until the wait at the end
            # of a pass stops it.
            def self.plays_past_end?(program) = IR::Tunes.plays_past_end?(program, also_kinds: %i[beep noise])

            # Whether +program+ plays songs, and so carries their player (Runtime::Music).
            def self.songs?(program)
              program.walk.any? { |node| %i[song play_song stop_music hold_music play_from_list play_sound_effect].include?(node.kind) }
            end

            # Whether +program+ makes a sound of its own on the chips (`beep`, `noise`,
            # `stop_wave`), which the Z80's song player takes as requests (Runtime::ClockPlayer).
            def self.own_sounds?(program)
              kinds = program.walk.map(&:kind)
              return :wave if kinds.include?(:wave)

              kinds.intersect?(%i[beep noise stop_wave play_sample stop_sample])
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
              plays_samples?(program) ||
                program.walk.any? { |node| node.kind == :song && node.voices.any? { |part| IR::Tunes.part_kind(part) == :recorded } }
            end

            # Whether the Z80 plays this game's recordings, a song part's or the game's own
            # (`play_sample`): it plays the songs (the test build of the clock driver).
            def self.z80_recordings?(program)
              Runtime::ClockDriver.wanted? && Runtime::ClockDriver.plays_songs? && Runtime::ClockDriver.reads_rom? && samples?(program)
            end

            # Whether the blank interrupt moves the sound on as a pass runs, and the sound requests
            # of a pass wait in a queue for the pass's end (Runtime::Sound.blank_ticks?): a game
            # with sound, no timer of its driver's, no recording (the 68000 and the sound processor
            # then share the sound) and no sound processor driver. The one place this is decided:
            # the build reserves the queue by it (Genesis.build_try), and the interpreter stamps a
            # request at the pass's end by it (Console::GenesisKit#holds_sound_requests_to_pass_end?).
            def self.requests_held_by_blank?(program)
              sounds?(program) && !samples?(program) && !Runtime::Wakes.wanted?(program) && !Runtime::ClockDriver.wanted?
            end

            # Whether the game plays a recording itself (`play_sample`), as the Z80 does in such a
            # game.
            def self.plays_samples?(program)
              chip = IR::ChipSounds.of(program, Console::GENESIS)
              program.walk.any? { |node| node.kind == :play_sample && !chip&.play?(node.name) }
            end

            # The sounds the game plays by name on the FM chip, and their voices; nil for none.
            def chip_plays
              return @chip_plays if defined?(@chip_plays)

              @chip_plays = IR::ChipSounds.of(@program, Console::GENESIS)
            end

            def chip_play?(name) = !!chip_plays&.play?(name)

            def emit_chip_play(node)
              return if IR::ChipSounds.volume(node.volume).zero? # a muted play takes no voice

              frequency = IR::ChipSounds.frequency(chip_plays, node.name, node.pitch)
              row = [node.name, frequency, IR::ChipSounds.volume(node.volume)]
              @chip_rows ||= []
              @chip_rows << row unless @chip_rows.include?(row)
              number_chip_entries(row)
              sound_call("rt_chip_play", [Build.int(@chip_rows.index(row))])
            end

            # Reference::Player#preload_chip_voices.
            def emit_chip_preload
              name = chip_plays&.preloaded_sound
              return unless name

              chip_plays.channels.each do |channel|
                emit_sound_entry([:instrument, channel, chip_plays.sounds.fetch(name).instrument])
              end
              runtime_call("rt_chip_preloaded", [])
            end

            # A sound not played by name has no note to stop.
            def emit_chip_stop(node)
              number = node.name ? chip_plays.sounds.keys.index(node.name) : Runtime::ChipSounds::ALL
              sound_call("rt_chip_stop", [Build.int(number)])
            end

            # The log entries of a play of +row+ on each voice, numbered now that the sounds are
            # logged by number, and of its note keyed off.
            def number_chip_entries(row)
              name, frequency, volume = row
              chip_plays.channels.each do |channel|
                chip_entries(channel, name, frequency, volume).each { |entry| sound_entry_number(entry) }
              end
            end

            # What the log gets for +name+ on +channel+: its instrument loaded, its note struck, and
            # the note keyed off.
            def chip_entries(channel, name, frequency, volume)
              [[:instrument, channel, chip_plays.sounds.fetch(name).instrument],
               IR::Tunes.voice_entry(channel, name, frequency, volume),
               IR::Tunes.voice_entry(channel, name, 0, 0)]
            end

            # The writes of the chip that +entry+ means, the voice holding the instrument of the
            # sound it names.
            def chip_writes(entry)
              channel = entry[1]
              patches = entry.first == :voice ? { channel => chip_plays.sounds.fetch(entry[2]).instrument } : {}
              ChipWrites.for_entry(entry, patches: patches).map { |write| write.drop(1) }
            end

            # The plays' table ("chip_plays", a row for each), the lists of writes it names, and
            # what keys a note off ("chip_offs", for each sound and voice).
            def chip_sections
              table = M68000.new("chip plays", holds: plays_holding)
              lists = M68000.new("chip writes", holds: plays_holding)
              offs = M68000.new("chip offs", holds: plays_holding)
              table.label("chip_plays")
              (@chip_rows || []).each_with_index { |row, number| emit_chip_row(table, lists, row, number) }
              table.data_words(0) if @chip_rows.nil? # a label has to be somewhere
              offs.label("chip_offs")
              chip_plays.sounds.each_key do |name|
                chip_plays.channels.each do |channel|
                  off = IR::Tunes.voice_entry(channel, name, 0, 0)
                  offs.data_words(ChipWrites.key_code(ChipWrites.fm_voice(channel)), sound_entry_number(off))
                end
              end
              [table.section, lists.section, offs.section, *(return_sections if chip_plays.borrowed)]
            end

            # For each instrument the songs load on the borrowed channel, by its number, the writes
            # that load it again as the voice goes back, and the log entry ("chip_returns").
            def return_sections
              table = M68000.new("chip returns", holds: plays_holding)
              lists = M68000.new("chip return writes", holds: plays_holding)
              table.label("chip_returns")
              patches = @music&.kept_patches || []
              patches.each_with_index do |patch, number|
                entry = [:instrument, chip_plays.borrowed_channel, patch]
                label = "chip return writes #{number}"
                writes = chip_writes(entry)
                lists.label(label)
                lists.data_words(writes.size - 1, *writes.flatten)
                table.data_longs(label)
                table.data_words(sound_entry_number(entry))
              end
              table.data_words(0) if patches.empty? # a label has to be somewhere
              [table.section, lists.section]
            end

            def emit_chip_row(table, lists, row, number)
              name, frequency, volume = row
              sound = chip_plays.sounds.fetch(name)
              frame = Console::GENESIS.frame_seconds
              table.data_words(chip_plays.sounds.keys.index(name), sound.held_frames(frequency, frame) || 0,
                               sound.recording_frames(frequency, frame),
                               sound.busy_frames(frequency, frame), sound.release_frames(frequency, frame))
              chip_plays.channels.each_with_index do |channel, position|
                chip_entries(channel, name, frequency, volume).first(2).each_with_index do |entry, part|
                  label = "chip writes #{number} #{position} #{part}"
                  writes = chip_writes(entry)
                  lists.label(label)
                  lists.data_words(writes.size - 1, *writes.flatten)
                  table.data_longs(label)
                  table.data_words(sound_entry_number(entry))
                end
              end
            end

            # The song table the Z80 reads the game's recordings from, which also knows each play's
            # row.
            def z80_play_table = @z80_play_table ||= Genesis::Z80SongTable.new(@program)

            # PLAYS, its fix told for this game's sounds (TwoOperatorSound.smaller_fix).
            def plays_holding
              @plays_holding ||= begin
                samples = @program.walk.select { |node| node.kind == :sample }
                PLAYS.with(fix: VBlank::Audio::TwoOperatorSound.smaller_fix(samples, PLAYS.fix))
              end
            end

            # The table of the game's plays, one row each (Runtime::Recordings), labelled "recording_plays", and
            # each recording it plays, as the bytes the DAC takes: from nought to 255, the middle quiet.
            def recordings_sections
              table = M68000.new("recording plays", holds: plays_holding)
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
              asm = M68000.new(recording_label(name), holds: plays_holding)
              asm.label(recording_label(name))
              asm.data_bytes(@samples.fetch(name).bytes.unpack("c*").map { |sample| sample + 128 })
              asm.section
            end

            # The recordings' names, by the number a place playing one keeps (Runtime::Recordings).
            def recording_names = @samples.keys

            # Whether a song has a part that plays a recording.
            def recorded_parts? = @music.recorded_parts?

            # Whether the game asks for a sound to start where it asks (`now: true`).
            def self.asks_at_call?(program)
              program.walk.any? { |node| IR::Tunes::ROW_REQUESTS.include?(node.kind) && node.at_call }
            end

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
            def sound_voicing
              plays = chip_plays&.borrowed ? chip_plays.sounds.keys : []
              ChipWrites::Voicing.new(parts: @music.parts, effects: @music.effect_names, plays: plays)
            end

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
                refuse_effect_beep_batch_with_recording!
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
              plays = Lowering::Sound.plays_samples?(@program)
              asked = {
                "a song part that plays a recording, in a game that plays recordings of its own (`play_sample`)" => recorded && @program.walk.any? { |node| %i[play_sample stop_sample].include?(node.kind) },
                "a recording of its own (`play_sample`), in a game with sound effects (the sound processor does not have the time to start an effect and a recording together)" => plays && @music.effects?,
                "a recording of its own (`play_sample`), in a game that sets the music volume" => plays && Genesis::Music.follows_level?(@program),
                "a recording of its own (`play_sample`), in a game that makes a `wave`" => plays && Lowering::Sound.own_sounds?(@program) == :wave,
                "sound effects, in a player built without room for them" => @music.effects? && !Runtime::ClockDriver.holds_voices?,
                "sound effects that start on a tick of the effects' count (`effects_start: :on_next_tick`)" => @music.effects? && IR::Tunes.effects_start_on_tick?(@program),
                "a song asked for with `now: true`" => @program.walk.any? { |node| %i[play_song play_from_list].include?(node.kind) && node.at_call },
                "a sound effect asked for with `now: true`" => @program.walk.any? { |node| node.kind == :play_sound_effect && node.at_call },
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
              allowed = SoundRequestsPerPass.most_allowed(waiting)
              asked = SoundRequestsPerPass.new(@program) { |node| requests_asked_by(node) }.most_asked + (Runtime::ClockDriver.follows_level? ? 1 : 0)
              refuse_waves_over_wake_limit!(waiting)
              return if asked <= allowed

              raise LoweringError, "This game can ask for #{asked} sound requests in one pass. The Genesis sound processor " \
                                   "can take #{allowed} in one pass with the sound driver it has. The sounds that do not fit " \
                                   "would be lost. To fix this, ask for fewer sounds in one pass, " \
                                   "or wake the sound driver more often."
            end

            # A game with a recorded song part, sound effects and a `beep` or `noise` that can ask
            # an effect and one of those in one wake is refused in plain words. A wake takes the
            # requests of every pass that waits for it (SoundRequestsPerPass.batches_waiting): one
            # pass at a wake rate over a frame's, two where the wake is up to two frames long and
            # three beyond, so an effect on one pass and a beep on the next can share it. The pass
            # the effect starts on, the effect's first note, the beep's fades and a recorded note's
            # start (its row read, its place found, two chip writes) fall in one wake when the
            # song's tick begins a recorded note, and that wake runs past the time a wake is held
            # to (SoundRequestsPerPass::EFFECT_WITH_OWN_SOUND_RECORDED_WAKE_TSTATES). It does so
            # for one pass or for three, and not for two
            # (SoundRequestsPerPass::MOST_PASSES_FOR_EFFECT_BESIDE_OWN_SOUND, measured). An effect
            # alone, or a beep alone, beside a recorded part is inside it.
            def refuse_effect_beep_batch_with_recording!
              return unless Lowering::Sound.recorded_song_parts?(@program) && @music.effects?

              effects = SoundRequestsPerPass.new(@program) { |node| node.kind == :play_sound_effect ? 1 : 0 }.most_asked
              own = SoundRequestsPerPass.new(@program) { |node| %i[beep noise].include?(node.kind) ? 1 : 0 }.most_asked
              together = SoundRequestsPerPass.new(@program) { |node| node.kind == :play_sound_effect || %i[beep noise].include?(node.kind) ? 1 : 0 }.most_asked
              plan = Runtime::Wakes.plan_of(@program)
              passes_in_a_wake = SoundRequestsPerPass.batches_waiting(plan.wake, Runtime::Wakes.lines_a_frame)
              return unless effects.positive? && own.positive? && (together > [effects, own].max || passes_in_a_wake > SoundRequestsPerPass::MOST_PASSES_FOR_EFFECT_BESIDE_OWN_SOUND)

              raise LoweringError, "This game can start a sound effect and make a `beep` or a `noise` in one pass, or in passes that " \
                                   "the sound driver handles together, in a song with a recorded part. " \
                                   "The Genesis sound processor needs more time to do that than it has when the song starts a recorded " \
                                   "note on the same pass, so the sounds would come late. " \
                                   "To fix this, wake the sound driver more often (`interrupts_per_second:` of 50 or more) and start the " \
                                   "sound effect and make the `beep` or `noise` in different passes, or use only one of them."
            end

            # A game with waves that can ask more in one pass than a wake can take
            # (SoundRequestsPerPass::WAKE_BUDGET_TSTATES, with the batches of the passes before it
            # waiting) is refused in plain words: the wake would run past the time a wake is held
            # to, and a wave would sound late. The rest is not left to wait a wake: the wave voice
            # sounds only the last wave a wake takes, and a retail driver hands over one number a
            # frame.
            def refuse_waves_over_wake_limit!(batches_waiting)
              waves = SoundRequestsPerPass.new(@program) { |node| node.kind == :wave ? 1 : 0 }.most_asked
              effects = SoundRequestsPerPass.new(@program) { |node| node.kind == :play_sound_effect ? 1 : 0 }.most_asked
              cost = SoundRequestsPerPass.wave_wake_cost(waves: waves, effects: effects, batches_waiting: batches_waiting)
              return if cost <= SoundRequestsPerPass::WAKE_BUDGET_TSTATES

              raise LoweringError, "This game can make #{waves} waves and start #{effects} sound effects in one pass. " \
                                   "The Genesis sound processor does not have the time to play that many beside each " \
                                   "other with the sound driver it has: the sounds that do not fit would sound late. " \
                                   "To fix this, make fewer waves or start fewer sound effects in one pass, " \
                                   "or wake the sound driver more often."
            end

            # How many requests the statement +node+ puts in the ring: a song, an effect, a stop, a
            # wave, a noise or a `stop_wave` is one, and a beep, a wave or a `stop_wave` is that and
            # the stops of what a song's note on its voice was doing (#emit_game_sound_on).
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
              return 1 if %i[wave beep noise stop_wave].include?(entry.first) && Runtime::ClockDriver.plays_songs? # with its log entry

              ChipWrites.for_entry(entry, sound_voicing).size + 1
            end

            # What a wave sends the FM chip beyond the voice's setup: the writes that differ from
            # wave to wave (the row of Z80SongTable.wave_rows).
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

            # Reference#exec_play_sample (Reference::Mixer#start). Where the Z80 plays the
            # recordings, the request names the play's row in the song table and the recording (as a
            # number from 1), and its log entry: the Z80 logs the play and starts it if its one
            # place is free.
            def emit_play_sample(node)
              return emit_chip_play(node) if chip_play?(node.name)
              return emit_z80_play_sample(node) if Lowering::Sound.z80_recordings?(@program)

              info = Assets::Sample.of(declared_sample(node.name))
              frequency = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(node.pitch || info.note || :C4)
              back = node.loop ? (info.loop_length.positive? ? info.loop_length : info.length) : 0
              row = play_row(node.name, frequency, back, sound_entry_number([:sample, node.name]))
              runtime_call("rt_recordings_play", [Build.int(row)])
            end

            def emit_z80_play_sample(node)
              refuse_z80_loop!(node)
              named = (@samples.keys.index(node.name) + 1) << 16
              sound_call("rt_sound_sample", [Build.int(named | z80_play_table.play_row_place(node)), Build.int(sound_entry_number([:sample, node.name]))])
            end

            # A recording that goes round again is not made on the Z80 yet: its reader has no way
            # back.
            def refuse_z80_loop!(node)
              return unless node.loop

              raise NotMadeYet.new("The game plays #{node.name.inspect} with `loop: true`. The Genesis sound processor does not make a recording that goes round again yet. " \
                                   "To fix this, play it once, or play it again when it ends.", part: "a recording that goes round")
            end

            # Where the Z80 plays the recordings, the request names the recording as a number from
            # 1, or 0 for them all.
            def emit_z80_stop_sample(node)
              named = node.name ? @samples.keys.index(node.name) + 1 : 0
              sound_call("rt_sound_stop_sample", [Build.int(named), Build.int(sound_entry_number([:stop_sample]))])
            end

            # Reference#exec_stop_sample (Reference::Mixer#stop): the recording's place freed, or the place.
            def emit_stop_sample(node)
              return emit_chip_stop(node) if chip_play?(node.name)
              return emit_z80_stop_sample(node) if Lowering::Sound.z80_recordings?(@program)

              name = node.name ? @samples.keys.index(node.name) : Runtime::Recordings::ALL
              runtime_call("rt_recordings_stop", [Build.int(name), Build.int(sound_entry_number([:stop_sample]))])
            end

            # Reference#exec_play_song: the tune named, from the next frame or from here.
            def emit_play_song(node)
              runtime_call(node.at_call ? "rt_music_play_now" : "rt_music_play", [Build.int(@music.number(node.name))])
            end

            def emit_stop_music(_node) = runtime_call("rt_music_stop", [])
            def emit_hold_music(node) = runtime_call(node.held ? "rt_music_hold_tune" : "rt_music_release_tune", [])

            # Reference#exec_play_from_list: the song at the place the game works out, of the list.
            def emit_play_from_list(node)
              routine = node.at_call ? "rt_music_play_from_list_now" : "rt_music_play_from_list"
              runtime_call(routine, [node.which, Build.int(@music.list_number(node.name))])
            end

            # Reference#exec_play_sound_effect: the effect at the place the game works out, of the list.
            def emit_play_sound_effect(node)
              runtime_call(node.at_call ? "rt_sfx_play_now" : "rt_sfx_play", [node.which, Build.int(@music.effect_list_number(node.name))])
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
            def sound_call(name, args) = runtime_call(sound_held? ? "#{Runtime::Wakes::DEFER}#{name}" : name, args)

            # Whether a request waits in the queue for its pass's end: the game's sound is on a
            # timer, or its blank interrupt moves the sound on (Runtime::Sound.blank_ticks?).
            def sound_held? = sound_on_wakes? || Runtime::Sound.blank_ticks?(@memory)

            # Whether the game's sound plays on a driver's timer: the same games Genesis#build_try
            # gives a wake plan.
            def sound_on_wakes? = Runtime::Wakes.wanted?(@program)

            # Reference#exec_enable_sound.
            def emit_enable_sound(_node)
              runtime_call("rt_sound_on", [])
              emit_sound_entry([:enabled])
              emit_chip_preload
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
              return emit_psg_sound_entry(entry) if %i[beep noise].include?(entry.first) && Runtime::ClockDriver.plays_songs?
              return emit_stop_wave_entry(entry) if entry.first == :stop_wave && Runtime::ClockDriver.plays_songs?

              ChipWrites.for_entry(entry, sound_voicing).each do |write|
                command, *numbers = Runtime::Sound.command_for(write)
                sound_call(Runtime::Sound::ROUTINES.fetch(command), numbers.map { |number| Build.int(number) })
              end
              sound_call("rt_sound_log", [Build.int(sound_entry_number(entry))])
            end

            # A wave where the Z80 plays the songs: its number in the table of waves
            # (Z80SongTable.wave_rows), which the Z80 writes to the FM chip as the wake ends
            # (ClockPlayer :wave_flush), and its log entry, in the one request (ClockPlayer
            # :own_wave logs it as it takes the request). The registers every wave sets alike were
            # written once as the game started (Runtime::Wakes#emit_start).
            def emit_wave_entry(entry)
              sound_call("rt_sound_wave", [Build.int(wave_rows.index(wave_changes_of(entry))), Build.int(sound_entry_number(entry))])
            end

            def wave_rows = @wave_rows ||= Genesis::Z80SongTable.wave_rows(@program)

            # A beep or a noise where the Z80 plays the songs: the number of its row in the table
            # (Z80SongTable.psg_rows), which the Z80 writes to the PSG as the wake ends
            # (ClockPlayer :psg_flush), and its log entry, in the one request.
            def emit_psg_sound_entry(entry)
              row = psg_rows.index(Genesis::Z80SongTable.psg_row(entry))
              sound_call("rt_sound_#{entry.first}", [Build.int(row), Build.int(sound_entry_number(entry))])
            end

            def psg_rows = @psg_rows ||= Genesis::Z80SongTable.psg_rows(@program)

            # `stop_wave` where the Z80 plays the songs: the wave voice keyed off and the log
            # entry, in the one request. A game whose songs play the first FM voice has nothing
            # of the wave's to stop, and only logs.
            def emit_stop_wave_entry(entry)
              number = Build.int(sound_entry_number(entry))
              return sound_call("rt_sound_log", [number]) if ChipWrites.for_entry(entry, sound_voicing).empty?

              sound_call("rt_sound_silence", [Build.int(0), number])
            end

            # The number the cartridge's sound log keeps +entry+ as, the next one the first time.
            def sound_entry_number(entry) = @sound_entry_numbers[entry] ||= (@sound_entries << entry).size - 1
          end
        end
      end
    end
  end
end
