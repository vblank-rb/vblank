# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        class Lowering
          ### Sound, lowered for a PC
          #
          # Each sound statement writes the registers its entry of the interpreter's sound log
          # means (ChipWrites) to the AdLib one by one (Runtime::Sound, rt_opl_write), and
          # then the entry's number added to the program's own sound log (rt_sound_log), which a run reads
          # back as the interpreter's words (#sound_entries). Mixed into Lowering.
          module Sound
            STATEMENT_KINDS = %i[enable_sound beep play_song stop_music play_from_list hold_music play_sound_effect play_sample stop_sample wave stop_wave noise].freeze

            # The most samples one recording can have: the mix holds a position in one 16-bit word, and a step
            # past the end must not wrap round it.
            MOST_SAMPLES = 60_000

            # The most the recordings can come to in all: what the machine has room for beside the program,
            # the data and the pictures, in the 640K DOS keeps.
            MOST_RECORDING_BYTES = 256 * 1024

            PART_RECORDING_SHAPES = "recordings with a loudness shape (`envelope:`)"
            PART_CHIP_LOG_OPTIONS = "AdLib logs played with a pitch or a volume"
            PART_CHIP_LOG_WITH_NOTES = "AdLib logs in a game that also beeps or plays note songs"
            PART_CHIP_LOG_LONG = "AdLib logs of more than 16000 writes each"
            PART_LONG_RECORDINGS = "recordings of more than #{MOST_SAMPLES} samples, or #{MOST_RECORDING_BYTES / 1024}K in all".freeze

            # Whether +program+ makes any sound this build plays.
            def self.used_by?(program) = program.walk.any? { |node| STATEMENT_KINDS.include?(node.kind) }

            # Whether +program+ plays a recording, a wave or a noise, and so carries the Sound Blaster's mix (Runtime::Samples).
            def self.samples?(program) = program.walk.any? { |node| %i[play_sample stop_sample wave stop_wave noise].include?(node.kind) } || noise_part?(program)

            # Whether a song or sound effect of +program+ has a part on the noise voice, which the hiss in the mix plays.
            def self.noise_part?(program) = IR::Tunes.declared_songs(program).any? { |song| IR::Tunes.parts_on(song, :noise).positive? }

            # Whether +program+ plays a song or effect it was given as a log of AdLib writes
            # (`chip_song`, `chip_effect`), which the card plays from the log itself and not as a
            # recording (Runtime::ChipLogs).
            def self.chip_logs?(program) = !played_chip_logs(program).empty?

            # The samples +program+ plays that carry a log of AdLib writes, by name.
            def self.played_chip_logs(program)
              played = program.walk.select { |node| node.kind == :play_sample }.to_set(&:name)
              program.walk.select { |node| node.kind == :sample && node.chip_log && played.include?(node.name) }.uniq(&:name)
            end

            # Whether +program+ plays songs, and so carries their table and their player (Runtime::Music).
            def self.songs?(program) = program.walk.any? { |node| %i[play_song stop_music play_from_list hold_music play_sound_effect].include?(node.kind) }

            # Whether +program+ plays songs and sets how loud its music is, and so its player follows the music volume.
            def self.follows_level?(program) = songs?(program) && DOS::Music.follows_level?(program)

            # What the program's notes do while they hold, which the player moves on (Runtime::Music::Changes).
            def self.changes_of(program)
              return Runtime::Music::NO_CHANGES unless songs?(program)

              Runtime::Music::Changes.new(wobbles: DOS::Music.wobbles?(program), slides: DOS::Music.slides?(program),
                                           shapes: DOS::Music.steps_shapes?(program),
                                           swells: DOS::Music.swells?(program))
            end

            # How many sound effects the program declares, or 0 for a program with no songs.
            def self.effect_count(program) = songs?(program) ? IR::Tunes.effects(program).uniq.size : 0

            # The timer a game's sound driver wakes the songs and effects on (`sound_driver interrupts_per_second:`),
            # or nil for a game that sounds at every frame. The wake clock is IR::SoundTimeline's, in whole units
            # (Runtime::Music::Timer), so a wake falls where the interpreter's does.
            def self.driver_timer(program)
              return unless songs?(program)

              timeline = IR::SoundTimeline.of(program)
              return unless timeline.timer?

              clock = timeline.wake_clock
              refuse_clock_too_big!(clock)
              Runtime::Music::Timer.new(wake_units: clock.wake, frame_units: clock.frame, first_units: clock.first,
                                        effect_step: IR::Tunes.effect_tempo_step(program) || IR::Tunes::CLOCK_MODULUS,
                                        song_steps: song_steps(program, timeline.wakes_a_second),
                                        effects_at_once: IR::Tunes.effects_at_once(program),
                                        own_sounds: own_sounds_deferred?(program))
            end

            # What each song's count adds a wake, by song number from 1 (IR::Tunes.song_wake_steps): [tick, step]
            # from each tick its tempo changes at. A sound effect keeps one step, as the builder refuses an
            # effect whose tempo changes.
            def self.song_steps(program, wakes_a_second)
              effects = IR::Tunes.effects(program)
              IR::Tunes.declared_songs(program).map do |song|
                stretches = IR::Tunes.song_wake_steps(song, wakes_a_second)
                effects.include?(song.name) ? [[0, stretches.first.last]] : stretches
              end
            end

            # The wake clock's lengths are counted in 32 bits, as a signed number the player compares.
            def self.refuse_clock_too_big!(clock)
              return if [clock.wake, clock.frame, clock.first].all? { |units| units < (1 << 30) }

              raise NotMadeYet.new("The sound driver's timer is a rate the DOS build cannot count exactly. To fix this, give `interrupts_per_second:` a rate that is a whole number or has a short fraction.",
                                   part: Music::PART)
            end

            # What a game's songs make of the chip writes (ChipWrites::Voicing), for any program.
            def self.voicing_for(program, music = nil)
              unless songs?(program)
                return ChipWrites::NO_VOICING unless program.main_volume

                return ChipWrites::Voicing.new(main_volume: program.main_volume)
              end

              music ||= DOS::Music.new(program)
              ChipWrites::Voicing.new(parts: music.parts, effects: music.effect_names, follows_level: music.follows_level?,
                                      main_volume: program.main_volume)
            end

            # Where the songs' table is in the art segment, or nil for a program with no songs.
            attr_reader :music_table_at

            # Where the songs' notes are, in a build that keeps them apart from their table
            # (Memory#far_art), or nil.
            attr_reader :music_apart_notes

            # The recordings the program plays, one after another each from a paragraph (16 bytes) of its own,
            # for a segment of their own after the pictures (Runtime::Samples reads them there).
            attr_reader :sound_region

            # What the runtime's mix is built for (Runtime::Samples::Settings), or nil for a program that plays no recording.
            def sample_settings
              return unless Sound.samples?(@program)

              clock = sample_clock
              main = @program.main_volume
              Runtime::Samples::Settings.new(per_frame: clock.samples_a_frame,
                                             time_constant: 256 - (1_000_000.0 / clock.rate).round,
                                             main_volume: main == VBlank::Audio::Sound::MAIN_VOLUME_LOUDEST ? nil : main,
                                             rate: clock.rate,
                                             chip_logs: Sound.chip_logs?(@program) ? Runtime::ChipLogs::Settings.new(channel_zero_at: @chip_log_flags_at) : nil)
            end

            # Every entry of the sound log the program can write, by the number it writes.
            def sound_entries = @sound_entries.dup

            # For each of the game's own sounds that waits for its pass's end, by its number in the
            # queue (#emit_own_sound), the numbers of the entries it logs (#sound_entries).
            def own_sound_entries = (@own_sound_entries || []).dup

            private

            def prepare_sound
              @sound_entries = []
              @sound_entry_numbers = {}
              @music = DOS::Music.new(@program) if Sound.songs?(@program)
              @defined_sounds = @program.walk.select { |node| node.kind == :define_sound }.to_h { |node| [node.name, node.effect] }
            end

            def emit_sound_statement(node)
              case node.kind
              when :enable_sound then emit_enable_sound
              when :beep then emit_own_sound { emit_beep(node) }
              when :play_song then emit_play_song(node)
              when :stop_music then emit_runtime_call("rt_music_stop")
              when :hold_music then emit_runtime_call(node.held ? "rt_music_hold" : "rt_music_release")
              when :play_from_list then emit_play_from_list(node)
              when :play_sound_effect then emit_play_sound_effect(node)
              when :play_sample then emit_play_sample(node)
              when :stop_sample then emit_stop_sample(node)
              when :wave then emit_own_sound { emit_wave(node) }
              when :stop_wave then emit_own_sound { emit_stop_wave }
              when :noise then emit_own_sound { emit_noise(node) }
              else raise LoweringError, "no writer here for #{node.kind.inspect}"
              end
            end

            # The kinds of statement that make the game's own sound (Reference#exec_beep and the
            # others that deliver :own_sound).
            OWN_SOUND_KINDS = %i[beep wave stop_wave noise].freeze

            # Whether +program+'s own sounds are played where the pass ends and not where the game
            # asks: on a driver's timer, the interpreter plays them after the wakes of the pass
            # (SoundProgram#play_own_sound_before), so a wake between the game's call and the pass's
            # end logs its entries before them.
            def self.own_sounds_deferred?(program)
              songs?(program) && IR::SoundTimeline.of(program).timer? && program.walk.any? { |node| OWN_SOUND_KINDS.include?(node.kind) }
            end

            # A statement of the game's own sound. On a driver's timer it is written out of line and
            # the game asks for it as it asks for a song (Runtime::Music, rt_own_sound_request), so
            # the pass's end plays it after the wakes (#emit_own_sound_dispatch); otherwise it is
            # written where the game asks.
            def emit_own_sound
              return yield unless Sound.own_sounds_deferred?(@program)

              played = fresh_label("own_sound")
              after = fresh_label("own_sound_asked")
              (@own_sound_labels ||= []) << played
              @asm.jmp(after)
              @asm.label(played)
              @asm.push(:esi)
              @asm.push(:edi)
              entries = []
              (@own_sound_entries ||= []) << entries
              @entries_logged_here = entries
              yield
              @entries_logged_here = nil
              @asm.pop(:edi)
              @asm.pop(:esi)
              @asm.ret
              @asm.label(after)
              @asm.mov(:eax, @own_sound_labels.size - 1)
              @asm.call("rt_own_sound_request")
            end

            # rt_own_sound_apply: the pass's end plays the own sound numbered in EAX (the order the
            # statements were written in), from the queue (Runtime::Music).
            def emit_own_sound_dispatch
              return unless Sound.own_sounds_deferred?(@program)

              @asm.label("rt_own_sound_apply")
              (@own_sound_labels || []).each_with_index do |played, number|
                skip = fresh_label("own_sound_skip")
                @asm.cmp(:eax, number)
                @asm.jne(skip)
                @asm.jmp(played)
                @asm.label(skip)
              end
              @asm.ret
            end

            # Reference#exec_enable_sound.
            def emit_enable_sound = emit_sound_entry([:enabled, *@program.main_volume])

            # Reference#exec_beep: the beep resolved as the interpreter resolves it, struck, and then faded
            # by the runtime, a step of loudness every few 64ths of a second.
            def emit_beep(node)
              effect = VBlank::Audio::Sound.resolve_effect(node.tone, duty: node.duty, decay: node.decay,
                                                                      volume: node.volume, defined: @defined_sounds)
              emit_sound_entry([:beep, effect]) do
                emit_beep_takes_voice if @memory.reserved?(Runtime::Music::CHANGES_WALK)
                emit_runtime_call("rt_sound_fade_start", Build.int(effect.volume), Build.int(ChipWrites.fade_step(effect)),
                                  Build.int(ChipWrites.key_up_byte(effect)))
              end
            end

            # The game's own sound takes a voice, so the song's note there wobbles no more (Reference::Player#game_sound_on).
            # The beep sounds on a voice of its own here, but the song's note is not wobbled where the interpreter's is not.
            def emit_beep_takes_voice
              @asm.mov(:eax, Reference::Player::BEEP_CHANNEL)
              @asm.call("rt_music_stop_changes")
            end

            # Reference#exec_play_song: the song named, from the next frame or from here.
            def emit_play_song(node)
              raise NotMadeYet.new("A song that is sent after rows is something the DOS build does not make yet.", part: Music::PART) if node.sent_after_rows

              emit_runtime_call(node.at_call ? "rt_music_play_now" : "rt_music_play", Build.int(@music.number(node.name)))
            end

            # Reference#exec_play_from_list: the song at the place the game works out, of the list.
            def emit_play_from_list(node)
              raise NotMadeYet.new("A song that is sent after rows is something the DOS build does not make yet.", part: Music::PART) if node.sent_after_rows

              emit_runtime_call(node.at_call ? "rt_music_play_from_list_now" : "rt_music_play_from_list", node.which, Build.int(@music.list_number(node.name)))
            end

            # Reference#exec_play_sound_effect: the effect at the place the game works out, of the list.
            def emit_play_sound_effect(node)
              raise NotMadeYet.new("A sound effect that is sent after rows is something the DOS build does not make yet.", part: Music::PART) if node.sent_after_rows

              refuse_at_call_on_timer!(node, "A sound effect")
              emit_runtime_call(node.at_call ? "rt_sfx_play_now" : "rt_sfx_play", node.which, Build.int(@music.effect_list_number(node.name)))
            end

            # An effect played where it is asked for (`now: true`) has no wake to wait for on a
            # driver's timer (the builder refuses it, and this refuses a tree built by hand).
            def refuse_at_call_on_timer!(node, what)
              return unless node.at_call && Sound.driver_timer(@program)

              raise NotMadeYet.new("#{what} that starts at once (`now: true`) is something the DOS build does not make yet.",
                                   part: Music::PART)
            end

            def sample_clock = @sample_clock ||= @program.described_console.sample_clock(IR::Mixing.requested_rate(@program))

            # The recordings the program plays, laid in a region of their own (see #sound_region), each once even
            # where several are declared with the same samples, and where each is.
            def make_sound_region
              @sound_region = "".b
              @sample_paragraphs = {}
              return unless Sound.samples?(@program)

              declared = @program.walk.select { |node| node.kind == :sample }.to_h { |node| [node.name, node] }
              by_samples = {}
              @program.walk.select { |node| node.kind == :play_sample }.map(&:name).uniq.each do |name|
                node = declared.fetch(name) { raise LoweringError, "The game plays the recording #{name.inspect}, which it never declares. To fix this, declare it with `sample`." }
                next if node.chip_log # played from the card, from a table of writes (#make_chip_log_table)

                refuse_unmade_recording!(node)
                @sample_paragraphs[name] = by_samples[node.bytes] ||= begin
                  at = @sound_region.bytesize / 16
                  @sound_region << node.bytes.b
                  @sound_region << ("\0" * ((-@sound_region.bytesize) % 16))
                  at
                end
              end
              add_chip_logs_to_sound_region
              make_wave_tables
              refuse_too_many_recording_bytes!
            end

            # How far one step of loudness moves the speaker: the voice step of a computer's build of a
            # console with no capacitor (Console::CENTRED_SPEAKER).
            STEP_SIZE = 1092

            # Each waveform a `wave` names, at each loudness it is played at, as the bytes the mix reads as a recording
            # of one wave: a step (0 to 15) is that far either side of the middle, scaled by the loudness's quarters
            # (Audio::Sound.wave_level_quarters). A recording's byte moves the speaker 128, so the full level reaches 8190
            # either way, as rg_sound.c's wave_sample does.
            def make_wave_tables
              @wave_paragraphs = {}
              @program.walk.select { |node| node.kind == :wave }.each do |node|
                @wave_paragraphs[[node.shape, node.volume]] ||= begin
                  quarters = wave_quarters(node.volume)
                  bytes = VBlank::Audio::Sound.wavetable(node.shape).map { |step| ((2 * step) - 15) * quarters * STEP_SIZE / 1024 }.pack("c*")
                  at = @sound_region.bytesize / 16
                  @sound_region << bytes << ("\0" * ((-bytes.bytesize) % 16))
                  at
                end
              end
            end

            # How loud a `wave` is, in quarters of the loudest: its level's name, or a volume from 0 to 15 rounded to one.
            def wave_quarters(volume)
              level = volume.is_a?(Integer) ? VBlank::Audio::Sound.wave_level(volume) : volume
              VBlank::Audio::Sound.wave_level_quarters(level)
            end

            # Reference#exec_wave: the waveform played on the wave voice until it is stopped or played again, looped at
            # the pitch asked for (thirty-two steps to each wave).
            def emit_wave(node)
              sound = VBlank::Audio::Sound
              emit_sound_entry([:wave, { shape: node.shape, frequency: node.frequency, volume: node.volume }]) do
                step = [((node.frequency * sound::WAVE_SAMPLES * 65_536.0) / sample_clock.rate).round, 1].max
                emit_values_into(%i[eax ecx edx ebx], [0, step, 512, sound::WAVE_SAMPLES].map { |number| Build.int(number) })
                @asm.mov(:si, sound::WAVE_SAMPLES)
                @asm.mov(:di, @wave_paragraphs.fetch([node.shape, node.volume]))
                @asm.call("rt_wave_play")
              end
            end

            # Reference#exec_stop_wave.
            def emit_stop_wave
              emit_sound_entry([:stop_wave]) { @asm.call("rt_wave_stop") }
            end

            # Reference#exec_noise: the hit played on the noise voice, which the mix makes the hiss of (Runtime::Samples).
            def emit_noise(node)
              sound = VBlank::Audio::Sound
              hit = sound.resolve_noise(node.preset, pitch: node.pitch, decay: node.decay, volume: node.volume, metallic: node.metallic)
              emit_sound_entry([:noise, hit]) do
                rate = sample_clock.rate
                bits = sound.noise_register_bits(hit.fetch(:metallic))
                step = ((sound::NOISE_CLOCK_HZ.to_f / sound.noise_hit_step_ticks(hit.fetch(:pitch)) / rate) * 65_536).round
                fade = sound::FADE_STEP_SIXTY_FOURTHS.fetch(hit.fetch(:decay)) * rate / 64
                emit_values_into(%i[eax ecx edx ebx], [step, (1 << bits) - 1, hit.fetch(:volume), 3 << (bits - 2)].map { |number| Build.int(number) })
                @asm.mov(:si, fade)
                @asm.call("rt_noise_play")
              end
            end

            def refuse_unmade_recording!(node)
              info = Assets::Sample.of(node)
              if info.envelope && !info.envelope.plain?
                raise NotMadeYet.new("The recording #{node.name.inspect} has a loudness shape. The DOS build does not play that yet. " \
                                     "To fix this, take out the `envelope:` for now.", part: PART_RECORDING_SHAPES)
              end
              return if info.length <= MOST_SAMPLES

              raise NotMadeYet.new("The recording #{node.name.inspect} has #{info.length} samples. The DOS build does not play a recording " \
                                   "of more than #{MOST_SAMPLES} samples yet. To fix this, use a shorter recording. Or cut it into " \
                                   "recordings of #{MOST_SAMPLES} samples or less, and play them one after the other.",
                                   part: PART_LONG_RECORDINGS)
            end

            def smaller_recordings_fix
              samples = @program.walk.select { |node| node.kind == :sample }
              VBlank::Audio::TwoOperatorSound.smaller_fix(samples, "use fewer or shorter recordings")
            end

            def refuse_too_many_recording_bytes!
              return if @sound_region.bytesize <= MOST_RECORDING_BYTES

              raise NotMadeYet.new("The game's recordings are #{@sound_region.bytesize} bytes. The DOS build does not keep more than " \
                                   "#{MOST_RECORDING_BYTES} bytes of recordings in memory yet. To fix this, #{smaller_recordings_fix}.",
                                   part: PART_LONG_RECORDINGS)
            end

            # Reference::Mixer#start: the recording started on a voice, at its pitch, loudness and loop; the
            # mix reads it from the next half of the buffer, and the frames count it from this pass.
            def emit_play_sample(node)
              declared = @program.walk.find { |each| each.kind == :sample && each.name == node.name }
              return emit_play_chip_log(node, declared) if declared.chip_log

              info = Assets::Sample.of(declared)
              frequency = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(node.pitch || info.note || :C4)
              step = IR::Mixing.step(info, frequency, sample_clock.rate)
              back = node.loop ? (info.loop_length.positive? ? info.loop_length : info.length) : 0
              loudness = VBlank::Audio::Sound::MIX_LEVELS.fetch(node.volume, VBlank::Audio::Sound::MIX_LEVELS[:full])
              emit_sound_entry([:sample, node.name]) do
                emit_values_into(%i[eax ecx edx ebx], [sound_entry_number([:sample, node.name]), step, loudness, back].map { |number| Build.int(number) })
                @asm.mov(:si, info.length)
                @asm.mov(:di, @sample_paragraphs.fetch(node.name))
                @asm.call("rt_sample_play")
              end
            end

            # A log of AdLib writes, played from the card (Runtime::ChipLogs): its voice counts frames as the recording's would
            # in the interpreter's mix (the same step and length, so it ends and reads back on the same frame), and the card is sent
            # the writes as their ticks fall due. A pitch other than the log's own and a volume other than full are refused: the
            # card plays what the log says.
            def emit_play_chip_log(node, declared)
              refuse_chip_log_options!(node)
              info = Assets::Sample.of(declared)
              step = IR::Mixing.step(info, VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(info.note || :C4), sample_clock.rate)
              back = node.loop ? info.length : 0
              kind = declared.chip_log.takes_voice ? Runtime::ChipLogs::EFFECT : Runtime::ChipLogs::SONG
              emit_sound_entry([:sample, node.name]) do
                emit_values_into(%i[eax ecx edx ebx], [sound_entry_number([:sample, node.name]), step * sample_clock.samples_a_frame, info.length, back].map { |number| Build.int(number) })
                @asm.mov(:si, @chip_log_at.fetch(node.name))
                @asm.mov(:di, kind)
                @asm.call("rt_chiplog_play")
              end
            end

            # A beep and a note song play on the same channel of the card as an effect log, and a song log sets any channel, so
            # the card's writes of the two would take it from each other. The build leaves the two apart for now.
            def refuse_chip_logs_beside_notes!
              noted = @program.walk.find { |node| %i[beep play_song play_sound_effect play_from_list].include?(node.kind) }
              return unless noted

              raise NotMadeYet.new("The game plays an AdLib log, and also uses `#{noted.kind == :beep ? 'beep' : 'songs'}`. Both play on the card's " \
                                   "channels, and the DOS build does not mix them yet. To fix this, play only AdLib logs, or only beeps and songs.",
                                   part: PART_CHIP_LOG_WITH_NOTES)
            end

            def refuse_chip_log_options!(node)
              return if node.pitch.nil? && node.volume == :full

              raise NotMadeYet.new("The log #{node.name.inspect} is played with `#{node.pitch ? "pitch: #{node.pitch.inspect}" : "volume: #{node.volume.inspect}"}`. The DOS build plays an AdLib " \
                                   "log as it is written, so it cannot change the pitch or the volume. To fix this, play it with no `pitch:` and at `:full` volume.",
                                   part: PART_CHIP_LOG_OPTIONS)
            end

            # The table of which registers are channel 0's (+@chip_log_flags_at+), in the art segment, which the card's writes read
            # (Runtime::ChipLogs). The logs themselves are in the sounds' region (#add_chip_logs_to_sound_region).
            def make_chip_log_table
              @chip_log_at = {}
              return unless Sound.chip_logs?(@program)

              refuse_chip_logs_beside_notes!

              @chip_log_flags_at = @art.bytesize
              @art << Runtime::ChipLogs.channel_zero_table
            end

            # Each log of AdLib writes the program plays, laid in the region of the sounds from a paragraph of its own: a header (the
            # ticks a timer interrupt holds in 65536ths, and where its writes end) and its writes (Runtime::ChipLogs). A log is read with 16-bit
            # places in its own segment, so none can pass 64K, though together they can.
            def add_chip_logs_to_sound_region
              screen = @memory.screen
              Sound.played_chip_logs(@program).each do |declared|
                log = declared.chip_log
                ends = Runtime::ChipLogs::HEADER_BYTES + (log.writes.size * Runtime::ChipLogs::WRITE_BYTES)
                if ends > 0xFFFF
                  raise NotMadeYet.new("The log #{declared.name.inspect} has #{log.writes.size} writes. The DOS build plays a log of #{(0xFFFF - Runtime::ChipLogs::HEADER_BYTES) / Runtime::ChipLogs::WRITE_BYTES} " \
                                       "writes or fewer. To fix this, cut it into shorter logs and play them one after the other.", part: PART_CHIP_LOG_LONG)
                end

                @chip_log_at[declared.name] = @sound_region.bytesize / 16
                ticks_a_interrupt = (log.ticks_per_second * 65_536 * Runtime.timer_count(screen) / Console::DOSHardware::PIT_CLOCK.to_f).round
                @sound_region << [ticks_a_interrupt, ends, 0].pack("Vvv") << log.to_bytes
                @sound_region << ("\0" * ((-@sound_region.bytesize) % 16))
              end
            end

            # Reference::Mixer#stop: the game's voices of the recording, or all of them where no name is given.
            def emit_stop_sample(node)
              emit_sound_entry([:stop_sample]) do
                @asm.mov(:eax, node.name ? sound_entry_number([:sample, node.name]) : -1)
                @asm.call("rt_sample_stop")
              end
            end

            # The table of the game's songs, written into the art segment (Runtime::Music reads it there), its
            # notes' sound-log entries numbered among the rest.
            def make_music_table
              return unless @music

              reserve_apart_note(@art.bytesize) if @memory.far_art
              @music_table_at = @art.bytesize
              @art << @music.section(@music.words(sound_voicing, notes_apart: @memory.far_art) { |entry| sound_entry_number(entry) })
            end

            # The place near the start of the art that the player copies a due note to.
            def reserve_apart_note(at)
              @music_apart_note_copy = at
              @art << ("\0".b * SongTable::NOTE_BYTES)
            end

            # The songs' notes after everything else. A part names its first by its number, a word.
            def lay_music_notes
              return unless @music

              notes = @music.apart_note_words
              count = notes.size * 2 / SongTable::NOTE_BYTES
              if count > 0xFFFF
                raise NotMadeYet.new("This game's songs have #{count} notes and rests. A song that repeats keeps its " \
                                     "notes twice, so that count holds them twice. The DOS build counts them to #{0xFFFF}. " \
                                     "To fix this, use fewer or shorter songs.", part: Music::PART)
              end

              @music_apart_notes = Music::ApartNotes.new(at: @art.bytesize, copy_at: @music_apart_note_copy)
              @art << @music.section(notes)
            end

            def sound_voicing = @sound_voicing ||= Sound.voicing_for(@program, @music)

            # +entry+'s writes, anything the block adds, then its number into the sound log.
            def emit_sound_entry(entry)
              ChipWrites.for_entry(entry, sound_voicing).each do |write|
                write.emit_into(@asm)
              end
              yield if block_given?
              number = sound_entry_number(entry)
              @entries_logged_here&.push(number)
              @asm.mov(:eax, number)
              @asm.call("rt_sound_log")
            end

            # The number the program's sound log keeps +entry+ as, the next one the first time.
            def sound_entry_number(entry) = @sound_entry_numbers[entry] ||= (@sound_entries << entry).size - 1
          end
        end
      end
    end
  end
end
