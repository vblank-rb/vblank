# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      module Computer
        # The game's sound, written as calls into runtime/rg_sound.h — mixed into Lowering the way
        # Picture is.
        #
        # What is played is a song's parts — on the console's two square-wave voices, its wave voice
        # and its noise voice, on recordings through the mixer (runtime_features/mix/rg_mix.h), and
        # on the FM chip's voices, of which only the log is made (the computer has no such chip) —
        # as the interpreter's music player walks them, whether the game names the song or picks it
        # from a list by number; the sound effects played over the song; the game's own recordings;
        # and the beeps, `wave`, `stop_wave` and `noise` the game asks for itself, and the sound
        # being switched on. Each goes into the sound log a test reads, in the interpreter's words
        # (see SoundLog).
        #
        # The rules of the voices are written into the game from Audio::Sound and IR::Tunes, as
        # numbers the runtime reads, rather than copied into the C: how fast each voice's clock
        # ticks, how many ticks a note lasts, how loud the wave voice is at each volume. So the
        # desktop build and the cartridge can never drift apart on what a note is.
        module Sound
          # The kinds of part the runtime plays, by the number it knows each as.
          PART_KINDS = { square: 0, wave: 1, noise: 2, recorded: 3, fm: 4 }.freeze

          # Set beside a note's four bits of fade (Audio::NoteFade#bits) when the note or its part
          # set one, rather than leaving it to the voice (rg_sound.c's HAS_FADE).
          HAS_FADE = 16

          # ...and above them, set when the note or its part set a slide (Audio::PitchSlide#bits),
          # whose seven bits are above that again (rg_sound.c's HAS_SLIDE and SLIDE_AT).
          HAS_SLIDE = 32
          SLIDE_AT = 6

          # ...and above those, set when the note or its part set a wobble (Audio::Vibrato#bits),
          # whose sixteen bits are above that again (rg_sound.c's HAS_VIBRATO and VIBRATO_AT).
          HAS_VIBRATO = 1 << 13
          VIBRATO_AT = 14

          # ...and at the top, the speaker it plays from (Audio::Pan.bits_of), nought for both, so
          # it needs nothing set beside it (rg_sound.c's PAN_AT). The top bit is the sign's, so a
          # note on the right alone is a negative number.
          PAN_AT = 30

          # A note's sixth number is its shapes when it or its part named them (Audio::Duty#bits), with
          # HAS_DUTY beside them, and 0 for a note that plays its part's one shape (rg_sound.c's
          # HAS_DUTY).
          HAS_DUTY = 1 << 8
          # ...and above that, set when the note's vibrato carries its swing from the note before
          # (Audio::Vibrato#carries; rg_sound.c's CARRIES_VIBRATO).
          CARRIES_VIBRATO = 1 << 9
          # ...and set on a recorded note that carries on the one sounding (IR::Tunes.glides?).
          GLIDES = 1 << 10
          # ...and with it on a glide that names no volume of its own: the note keeps its loudness
          # (rg_music.c's GLIDE_KEEPS_LOUDNESS). A recorded note has no noise bits, so this sits clear of them.
          GLIDE_KEEPS_LOUDNESS = 1 << 29
          # ...and set on a drum hit given its own rattle (IR::Tunes.said_metallic),
          # with its noise bits (Audio::Sound.noise_register_bits) above it (rg_music.c's HAS_NOISE_BITS).
          HAS_NOISE_BITS = 1 << 11
          NOISE_BITS_AT = 12
          # ...and set on a wave note that names a waveform of its own (IR::Tunes.own_wave), with that
          # waveform's number (SoundLog#note_waveform_number) above it (rg_music.c's HAS_WAVE).
          HAS_WAVE = 1 << 16
          # A square or noise note that falls (Audio::NoteFall): set, with its row of note_sounds above bit 16
          # (a recording's row on a recorded part, so the two never share a note), holding the fall's steps, its
          # first wait and its wait between drops, and one more than the attenuation it starts at (nought for none) (rg_music.c's HAS_FALL, FALL_AT).
          HAS_FALL = 1 << 30
          FALL_AT = 17
          MOST_FALL_ROWS = 0x1000
          WAVE_AT = 17

          private

          def prepare_sound
            @sound_log = SoundLog.new(@program)
            @start_file_sound_numbers = [] # a play's numbers known once the start file is read (#start_file_sound_number)
            @start_file_note_rows = [] # the note rows that take a number from it (#note_sound_row)
            @start_file_note_fills = [] # the parts whose notes are made from it (#encoded_part_read_at_start)
            @start_file_length_fills = [] # the songs whose length is read from it (#music_table)
            refuse_unknown_rate_setting_mix!
          end

          # Reference#exec_enable_sound, with the voices of the plays loaded where one sound is all
          # they play (Reference::Player#preload_chip_voices).
          def lower_enable_sound(_node)
            [eval_call("rg_sound_enabled"), *(eval_call("rg_mix_chip_preload") if chip_plays&.preloaded_sound)]
          end
          def lower_beep(node) = [eval_call("rg_sound_beep", Statements::Int.new(@sound_log.beep_number(node)))]
          def lower_wave(node) = [eval_call("rg_sound_wave", Statements::Int.new(@sound_log.wave_number(node)))]
          def lower_stop_wave(_node) = [eval_call("rg_sound_stop_wave")]
          def lower_noise(node) = [eval_call("rg_sound_noise", Statements::Int.new(@sound_log.noise_number(node)))]
          # Named `now: true`, the tune starts where it is named (rg_music_start_here).
          # What a game loop's start tells the player, in a game that starts a sound at its call.
          def loop_begun_calls
            @loop_begun_calls ||=
              if @program.described_console.blank_wake_makes_at_call_requests && @program.walk.any? { |node| Tunes::ROW_REQUESTS.include?(node.kind) && node.at_call }
                [eval_call("rg_music_loop_begun")]
              else
                []
              end
          end

          def lower_play_song(node)
            number = Statements::Int.new(@sound_log.song_number(node.name))
            return sent_at_moment(node, "rg_music_request_at_row", number) if sent_with_moment?(node)

            [eval_call("rg_music_request", number), *(eval_call("rg_music_start_here") if node.at_call)]
          end

          # Whether a request is sent stamped with a moment of its pass: at a row, or with
          # `now: true` on a driver's clock, which is row 0 here, the moment of the call to a
          # build with no time inside a pass.
          def sent_with_moment?(node)
            return true if node.sent_after_rows

            node.at_call && !!driver_wake_clock && !@program.described_console.timer_at_call_requests_unstamped
          end

          # The request +routine+ sends with its moment. One asked `now: true` takes with it
          # what its pass sent before it (rg_music_call_made).
          def sent_at_moment(node, routine, *handed)
            [eval_call(routine, *handed, row_moment(node)), *(eval_call("rg_music_call_made") unless node.sent_after_rows)]
          end

          # Where a request sent at a screen row (`sent_after_rows:`) is stamped: that many lines
          # past the blank that starts the pass, in units of the sound program's clock
          # (IR::SoundTimeline#wake_clock), worked out here, since the build knows its console.
          def row_moment(node)
            line = driver_wake_clock.line or
              raise LoweringError, "The #{@program.described_console.title} does not say how long a screen line lasts, so a request at a row has no moment."

            Statements::Int.new((Rational(node.sent_after_rows || 0) * line).to_i)
          end

          # A sound driver's clock in whole numbers (SoundTimeline#wake_clock), on its timer or
          # woken by the blank, or nil for a game with no driver. Worked out once a build, the nil
          # too.
          def driver_wake_clock
            return @driver_wake_clock if defined?(@driver_wake_clock)

            timeline = SoundTimeline.of(@program)
            @driver_wake_clock = (timeline.wake_clock if timeline.timer? || timeline.driver_on_blank?)
          end

          def lower_stop_music(_node) = [eval_call("rg_music_stop")]
          def lower_hold_music(node) = [eval_call("rg_music_hold", Statements::Int.new(node.held ? 1 : 0))]

          # A song picked from a list by a number the game works out: the list is written as the
          # numbers of its songs, and the runtime picks one, or leaves the music alone for a
          # number naming none.
          def lower_play_from_list(node)
            list = [song_list_name(node.name), Statements::Int.new(song_lists.fetch(node.name).songs.size), value(node.which)]
            return sent_at_moment(node, "rg_music_row_request_one_of", *list) if sent_with_moment?(node)

            [eval_call(node.at_call ? "rg_music_start_here_one_of" : "rg_music_request_one_of", *list)]
          end

          def song_lists = @song_lists ||= @program.walk.select { |node| node.kind == :song_list }.to_h { |node| [node.name, node] }
          def song_list_name(name) = @names.of(:song_list, name)

          # A sound effect picked from a list by a number the game works out, the same way: the
          # list is written as the numbers of its effects (SoundLog#effect_number).
          def lower_play_sound_effect(node)
            list = [effect_list_name(node.name), Statements::Int.new(effect_lists.fetch(node.name).effects.size), value(node.which)]
            return sent_at_moment(node, "rg_effect_row_request_one_of", *list) if sent_with_moment?(node)

            [eval_call(node.at_call ? "rg_effect_start_here_one_of" : "rg_effect_request_one_of", *list)]
          end

          def effect_lists
            @effect_lists ||= @program.walk.select { |node| node.kind == :sound_effect_list }.to_h { |node| [node.name, node] }
          end

          def effect_list_name(name) = @names.of(:sound_effect_list, name)

          # --- recordings, through the mixer (runtime_features/mix/rg_mix.h) ---

          # The game's own `play` of a recording. Everything about it is fixed when the game is
          # built — the pitch it reads at, how loud, how far back it reads at its end — so it is
          # worked out here, the interpreter's way (Reference::Mixer#start), and handed over as
          # numbers.
          #
          # A recording that reads its rate or the sample it holds from out of the start file has
          # no step or no way back until the file is read, so the play reads that number from the
          # game's own array of them (#start_file_sound_number).
          def lower_play_sample(node)
            return lower_chip_play(node) if chip_plays&.play?(node.name)

            sample = @sound_log.recording(node.name)
            info = Assets::Sample.of(sample)
            settings = sample.settings_from_file
            frequency = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(node.pitch || info.note || :C4)
            step = if settings&.rate
                     start_file_sound_number(StartFileStep.new(recording: sample.name, frequency: frequency))
                   else
                     Statements::Int.new(Mixing.step(info, frequency, mix_clock.rate))
                   end
            back = if !node.loop
                     Statements::Int.new(0)
                   elsif settings&.holds_from || settings&.length || settings&.brr
                     start_file_sound_number(StartFileHold.new(recording: sample.name))
                   else
                     Statements::Int.new(info.loop_length.positive? ? info.loop_length : info.length)
                   end
            levels = @program.described_console.mix_levels
            [eval_call("rg_mix_play", Statements::Int.new(@sound_log.recording_number(node.name)), step,
                       Statements::Int.new(levels.fetch(node.volume, levels[:full])), back,
                       Statements::Int.new(node.loop ? 1 : 0))]
          end

          # --- a recording's settings read from the start file (IR::StartFile::RecordingSettings) ---
          #
          # A recording's rate, the sample it holds from and its envelope are numbers the build
          # works a play and a note out from: the step a voice reads the recording at, how far
          # back it reads at its end, and the shape's four numbers. Where one of them is in the
          # start file, the build writes what it works out from a stand-in and the routine that
          # reads the file writes each number again from the file's:
          #
          #   rg_mix_fill_steps   the step of each play and each note's row, from the rate;
          #   rg_mix_fill_holds   how far back each reads, from the sample held from;
          #   rg_mix_fill_shapes  the recording's shape, and each row that takes it.
          #
          # They write into the game's own array for a play's numbers, and into the tables of
          # recordings and of note rows, which such a game declares as written.
          #
          # They are the mix feature's (RuntimeFeatures), which every game that declares a
          # recording is built with.

          # A number of a play that is known once the file is read: the step that sounds
          # +recording+ at +frequency+, or how far back +recording+ reads at its end.
          StartFileStep = Data.define(:recording, :frequency)
          StartFileHold = Data.define(:recording)

          # The entry of the game's array of such numbers that holds +number+, as a play reads it.
          def start_file_sound_number(number)
            entry = @start_file_sound_numbers.index(number) || (@start_file_sound_numbers << number).size - 1
            Statements::Index.new(start_file_sound_numbers_name, Statements::Int.new(entry))
          end

          def start_file_sound_numbers_name = @names.own("start_file_sound_numbers")

          # The array's declaration, which goes with the tables; nothing for a game with no such number.
          def start_file_sound_number_arrays
            [*(unless @start_file_sound_numbers.empty?
                 Statements::StartFileArray.new(name: start_file_sound_numbers_name, type: "int32_t", count: @start_file_sound_numbers.length)
               end),
             *(unless brr_recordings_decoded.empty?
                 Statements::StartFileArray.new(name: brr_decoded_name, type: "int32_t", count: brr_recordings_decoded.length * BRR_DECODED_NUMBERS)
               end)]
          end

          # A row of the table of note rows that takes a number from the start file: the row of
          # +recording+ read at +pitch+, which takes its shape from the recording where +recording_shape+.
          StartFileNoteRow = Data.define(:row, :recording, :pitch, :recording_shape)

          # Where a row's step, the way back and the shape start in the table of note rows, and a
          # recording's shape in the table of recordings: past each table's count.
          NOTE_SOUND_NUMBERS = 8
          NOTE_SOUND_STEP_AT = 1
          NOTE_SOUND_BACK_AT = 2
          NOTE_SOUND_SHAPE_AT = 3
          RECORDING_NUMBERS = 7
          RECORDING_LENGTH_AT = 1
          RECORDING_SHAPE_AT = 2

          # How each runtime's rg_mix_fill_shapes is told an envelope is kept
          # (IR::StartFile::EnvelopeBytes#kept_as).
          ENVELOPES_KEPT_AS = Ractor.make_shareable({ envelope: 0, snes_envelope: 1 })

          def recordings_with_settings_in_start_file = @sound_log.recordings.select(&:settings_from_file)

          # The calls that fill every number worked out from a recording's settings in the file,
          # and then each part's notes that are in it (#build_start_file_note_fills).
          # The sound's tables are made first, since making them is what finds the note rows.
          def build_start_file_sound_fills
            sound_tables
            build_start_file_settings_fills + build_start_file_spu_recording_fills + build_start_file_wave_fills + build_start_file_note_fills
          end

          def takes_runtime_feature?(name) = runtime_features.any? { |feature| feature.name == name }

          def build_start_file_settings_fills
            recordings_with_settings_in_start_file.flat_map do |sample|
              settings = sample.settings_from_file
              rows = @start_file_note_rows.select { |row| row.recording == sample.name }
              backs = if settings.brr
                        start_file_brr_fills(sample, rows)
                      elsif settings.length
                        start_file_length_fills(sample, rows)
                      elsif settings.holds_from
                        start_file_hold_fills(sample, rows)
                      end
              [*(start_file_step_fills(sample, rows) if settings.rate), *backs, *(start_file_shape_fills(sample, rows) if settings.envelope)]
            end
          end

          # A recording's length from the file: the length its entry in the table of recordings holds
          # (rg_mix_fill_length), and how far back each play and each note's row reads at its end,
          # which is the length less the sample it holds from, whether that sample is in the file or
          # the game's (rg_mix_fill_backs). A looping play that holds from no sample reads it all again;
          # a note's row reads nothing again. A hold in the file with every bit set is no sample.
          def start_file_length_fills(sample, rows)
            settings = sample.settings_from_file
            length = [*start_file_number_rules(settings.length), sample.bytes.bytesize]
            hold = settings.holds_from ? [1, *start_file_number_rules(settings.holds_from), -1] : [0, 0, 0, 0, 0, sample.holds_from || -1]
            entry = 1 + (@sound_log.recording_number(sample.name) * RECORDING_NUMBERS) + RECORDING_LENGTH_AT
            plays = @start_file_sound_numbers.each_index.select { |at| @start_file_sound_numbers[at] == StartFileHold.new(recording: sample.name) }
            in_rows = rows.map { |row| 1 + (row.row * NOTE_SOUND_NUMBERS) + NOTE_SOUND_BACK_AT }
            [eval_call("rg_mix_fill_length", @names.own("recordings"), drawing_array("start_file_lengths", "int32_t", [*length, 1, entry])),
             *{ start_file_sound_numbers_name => [plays, 1], @names.own("note_sounds") => [in_rows, 0] }.filter_map do |array, (entries, whole)|
               next if entries.empty?

               eval_call("rg_mix_fill_backs", array, drawing_array("start_file_backs", "int32_t", [*length, *hold, whole, entries.size, *entries]))
             end]
          end

          # A recording in the Super Nintendo chip's format in the file (IR::StartFile::BRR). Its samples,
          # how many there are and the sample it holds from are all what the chip decodes from the
          # file's bytes, so the routine decodes each such recording once, into its place in the array
          # of every recording's samples (rg_mix_fill_brr, #build_start_file_recording_fills), and
          # keeps the length and the hold it came to in an array of the game's own, two numbers for
          # each (BRR_DECODED_NUMBERS: the length, then the sample held from or -1 for none). Then,
          # for each recording declared from it, the length its entry in the table of recordings
          # holds (rg_mix_fill_decoded_length) and how far back each play and each note's row reads
          # at its end (rg_mix_fill_decoded_backs): a looping play that holds from no sample reads it
          # all again, a note's row nothing.
          BRR_DECODED_NUMBERS = 2

          def brr_decoded_name = @names.own("brr_decoded")

          # The recordings decoded as the game starts: one of each that start at one place.
          def brr_recordings_decoded = kept_recordings.select { |sample| sample.settings_from_file&.brr }

          # Where +sample+'s two numbers start in the array of decoded recordings.
          def brr_decoded_entry(sample)
            start = recording_starts.fetch(sample.name)
            brr_recordings_decoded.index { |kept| recording_starts.fetch(kept.name) == start } * BRR_DECODED_NUMBERS
          end

          # The call that decodes +sample+ (rg_mix.h has what its rules are).
          def brr_decode_fill(sample)
            where = sample.settings_from_file.brr
            loop_rules = where.loop_at.is_a?(IR::StartFile::Number) ? [1, 0, *start_file_number_rules(where.loop_at)] : [0, where.loop_at, 0, 0, 0, 0]
            rules = [recording_starts.fetch(sample.name), sample.bytes.bytesize, where.at, where.count, brr_decoded_entry(sample),
                     VBlank::Audio::SNESRecording::MOST_PASSES, *loop_rules]
            eval_call("rg_mix_fill_brr", recording_samples_name, brr_decoded_name, drawing_array("start_file_brr", "int32_t", rules))
          end

          def start_file_brr_fills(sample, rows)
            entry = brr_decoded_entry(sample)
            length_at = 1 + (@sound_log.recording_number(sample.name) * RECORDING_NUMBERS) + RECORDING_LENGTH_AT
            plays = @start_file_sound_numbers.each_index.select { |at| @start_file_sound_numbers[at] == StartFileHold.new(recording: sample.name) }
            in_rows = rows.map { |row| 1 + (row.row * NOTE_SOUND_NUMBERS) + NOTE_SOUND_BACK_AT }
            [eval_call("rg_mix_fill_decoded_length", @names.own("recordings"), brr_decoded_name,
                       drawing_array("start_file_decoded_lengths", "int32_t", [entry, 1, length_at])),
             *{ start_file_sound_numbers_name => [plays, 1], @names.own("note_sounds") => [in_rows, 0] }.filter_map do |array, (entries, whole)|
               next if entries.empty?

               eval_call("rg_mix_fill_decoded_backs", array, brr_decoded_name,
                         drawing_array("start_file_decoded_backs", "int32_t", [entry, whole, entries.size, *entries]))
             end]
          end

          # A whole number of 64 bits as two of 32, the high half first: how a runtime is handed a
          # number with a fraction (IEEE 754, the form C, JavaScript and Ruby all keep one in), so
          # each works a step out from exactly the number the build would.
          def double_halves(number) = [number.to_f].pack("G").unpack("l>l>")

          # The numbers that say where a Number is in the file and how it is kept.
          def start_file_number_rules(where)
            [where.at, Build::ELEMENT_BYTES.fetch(where.width), where.format.high_byte_first ? 1 : 0, where.signed ? 1 : 0]
          end

          # The steps read at a rate from the file. A step is the rate against the mix's, times the
          # note against the one the recording was made at (IR::Mixing.step). The second part is
          # known here, so each step is handed over as that ratio, and the runtime does the rest of
          # the same sum once it has the rate.
          def start_file_step_fills(sample, rows)
            note = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(sample.note || :C4)
            head = [*start_file_number_rules(sample.settings_from_file.rate), *double_halves(mix_clock.rate)]
            plays = @start_file_sound_numbers.each_with_index.select { |number, _| number.is_a?(StartFileStep) && number.recording == sample.name }
            in_plays = plays.map { |number, entry| [entry, *double_halves(number.frequency.to_f / note)] }
            in_rows = rows.map { |row| [1 + (row.row * NOTE_SOUND_NUMBERS) + NOTE_SOUND_STEP_AT, *double_halves(row.pitch.to_f / note)] }
            start_file_sound_fill("rg_mix_fill_steps", "start_file_steps", head, in_plays, in_rows)
          end

          # How far back a held note reads, from the sample it holds from in the file: the
          # recording's length less that sample (Assets::Sample#loop_length). A hold with every
          # bit set is none (IR::StartFile.no_hold?): then a looping play reads it all again, and a
          # note's row reads nothing again, so each list is handed 1 or 0 for which it is.
          def start_file_hold_fills(sample, rows)
            head = [*start_file_number_rules(sample.settings_from_file.holds_from), sample.bytes.bytesize]
            plays = @start_file_sound_numbers.each_index.select { |entry| @start_file_sound_numbers[entry] == StartFileHold.new(recording: sample.name) }
            in_rows = rows.map { |row| 1 + (row.row * NOTE_SOUND_NUMBERS) + NOTE_SOUND_BACK_AT }
            { start_file_sound_numbers_name => [plays, 1], @names.own("note_sounds") => [in_rows, 0] }.filter_map do |array, (entries, whole)|
              next if entries.empty?

              eval_call("rg_mix_fill_holds", array, drawing_array("start_file_holds", "int32_t", [*head, whole, entries.size, *entries]))
            end
          end

          # The shape from the file: the recording's own, and each row of a note that set none and
          # whose part set none, which takes the recording's (#note_sound_row).
          def start_file_shape_fills(sample, rows)
            where = sample.settings_from_file.envelope
            envelope = VBlank::Audio::Envelope
            head = [where.at, ENVELOPES_KEPT_AS.fetch(where.kept_as), envelope::MOST, envelope::SCALE, envelope::FRAME_RATE]
            recording = [[1 + (@sound_log.recording_number(sample.name) * RECORDING_NUMBERS) + RECORDING_SHAPE_AT]]
            in_rows = rows.select(&:recording_shape).map { |row| [1 + (row.row * NOTE_SOUND_NUMBERS) + NOTE_SOUND_SHAPE_AT] }
            [eval_call("rg_mix_fill_shapes", @names.own("recordings"),
                       drawing_array("start_file_shapes", "int32_t", [*head, recording.size, *recording.flatten])),
             *(unless in_rows.empty?
                 [eval_call("rg_mix_fill_shapes", @names.own("note_sounds"),
                            drawing_array("start_file_shapes", "int32_t", [*head, in_rows.size, *in_rows.flatten]))]
               end)]
          end

          # One call for the numbers of a play (+in_plays+, into the game's own array) and one for
          # the note rows (+in_rows+, into their table); none for a list with nothing in it. Each
          # is handed +head+, how many entries follow, and the entries.
          def start_file_sound_fill(routine, rules_name, head, in_plays, in_rows)
            { start_file_sound_numbers_name => in_plays, @names.own("note_sounds") => in_rows }.filter_map do |array, entries|
              next if entries.empty?

              eval_call(routine, array, drawing_array(rules_name, "int32_t", [*head, entries.size, *entries.flatten]))
            end
          end

          # A game whose mix runs at the rate most of its recordings were made at
          # (IR::Mixing.requested_rate) lays its sound out from that rate, so a rate the build does
          # not know cannot be one of them. A console whose voices read at one rate whatever the
          # recordings' are needs no rate to lay its sound out, and nor does a game that names the
          # rate its sound is mixed at.
          def refuse_unknown_rate_setting_mix!
            console = @program.described_console
            return if console.recording_voice_hz || @program.mix_rate

            sample = @sound_log.recordings.find { |recording| recording.settings_from_file&.rate } or return
            raise LoweringError, "The recording #{sample.name.inspect} reads its rate from the #{@program.start_file.called} as the game " \
                                 "starts. On the #{console.title}, the sound is mixed at the rate that most recordings have, so " \
                                 "the build must know each rate. To fix this, name the rate the sound is mixed at, like " \
                                 "`sound: { mix_rate: 13379 }` where the game is named. Or give `rate:` a number, or build the game all-in-one."
          end

          # ...and its `stop`, of one recording or, with no name, of every one the game plays.
          def lower_stop_sample(node)
            if chip_plays&.play?(node.name)
              return [eval_call("rg_mix_chip_stop", Statements::Int.new(chip_plays.sounds.keys.index(node.name)),
                                Statements::Int.new(@sound_log.recording_number(node.name)))]
            end

            [eval_call("rg_mix_stop", Statements::Int.new(node.name ? @sound_log.recording_number(node.name) : -1))]
          end

          # The rate the mix runs at and how many samples a frame holds: the console's own clock
          # for the rate the game's recordings ask for, as the interpreter takes it.
          def mix_clock = @mix_clock ||= @program.described_console.sample_clock(Mixing.requested_rate(@program))

          # How the mix runs (see the layout atop runtime_features/mix/rg_mix.c). Its voices are as many as the
          # console sounds recordings together (Console::Description#recordings_at_once), as the
          # interpreter's mixer has.
          def mix_table
            sound = VBlank::Audio::Sound
            envelope = VBlank::Audio::Envelope
            mixes = Mixing.mixes?(@program)
            samples = mixes ? mix_clock.samples_a_frame : 0
            sound_table("mix", [mixes ? 1 : 0, samples, Mixing.shapes_any_note?(@program) ? 1 : 0,
                                mixes ? Mixing.slide_share(samples) : 0, @program.described_console.recordings_at_once,
                                sound::VOL_SHIFT,
                                sound::STEP_SHIFT, sound::GAIN_FRACTION, sound::RAMP_SPLIT, envelope::FULL, envelope::SCALE,
                                sound::LOUDNESS_TO_GAIN, envelope::WHOLE_GAIN_SHIFT,
                                full_depth? ? Mixing::FULL_DEPTH_SHIFT : 0,
                                SoundTimeline.of(@program).mixes_in_blank? ? 1 : 0,
                                chip_plays ? chip_plays.channels.size : 0])
          end

          # What the mixer is told of those sounds (runtime_features/mix/rg_mix.c, rg_game_chips).
          def chips_table
            rows = chip_plays ? IR::ChipSounds.rows(@program, chip_plays) : []
            frame = @program.described_console.frame_seconds
            numbers = rows.flat_map do |name, frequency, _|
              sound = chip_plays.sounds.fetch(name)
              [chip_plays.sounds.keys.index(name), sound.held_frames(frequency, frame) || 0, sound.recording_frames(frequency, frame),
               sound.busy_frames(frequency, frame), sound.release_frames(frequency, frame)]
            end
            sound_table("chips", [chip_plays ? chip_plays.channels.first : 0, chip_plays&.borrowed ? 1 : 0, *numbers])
          end

          # The sounds the game plays by name on an FM chip, and their voices; nil for none.
          def chip_plays
            return @chip_plays if defined?(@chip_plays)

            @chip_plays = IR::ChipSounds.of(@program, @program.described_console)
          end

          # A play of one: the computer's build has no FM chip, so it plays the recording on a
          # voice of the mixer kept for it, and logs what the chip would be written
          # (Reference#exec_chip_play). The row number says which sound, pitch and volume.
          def lower_chip_play(node)
            return [] if IR::ChipSounds.volume(node.volume).zero? # a muted play takes no voice

            frequency = IR::ChipSounds.frequency(chip_plays, node.name, node.pitch)
            row = [node.name, frequency, IR::ChipSounds.volume(node.volume)]
            number = IR::ChipSounds.rows(@program, chip_plays).index(row)
            info = Assets::Sample.of(@sound_log.recording(node.name))
            levels = @program.described_console.mix_levels
            [eval_call("rg_mix_chip_play", Statements::Int.new(number), Statements::Int.new(@sound_log.recording_number(node.name)),
                       Statements::Int.new(Mixing.step(info, frequency, mix_clock.rate)),
                       Statements::Int.new(levels.fetch(node.volume, levels[:full])))]
          end

          # Whether the game mixes at sixteen bits (IR::Mixing.full_depth?).
          def full_depth? = Mixing.full_depth?(@program)

          # Every recording the game declares, seven numbers each; and all their samples, in an
          # array of bytes of their own, since a sample is one and recordings can be most of a
          # game's sound.
          #
          # A game that mixes at sixteen bits has a second array beside it, as long, of each sample's
          # low byte: the first then holds each sample's high byte, so a sample is the two read
          # together, and an 8-bit recording is its bytes with low bytes of nought. Kept as two arrays
          # of bytes rather than one of sixteen bits so that a recording read from the start file is
          # filled into the first as it always was, and so that a long one is still embedded as
          # bytes (Native::Printer#print_embedded_array). Any other game's second array is empty.
          def recordings_tables
            recordings = @sound_log.recordings
            heads = recordings.map do |sample|
              info = Assets::Sample.of(sample)
              shape = info.envelope && !info.envelope.plain? ? info.envelope : nil
              [recording_starts.fetch(sample.name), info.length, shape ? 1 : 0,
               *(shape ? [shape.attack, shape.decay, shape.sustain, shape.release] : [0, 0, 0, 0])]
            end
            samples, low_bytes = recording_sample_bytes
            [sound_table("recordings", [recordings.size, *heads.flatten], writable: recordings_table_written_at_start?),
             Statements::ConstArray.new(name: recording_samples_name, type: "int8_t", values: samples, exported: true,
                                        writable: recordings_read_from_start_file?),
             Statements::ConstArray.new(name: @names.own("recording_low_bytes"), type: "uint8_t", values: low_bytes,
                                        exported: true)]
          end

          # The two arrays of #recordings_tables: every kept recording's samples, or their high bytes
          # in a game that mixes at sixteen bits, and their low bytes in such a game (none in any other).
          #
          # A recording read from the start file holds zeros until then, millions of them in a big
          # game, so its zeros are made at their length rather than read one byte at a time.
          def recording_sample_bytes
            unless full_depth?
              return [kept_recordings.flat_map do |sample|
                bytes = sample.bytes
                bytes.count("\x00") == bytes.bytesize ? Array.new(bytes.bytesize, 0) : bytes.unpack("c*")
              end, []]
            end

            levels = kept_recordings.flat_map { |sample| Mixing.full_depth_samples(sample) }
            shift = Mixing::FULL_DEPTH_SHIFT
            [levels.map { |level| level >> shift }, levels.map { |level| level & ((1 << shift) - 1) }]
          end

          # Where each recording's samples start in the array of them all, by its name. A recording's
          # seven numbers carry where its samples are and everything else about it (its length and
          # its shape), so recordings declared under several names with the same samples, as one
          # instrument's recording shaped several ways is, start at the same place and the array
          # holds those samples once (two of the same bytes and different sixteen bits are two).
          # Two that read their samples from the start file are the same
          # only when they read the same place in it: what the build holds for both is zeros.
          def recording_starts
            @recording_starts ||= begin
              at = 0
              starts = {}
              @sound_log.recordings.to_h do |sample|
                kept = [sample.bytes, sample.full_samples, sample.from_file, sample.settings_from_file&.brr]
                unless starts.key?(kept)
                  starts[kept] = at
                  at += sample.bytes.bytesize
                end
                [sample.name, starts.fetch(kept)]
              end
            end
          end

          # The recordings whose samples the array holds, in its order: the first of each that start
          # at one place (#recording_starts).
          def kept_recordings = @sound_log.recordings.uniq { |sample| recording_starts.fetch(sample.name) }

          def recording_samples_name = @names.own("recording_samples")

          # Whether a recording takes its samples from the file the program is handed as it starts,
          # as they are or decoded from the Super Nintendo chip's format. Its samples are then zeros
          # in the array above, which the runtime overwrites in place.
          def recordings_read_from_start_file? = @sound_log.recordings.any? { |sample| sample.from_file || sample.settings_from_file&.brr }

          # Whether a recording takes its shape or its length from that file, which the routine
          # writes into the table of recordings.
          def recordings_table_written_at_start?
            @sound_log.recordings.any? do |sample|
              settings = sample.settings_from_file
              settings&.envelope || settings&.length || settings&.brr
            end
          end

          # rg_mix.h, rg_music.h and rg_sound.h declare each array const unless told it is written: the samples
          # when a recording reads them from the start file, the table of recordings when one reads
          # its shape from there, the table of note rows when a row takes a number from there or
          # a part reads its notes from there (whose notes between keys are rows written then), and
          # the table of waveforms when a part reads its wave from there.
          # Must be asked once the sound's tables are made, which is what finds those rows.
          def written_sound_array_defines
            [("RG_RECORDING_SAMPLES_WRITABLE" if recordings_read_from_start_file?),
             ("RG_RECORDINGS_WRITABLE" if recordings_table_written_at_start?),
             ("RG_NOTE_SOUNDS_WRITABLE" unless @start_file_note_rows.empty? && @start_file_note_fills.empty?),
             ("RG_MUSIC_WRITABLE" unless @start_file_note_fills.empty?),
             ("RG_WAVEFORMS_WRITABLE" unless waves_from_start_file.empty?)].compact.map { |name| Statements::Define.new(name) }
          end

          # Each recording that reads its samples from the file, written into its place in the array of
          # every recording's samples, as long as the zeros it holds; or decoded there from the chip's
          # format (#brr_decode_fill).
          def build_start_file_recording_fills
            kept_recordings.filter_map do |sample|
              next brr_decode_fill(sample) if sample.settings_from_file&.brr
              next unless sample.from_file

              start = recording_starts.fetch(sample.name)
              eval_call("rg_start_file_fill_bytes", recording_samples_name, Statements::Int.new(start),
                        Statements::Int.new(sample.bytes.bytesize), Statements::Int.new(sample.from_file))
            end
          end

          # Each song list a run can pick from, as the numbers of its songs.
          def song_list_tables
            picked = @reachable.filter_map { |node| node.name if node.kind == :play_from_list }.uniq
            picked.map do |name|
              Statements::ConstArray.new(name: song_list_name(name), type: "int32_t",
                                values: song_lists.fetch(name).songs.map { |song| @sound_log.song_number(song) })
            end
          end

          # Each sound effect list a run can play from, as the numbers of its effects.
          def effect_list_tables
            played = @reachable.filter_map { |node| node.name if node.kind == :play_sound_effect }.uniq
            played.map do |name|
              Statements::ConstArray.new(name: effect_list_name(name), type: "int32_t",
                                values: effect_lists.fetch(name).effects.map { |effect| @sound_log.effect_number(effect) })
            end
          end

          # Every sound effect, in the order declared, as the player reads it (see the layout atop
          # runtime_features/music/rg_music.c): whether any of them plays the wave voice, which changes how that
          # voice's waveform is put in; 1 for the sound program's timer clock, else nought; what the effects'
          # tempo count adds a wake on that clock, nought on the blank clock (Reference::Player::TimerCounting);
          # 1 where they cut their own notes, else nought (IR::Tunes.effects_cut_notes?); where a song's start
          # sets the tempo count, -1 for nowhere (IR::Tunes.effect_count_at_song_start); the sound driver's
          # habits as bits (IR::Tunes.driver_habit_bits, and KEEPS_LAST_REQUEST_BIT);
          # then each one's song, where its notes are, rank, group,
          # priority and whether it keeps its voices; and then the effects again, highest rank
          # first, which is the order a frame plays them in. On the timer clock, the clock's numbers after
          # them (#driver_wake_clock_numbers).
          def effects_table
            songs = @sound_log.sound_effects.map { |name| @sound_log.song(name) }
            groups = songs.filter_map(&:group).uniq
            rows = songs.each_with_index.map do |song, order|
              rank = Tunes.effect_rank(song, order)
              [@sound_log.song_number(song.name), effect_notes_number(song.name), rank,
               song.group ? groups.index(song.group) : -1, Tunes.priority_of(rank), song.keeps_voices ? 1 : 0]
            end
            by_rank = Tunes.effects_by_rank(songs).map { |name, _| @sound_log.effect_number(name) }
            # Each wave note puts its waveform in itself where an effect plays the wave voice, or a
            # note names a waveform of its own.
            plays_wave = songs.any? { |song| Tunes.parts_on(song, :wave).positive? } || !@sound_log.note_waves.empty? ||
                         !@sound_log.waves_of_records.empty?
            on_blank = SoundTimeline.of(@program).driver_on_blank?
            clock = driver_wake_clock
            driver = if on_blank then DRIVER_ON_BLANK
                     elsif clock then DRIVER_ON_TIMER
                     else NO_DRIVER
                     end
            effect_step = clock ? Tunes.effect_tempo_step(@program) || Tunes::CLOCK_MODULUS : 0
            cuts = Tunes.effects_cut_notes?(@program) ? 1 : 0
            habits = Tunes.driver_habit_bits(@program) | (Tunes.keeps_last_request?(@program) ? KEEPS_LAST_REQUEST_BIT : 0) |
                     (@program.described_console.call_rounds_ticks ? CALL_ROUNDS_TICKS_BIT : 0) |
                     (@program.described_console.blank_wake_makes_at_call_requests ? CALL_WAITS_FOR_LOOP_BIT : 0) |
                     (Tunes.effects_at_once(@program).to_i << 8) # the cap, above the habits' bits
            counts = [Tunes.effect_count_at_song_start(@program) || -1, habits]
            sound_table("effects", [rows.size, plays_wave ? 1 : 0, driver, effect_step, cuts, *counts, *rows.flatten, *by_rank,
                                    *(driver_wake_clock_numbers(clock, 7 + rows.flatten.size + by_rank.size) if clock)])
          end

          # The sound driver's habit of hearing only the last effect and the last song asked before a wake
          # (Audio::SoundDriver's +keeps_last_request+), the bit above IR::Tunes.driver_habit_bits'
          # (rg_music.c's HABIT_KEEPS_LAST_REQUEST).
          KEEPS_LAST_REQUEST_BIT = 16
          # ...and two a console: a sound started at its call rounds its later ticks to the
          # nearest wake (rg_music.c's HABIT_CALL_ROUNDS_TICKS), and one asked before the game loop
          # waits for the first wake (HABIT_CALL_WAITS_FOR_LOOP).
          CALL_ROUNDS_TICKS_BIT = 32
          CALL_WAITS_FOR_LOOP_BIT = 64

          # Which wake the effects table names: none (the player plays a frame at each blank), the
          # driver's timer, or the driver's wake at each blank (rg_music.c's TIMER_CLOCK and
          # DRIVER_ON_BLANK).
          NO_DRIVER = 0
          DRIVER_ON_TIMER = 1
          DRIVER_ON_BLANK = 2

          # The numbers of the timer clock, written from +at+ in the effects table: a wake and a
          # frame in the clock's units (IR::SoundTimeline#wake_clock), the first wake in two halves,
          # the high first, and how many units before a blank its slice of mixed sound is made
          # (SoundTimeline#mix_moment); what a wake adds to the count of the frames of a note's
          # shapes, nought where they step once a wake (Console::Description#sound_shape_step);
          # then for each song, by its number, where its stretches are in the table; then each
          # song's stretches, how many and then each one's first tick and what the song's tempo
          # count adds a wake from there (IR::Tunes.song_wake_steps).
          def driver_wake_clock_numbers(clock, at)
            refuse_wake_clock_too_fine!(clock) if SoundTimeline.of(@program).timer?
            songs = @sound_log.songs
            timeline = SoundTimeline.of(@program)
            stretches = songs.map do |song|
              Tunes.song_wake_steps(song, timeline.wakes_a_second, on_blank: timeline.driver_on_blank?)
            end
            starts = []
            place = at + 6 + songs.size
            shape_step = @program.described_console.sound_shape_step(timeline.wakes_a_second)
            stretches.each do |each|
              starts << place
              place += 1 + (each.size * 2)
            end
            [clock.wake, clock.frame, clock.first >> 32, clock.first & 0xFFFF_FFFF, clock.mix_early, shape_step || 0, *starts,
             *stretches.flat_map { |each| [each.size, *each.flatten] }].map { |number| number >= 2**31 ? number - 2**32 : number }
          end

          # The runtimes keep a wake and a frame in a 32-bit number, so a rate or a first wake that
          # needs a smaller unit than that holds is refused. Every build of the game refuses it in
          # the same words (Guardrails::Checks::SoundDriverRateTooFine runs before a lowering does).
          def refuse_wake_clock_too_fine!(_clock)
            text = Guardrails::Checks::SoundDriverRateTooFine.refusal_text(SoundTimeline.of(@program), @program)
            raise LoweringError, text if text
          end

          # The player reads the music volume the game keeps, when it keeps one: a game that never
          # names `music_volume` plays every part at its written volume with nothing worked out. A
          # game with no music feature has no player to tell.
          def sound_power_on
            return [] unless variable_names.include?(Tunes::LEVEL) && takes_runtime_feature?(:music)

            [eval_call("rg_music_follow_level", Statements::AddressOf.new(variable(Tunes::LEVEL)))]
          end

          # Everything about the game's sound that the runtime reads, as arrays of whole numbers
          # (their layouts are atop runtime/rg_sound.c).
          # Made once: the routine that reads the start file asks for them before they are written out,
          # to learn the note rows it fills.
          def sound_tables
            # The music is written first: writing it is what finds the rows of note_sounds_table.
            @sound_tables ||= [sound_rules_table, waveform_table, music_table, note_sounds_table, effects_table, beep_table,
                               wave_table, hit_table, mix_table, chips_table, *recordings_tables, *song_list_tables, *effect_list_tables,
                               *spu_tables]
          end

          # Where the console's voices read sound memory (the PlayStation), what its sound chip plays them
          # from (runtime/rg_spu.c): the chip's numbers, where each loop starts, and the loops, the same
          # sound memory the console's own build makes (PS1::SPUTables). None for any other console.
          #
          # A game with scenes can have more than the chip holds: the console's build reads a
          # level's recordings with the level. A computer keeps them all, so only the console's own
          # build refuses such a game.
          #
          # A wave read from the start file has a loop of its own there, made of its stand-in, which the
          # runtime writes again from the file as the game starts (#build_start_file_wave_fills), so that
          # table is written then.
          def spu_tables
            return [] unless voices_read_sound_memory?

            count = waves_from_start_file.size
            memory = PS1::SoundMemory.new(@program, waveforms: waveforms[0...first_start_file_waveform], waves_from_file: count)
            memory.refuse_overflow! if @program.walk.none? { |node| node.kind == :case }
            @spu_memory = memory
            laid_out = PS1::SoundMemory.laid_out_at_start(@program).values
            [sound_table("spu_rules", PS1::SPUTables.rules(@program.main_volume)),
             sound_table("spu_loops", PS1::SPUTables.loops(memory, waveforms, waves_from_file: count)),
             sound_table("spu_memory", PS1::SPUTables.memory(memory), writable: count.positive? || !laid_out.empty?),
             sound_table("spu_recordings", PS1::SPUTables.recordings(memory, @sound_log.recordings),
                         writable: laid_out.any? { |node| PS1::SoundMemory.back_read_at_start?(node) })]
          end

          # A recording laid out as the game starts (PS1::SoundMemory.laid_out_at_start), on a console
          # whose voices read sound memory: its samples, hold or length are in the start file. Where its
          # hold or length is, its way back in the table of where each recording is, a looping play's
          # way (reading it all again where it holds from none), worked out as the mixer's is
          # (#start_file_spu_back_fill); then the recording, as long as the mixer's table of recordings
          # has it, encoded into the loop it plays from once through and laid out round that way back
          # into the one it plays from holding (rg_spu_fill_recording). Each comes after the fills of
          # the recordings' samples and of the mixer's numbers, which it reads. None on any other console.
          def build_start_file_spu_recording_fills
            return [] unless voices_read_sound_memory?

            laid_out = PS1::SoundMemory.laid_out_at_start(@program)
            @sound_log.recordings.select { |sample| laid_out.key?(sample.name) }.flat_map do |sample|
              once = @spu_memory.laid_out_start(sample.name, :once)
              held = @spu_memory.laid_out_start(sample.name, :held)
              next [] unless once || held

              number = @sound_log.recording_number(sample.name)
              [*(start_file_spu_back_fill(sample, number) if held && PS1::SoundMemory.back_read_at_start?(sample)),
               eval_call("rg_spu_fill_recording", @names.own("spu_memory"), @names.own("recordings"), @names.own("spu_recordings"),
                         recording_samples_name,
                         drawing_array("start_file_laid_out", "int32_t", [number, recording_starts.fetch(sample.name), once || -1, held || -1]))]
            end
          end

          # How far back recording +sample+ (the mixer's +number+) reads played holding, in the table of
          # where each recording is in sound memory: the fill the mixer's own numbers take, from the
          # length and the hold in the file (rg_mix_fill_backs), the hold alone (rg_mix_fill_holds), or
          # what a recording in the Super Nintendo chip's format decoded to (rg_mix_fill_decoded_backs).
          def start_file_spu_back_fill(sample, number)
            settings = sample.settings_from_file
            entry = 1 + (number * PS1_RECORDING_NUMBERS) + 1
            if settings.brr
              eval_call("rg_mix_fill_decoded_backs", @names.own("spu_recordings"), brr_decoded_name,
                        drawing_array("start_file_decoded_backs", "int32_t", [brr_decoded_entry(sample), 1, 1, entry]))
            elsif settings.length
              length = [*start_file_number_rules(settings.length), sample.bytes.bytesize]
              hold = settings.holds_from ? [1, *start_file_number_rules(settings.holds_from), -1] : [0, 0, 0, 0, 0, sample.holds_from || -1]
              eval_call("rg_mix_fill_backs", @names.own("spu_recordings"), drawing_array("start_file_backs", "int32_t", [*length, *hold, 1, 1, entry]))
            else
              head = [*start_file_number_rules(settings.holds_from), sample.bytes.bytesize]
              eval_call("rg_mix_fill_holds", @names.own("spu_recordings"), drawing_array("start_file_holds", "int32_t", [*head, 1, 1, entry]))
            end
          end

          # How many numbers each recording has in the table of where each recording is in sound
          # memory (PS1::SPUTables.recordings).
          PS1_RECORDING_NUMBERS = 3

          def voices_read_sound_memory? = @program.described_console.voices_read_sound_memory

          # +writable+ is for a table the routine that reads the start file writes into.
          def sound_table(name, values, writable: false)
            Statements::ConstArray.new(name: @names.own(name), type: "int32_t", values: values, exported: true, writable: writable)
          end

          # The rules every voice keeps: how fast each one's clock ticks, how often the program's
          # console hands its voices on to the speaker, the music volume a part sounds at in full
          # and how far to shift back down by it, the wave voice's loudness for each written
          # volume, the part of a rank that tells a sound effect from the song, how much of a 64th of
          # a second a frame lasts, for a swell held under the music volume, and the main volume the
          # game named for all its sound, in 127ths (Program#main_volume), or -1 where it named none:
          # the speaker plays the whole mix at that share, and the log names it as the sound is
          # switched on, as the interpreter's does.
          def sound_rules_table
            sound = VBlank::Audio::Sound
            quarters = (0..15).map { |volume| wave_quarters(sound.wave_level(volume)) }
            sound_table("sound_rules", [sound::SQUARE_CLOCK_HZ, sound::WAVE_CLOCK_HZ, sound::NOISE_CLOCK_HZ,
                                        @program.described_console.voice_output_hz, Tunes::FULL_LEVEL,
                                        Tunes::LEVEL_SHIFT, *quarters,
                                        Tunes::ORDER_MASK, Tunes::COUNTED_A_FRAME, @program.main_volume || MAIN_VOLUME_NONE])
          end

          # How many quarters of each step the wave voice plays at loudness +level+: all four for
          # three quarters on a console whose voice has no such loudness, as its cartridge plays it.
          def wave_quarters(level)
            return 4 if level == :three_quarter && !@program.described_console.wave_plays_three_quarters

            VBlank::Audio::Sound.wave_level_quarters(level)
          end

          # The sound rules' main volume where the game named none (rg_sound.c's MAIN_VOLUME).
          MAIN_VOLUME_NONE = -1

          # Every different waveform the game can put on the wave voice, 32 steps each, numbered as
          # the sound log numbers them (SoundLog#waveforms): the ones its `wave`s name and its songs'
          # parts play, then the ones its notes name for themselves, then one for each wave read from
          # the start file (#waves_from_start_file), held as its stand-in until rg_music_fill_wave
          # writes it.
          def waveforms = @sound_log.waveforms

          # Each different place in the start file a part or a note reads its wave from (StartFile::Wave).
          def waves_from_start_file = @sound_log.waves_from_start_file

          def waveform_number(shape) = waveforms.index(VBlank::Audio::Sound.wavetable(shape))

          # The waveform a part plays: its own, or the one its wave in the start file is written into.
          def part_waveform_number(part)
            return waveform_number(part.wave) unless part.wave_from_file

            first_start_file_waveform + waves_from_start_file.index(part.wave_from_file)
          end

          # The number of the first waveform written from the start file, which come after the rest.
          def first_start_file_waveform = @sound_log.first_start_file_waveform

          def waveform_table = sound_table("waveforms", [waveforms.size, *waveforms.flatten], writable: !waves_from_start_file.empty?)

          # A wave a part reads from the start file, written into its place in the table of waveforms
          # (rg_music_fill_wave), and on a console whose voices read sound memory into its loop there
          # too (rg_spu_fill_wave). None for a game with no music feature, which never plays the part.
          def build_start_file_wave_fills
            return [] unless takes_runtime_feature?(:music)

            waves_from_start_file.each_with_index.flat_map do |wave, number|
              which = Statements::Int.new(first_start_file_waveform + number)
              filled = [eval_call("rg_music_fill_wave", @names.own("waveforms"), which, Statements::Int.new(wave.at))]
              filled << eval_call("rg_spu_fill_wave", @names.own("spu_memory"), @names.own("waveforms"), which) if voices_read_sound_memory?
              filled
            end
          end

          # How many beeps the game makes, and each as the runtime reads it: how long one wave
          # lasts, how much of it is high, the volume it starts at, and how long it holds each step
          # of volume as it fades.
          def beep_table
            rows = @sound_log.effects.map do |effect|
              [VBlank::Audio::Sound.square_wave_ticks(effect.frequency), VBlank::Audio::Sound::SQUARE_HIGH_EIGHTHS.fetch(effect.duty),
               effect.volume, VBlank::Audio::Sound::FADE_STEP_SIXTY_FOURTHS.fetch(effect.decay)]
            end
            sound_table("beeps", [rows.size, *rows.flatten])
          end

          # Each different `wave` the game asks for: which waveform, how long one wave of it lasts,
          # and how many quarters of each step its loudness keeps.
          def wave_table
            sound = VBlank::Audio::Sound
            rows = @sound_log.waves.map do |wave|
              [waveform_number(wave.fetch(:shape)), sound.wave_voice_ticks(wave.fetch(:frequency)),
               wave_quarters(wave.fetch(:volume))]
            end
            sound_table("waves", [rows.size, *rows.flatten])
          end

          # Each different hit the game makes with `noise`: how long a step of its hiss lasts, how
          # many bits its pattern comes out of, the volume it starts at, and how long it holds
          # each step of volume as it fades.
          def hit_table
            sound = VBlank::Audio::Sound
            rows = @sound_log.hits.map do |hit|
              [sound.noise_hit_step_ticks(hit.fetch(:pitch)), sound.noise_register_bits(hit.fetch(:metallic)),
               hit.fetch(:volume), sound::FADE_STEP_SIXTY_FOURTHS.fetch(hit.fetch(:decay))]
            end
            sound_table("hits", [rows.size, *rows.flatten])
          end

          # Every song, as the runtime reads them: how many there are, where each starts, and
          # then the songs.
          #
          # A part that reads its notes from the start file is written as room for them
          # (#encoded_part_read_at_start), and where that room is in the table is known only here, so
          # each such part's fill is kept with its place (#build_start_file_note_fills).
          def music_table
            songs = @sound_log.songs.map { |song| [song, Tunes.loop_passes(song), !Tunes.plays_once?(song)] }
            effects = @sound_log.sound_effects.map do |name|
              song = @sound_log.song(name)
              [song, effect_passes(song), false]
            end
            starts = []
            at = 1 + songs.size + effects.size # past the count and the starts themselves
            entries = (songs + effects).map do |song, passes, comes_round|
              @note_fills_of_entry = []
              numbers = encoded_song(song, passes, comes_round: comes_round)
              starts << at
              if song.length_from_file
                @start_file_length_fills << StartFileLengthFill.new(song_at: at, where: song.length_from_file,
                                                                    longest: song.total_frames)
              end
              @note_fills_of_entry.each { |fill| @start_file_note_fills << fill.with(notes_at: at + fill.notes_at, song_at: at) }
              at += numbers.size
              numbers
            end
            sound_table("music", [entries.size, *starts, *entries.flatten], writable: !@start_file_note_fills.empty?)
          end

          # A sound effect's notes, written again after every song. It plays once and never comes
          # round, so each part is its notes as written, as the interpreter's player walks them —
          # where the same Score played as a tune (a game may name it in `play_song`) is put right
          # for coming round (Tunes.loop_passes), which can add a rest the effect does not have.
          def effect_passes(song) = song.voices.map { |part| Tunes::Pass.new(first: part.events, again: []) }

          # Where each effect's notes are in the music table: after every song, in the order the
          # effects were declared.
          def effect_notes_number(name) = @sound_log.songs.size + @sound_log.effect_number(name)

          # One song as numbers: its length, where it loops from, whether it plays once and ends,
          # its rank, and each part, with its notes the first time through and every time after
          # (+passes+). Every song the game declares is written, played or not, so the numbering is
          # the one SoundLog gives.
          # +comes_round+ is whether the entry is played again from its loop frame: a song that does
          # not play once, and never a sound effect's notes.
          def encoded_song(song, passes, comes_round:)
            lanes = 0
            numbers = [song.total_frames, Tunes.loop_frame(song), Tunes.plays_once?(song) ? 1 : 0, Tunes.song_rank(song),
                       song.voices.size, *encoded_exact_loop(song)]
            song.voices.each_with_index.zip(passes) do |(part, number), pass|
              lane = Tunes.part_kind(part) == :recorded ? (lanes += 1) - 1 : nil
              if part.from_file
                numbers.concat(encoded_part_read_at_start(song, part, number, lane, comes_round: comes_round, part_at: numbers.size))
              else
                numbers.concat(encoded_part(part, number, pass, lane, song))
              end
            end
            numbers
          end

          # How a song that keeps the fraction of a frame its loop has (Audio::Score's +exact_loop+) comes round,
          # as the three numbers the player counts it with: the loop's whole frames, its fraction in 65536ths, and
          # where that count stands as the first time round ends (IR::Tunes.exact_loop). Nought for a song that
          # comes round on whole frames.
          def encoded_exact_loop(song)
            exact = Tunes.exact_loop(song)
            exact ? [exact.whole, exact.fraction, exact.first_fraction] : [0, 0, 0]
          end

          # The number the runtime knows a kind of part by.
          def part_kind_number(kind) = PART_KINDS.fetch(kind)

          # A part: which kind of voice it plays on, which of its song's parts it is, the two
          # things that give what its voice sounds like, and its notes. A recorded part's +lane+ is
          # which of the song's recorded parts it is.
          #
          # In a song that keeps the fraction of its loop (IR::Tunes.exact_loop), a note's frame number also holds
          # its place past its frame (Audio::Music::Part#places) above bit 16, which the player works out the
          # frame it strikes on from (IR::Tunes.due_frame).
          def encoded_part(part, number, pass, lane, song)
            kind = Tunes.part_kind(part)
            [part_kind_number(kind), number, *part_tone(kind, part, lane), pass.first.size, pass.again.size, *encoded_part_loop(part),
             *(pass.first + pass.again).flat_map { |note| encoded_note_in_song(note, part, kind, song) }]
          end

          # The frame a part that loops on its own (Audio::Music::PartLoop) comes round at, and the frame it comes round
          # to, then (IR::Tunes::ExactLoop) the loop's whole frames, its fraction in 65536ths and the count's value at the first
          # time round's end: five numbers, nought for a part that follows its song's own loop, and the last three nought for
          # a loop of whole frames.
          def encoded_part_loop(part)
            loop = part.own_loop
            return [0, 0, 0, 0, 0] unless loop

            exact = loop.exact
            [loop.end_frame, loop.from_frame, *(exact ? [exact.whole, exact.fraction, exact.first_fraction] : [0, 0, 0])]
          end

          # +note+ as encoded_note has it, its frame number holding its place in a loop that keeps its fraction.
          def encoded_note_in_song(note, part, kind, song)
            frame, place = Tunes.exact_frame_and_place(song, part, note.first)
            numbers = encoded_note(note, part, kind)
            numbers[0] = frame | (place << 16)
            numbers
          end

          # --- a part's notes read from the start file (IR::StartFile::Notes) ---
          #
          # The player walks a part's notes in the music table, so a part whose notes are in the
          # file is written as room for them: as many notes as its records can make, each on frame
          # -1, a frame no song is ever on, so the player passes none of them. The routine that
          # reads the file then writes the notes the records make over the first of that room
          # (rg_music_fill_notes), and what is left over stays unplayed.
          #
          # The runtime makes the notes by IR::StartFile::Notes' rule, and everything in that rule
          # that is a number is worked out here and handed over: the frame each tick falls on
          # (#tick_frames_array), and for the part what each key, each instrument and each volume a
          # record can name comes to in a note's six numbers (#start_file_note_rules). So no runtime
          # tunes a key or times a tick.

          # What fills one part's room: where its first note is in the music table, the rules, and
          # what the array of the frame each tick falls on is made from (#tick_frames_array), which
          # is declared only by a game that makes the call.
          # +room+ is the room for the notes the first time through and every time after, and where
          # the records are in the file and how many at most. +song_at+ is where the part's song
          # starts in the music table, its length first and its loop frame next, which the runtime
          # reads (a song's length from the file is written there first, #build_start_file_note_fills).
          # +rules+ are the rest.
          StartFileNotesFill = Data.define(:notes_at, :song_at, :room, :rules, :where, :total_frames)

          # What writes a song's length and loop frame from the file over the music table's
          # (IR::StartFile::SongLength): where the song starts in the table, where its numbers are in
          # the file, and the most frames it can last, which the table holds until then.
          StartFileLengthFill = Data.define(:song_at, :where, :longest)

          # A frame no song and no sound effect is ever on.
          NEVER_PLAYED = -1
          NUMBERS_PER_NOTE = 6
          NUMBERS_PER_PART = 11

          # +part_at+ is where the part starts in its song's numbers.
          def encoded_part_read_at_start(song, part, number, lane, comes_round:, part_at:)
            kind = Tunes.part_kind(part)
            where = part.from_file
            # One more than the records make where the song comes round: the rest or the held note
            # a part is put right with at its loop frame (IR::Tunes.loop_passes).
            first = where.most_events + (comes_round ? 1 : 0)
            again = comes_round ? where.most_events + 1 : 0
            @note_fills_of_entry << StartFileNotesFill.new(notes_at: part_at + NUMBERS_PER_PART, song_at: nil,
                                                           room: [first, again, where.at, where.count],
                                                           rules: [comes_round ? 1 : 0, *start_file_note_rules(part, kind, where)],
                                                           where: where, total_frames: song.total_frames)
            [part_kind_number(kind), number, *part_tone(kind, part, lane), first, again, *encoded_part_loop(part),
             *([NEVER_PLAYED, 0, 0, 0, 0, 0] * (first + again))]
          end

          # What a record comes to on this part, as the numbers of a note (#encoded_note): what a
          # rest's fourth number is; the fifth and sixth of a note that sounds, which are the
          # part's; how many instruments the part names; 1 for a part that plays a recording, whose
          # third number for a record's loudness is the loudness itself (Tunes.mix_loudness of
          # 15 * loudness / 512 is the loudness); then the third number for each volume
          # from 0 to 15 and for the part's own; for each instrument, the first that names the
          # same recording, which is how two notes are known to play the same one; the second
          # number for each key; and the fourth for each key, on the part's own instrument and
          # then on each it names (a part on a voice of the console's has the one list).
          #
          # After the fifth number, the fifth for a note that names each speaker a record can
          # (Original::PackNote::SIDES: both, the left, the right), which a recorded part does not
          # take, and how many noise clocks the part takes (Original::PackNote::CLOCK_BYTES on the
          # noise voice, else none), and how many bytes a record is; after the fourth for each key,
          # the second and the fourth for each of those clocks (IR::StartFile::Notes#clock_events),
          # and for a voiced part #voiced_note_rules.
          def start_file_note_rules(part, kind, where)
            events = where.key_events
            clocks = where.clock_events
            recorded = kind == :recorded
            sounding = encoded_note([0, events.first[1], nil, nil, nil], part, kind)
            sides = Original::PackNote::SIDES.values.map { |side| recorded ? sounding[4] : encoded_note(sided_event(events.first[1], side), part, kind)[4] }
            heard = [*(0..StartFile::MOST_VOLUME), part.volume].map { |volume| recorded ? Tunes.mix_loudness(volume) : volume }
            lasts = if recorded
                      [nil, *where.instruments].map { |name| events.map { |event| note_sound_row([0, event[1], name, nil, nil], part) } }
                    elsif kind == :fm
                      [events.map { |event| fm_note_instrument_number([0, event[1], nil], part) }] # a note's fourth number is its instrument
                    else
                      [events.map { |event| note_ticks(kind, event[1]) }]
                    end
            [recorded ? -1 : 0, sounding[4], sounding[5], where.instruments.size, recorded ? 1 : 0, *sides, clocks.size,
             where.record_bytes, *heard,
             *where.instruments.map { |name| kind == :fm ? @sound_log.fm_instrument_number(name) : where.instruments.index(name) },
             *events.map { |event| @sound_log.pitch_number(event[1]) }, *lasts.flatten,
             *clocks.map { |event| @sound_log.pitch_number(event[1]) }, *clocks.map { |event| note_ticks(kind, event[1]) },
             *voiced_note_rules(where, kind, part)]
          end

          # What a voiced record's settings come to on this part (IR::StartFile::Notes#takes), after the
          # rest, for a part whose records are voiced: the bits of Original::PackNote::NAMES the part
          # takes, how many pitch numbers it takes (all of them on a square or the wave, else none), and
          # the second and the fourth number of a note for each (Notes#pitch_number_events). How each
          # setting comes to a note's fifth and sixth numbers is the bits #encoded_note writes, so the
          # runtime puts the record's own bits in their places.
          #
          # After those, before the rules for a pitch between keys: how many waves the part names for
          # its notes (StartFile::Notes#waves) and each one's waveform number (HAS_WAVE), then a drum
          # hit's noise bits when it rattles and when it does not (HAS_NOISE_BITS).
          def voiced_note_rules(where, kind, part)
            return [] unless where.voiced

            numbers = where.pitch_number_events
            sound = VBlank::Audio::Sound
            [where.takes.sum { |setting| Original::PackNote::NAMES.fetch(setting) }, numbers.size,
             *numbers.map { |event| @sound_log.pitch_number(event[1]) }, *numbers.map { |event| note_ticks(kind, event[1]) },
             where.waves.size, *where.waves.map { |wave| @sound_log.note_waveform_number(wave) },
             sound.noise_register_bits(true), sound.noise_register_bits(false),
             *fall_note_rules(where),
             *hz_note_rules(where, kind, part)]
          end

          # What a voiced record's fall comes to on this part: the first row of note_sounds the
          # notes that fall are written into (one for each record, made here as room, steps nought
          # until used), 1 where a fall counts from its note's own tick
          # (StartFile::Notes#falls_from_their_tick?) and 0 where from its frame, then the
          # denominator, how many stretches of one tempo there are, and each one's first tick and
          # numerator (StartFile::FallPace), none where no fall is read. [-1, 0, 1, 0] for a part
          # that takes neither a fall nor an attenuation. The row's number is held to what a
          # note's flags keep (HAS_FALL).
          def fall_note_rules(where)
            takes = where.takes
            return [-1, 0, 1, 0] unless takes.include?(:fall) || takes.include?(:attenuation)

            first = note_sounds.size
            if first + where.count > MOST_FALL_ROWS
              raise NotMadeYet.new("This game's songs have more than #{MOST_FALL_ROWS} rows of notes that fall or play recordings. " \
                                   "#{build_name} does not make that yet. To fix this, give a part fewer notes.", part: "so many falls")
            end
            where.count.times { note_sounds << ([0] * NOTE_SOUND_NUMBERS) }
            pace = where.fall_pace
            stretches = pace ? pace.stretches : []
            [first, where.falls_from_their_tick? ? 1 : 0, pace ? pace.denominator : 1, stretches.size, *stretches.flatten]
          end

          # What a pitch between keys comes to on this part (`hz:`, Original::PackNote's hz), which no
          # list made here can hold, so the runtime works it out by the sums the build uses: the
          # kind of sum (HZ_NONE, HZ_NOISE, HZ_RECORDED or HZ_SQUARE, which has nothing more: the runtime
          # rounds the hz to the voice's wave length, Audio::Sound.square_wave_ticks), then for the noise voice each rung of its
          # ladder in Audio::Sound.noise_rung's order, its hz as two halves (#double_halves) and the
          # fourth number of a note on it; for a recording, the mix's rate as two halves, the first
          # of the rows of note_sounds the part's notes between keys are written into (one for each
          # record, made here as room), how many instrument lists there are, and for each (the part's
          # own, then each it names) the row of its note at key 60, which the runtime copies with a
          # step of its own, the recording's rate (1 and where it is in the file, or 0, the rate as
          # two halves and two noughts), and the hz its recording was made at as two halves
          # (IR::Mixing.step's sum). A note's pitch number in the sound log is then minus one less
          # its hz in 16ths (SoundLog#pitch_of).
          HZ_NONE = 0
          HZ_NOISE = 1
          HZ_RECORDED = 2
          HZ_SQUARE = 3

          # The key whose row a note between keys copies.
          HZ_ROW_KEY = 60

          def hz_note_rules(where, kind, part)
            return [HZ_NONE] unless where.takes.include?(:hz)
            return [HZ_NOISE, *noise_rung_rules] if kind == :noise
            return [HZ_SQUARE] if kind == :square

            key_pitch = where.key_events.fetch(HZ_ROW_KEY)[1]
            lists = [nil, *where.instruments].map do |name|
              sample = @sound_log.recording(name || part.instrument)
              rate = sample.settings_from_file&.rate
              note = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(sample.note || :C4)
              [note_sound_row([0, key_pitch, name, nil, nil], part),
               *(rate ? [1, *start_file_number_rules(rate)] : [0, *double_halves(sample.rate), 0, 0]), *double_halves(note)]
            end
            first = note_sounds.size
            where.count.times { note_sounds << ([0] * NOTE_SOUND_NUMBERS) }
            [HZ_RECORDED, *double_halves(mix_clock.rate), first, lists.size, *lists.flatten]
          end

          # Every rung of the noise voice's ladder, in Audio::Sound.noise_rung's order: its hz as two
          # halves, and the fourth number of a note on it.
          def noise_rung_rules
            sound = VBlank::Audio::Sound
            sound::NOISE_DIVIDERS.product(sound::NOISE_HALVINGS).flat_map do |divider, halvings|
              [*double_halves(sound.noise_rung_hz(divider, halvings)), sound.noise_step_ticks(divider, halvings)]
            end
          end

          # An event at +pitch+ that names +side+ (:left, :right or :center) for its speaker.
          def sided_event(pitch, side)
            event = [0, pitch, nil, nil, nil]
            event[Audio::Music::Part::PAN_SLOT] = Audio::Pan::SIDES.fetch(side)
            event
          end

          # The most ticks a record can name: where a note starts, and how long it lasts.
          MOST_TICKS = 2 * 0xFFFF # Original::PackNote keeps each in two bytes

          # The frame each tick falls on, for every tick before the song's end, as an array of the
          # game's: one for each different timing and length among the game's Scores.
          def tick_frames_array(where, total_frames)
            timing = where.timing
            (@tick_frames_arrays ||= {})[[where.tempo, where.ticks_per_beat, total_frames]] ||= begin
              frames = []
              (0..MOST_TICKS).each do |tick|
                frame = timing.at(tick)
                break if frame >= total_frames

                frames << frame
              end
              [drawing_array("tick_frames", "int32_t", frames), frames.size]
            end
          end

          # A call for each song whose length is in the file, and then one for each part that reads
          # its notes from it, which reads that length: the rules begin with where the part's room
          # is in the music table, and how many ticks the array of frames holds.
          # None for a game with no music feature, which declares songs and plays none: it has no
          # player to walk the notes, and no rg_music_fill_notes to make them.
          def build_start_file_note_fills
            return [] unless takes_runtime_feature?(:music)

            lengths = @start_file_length_fills.map do |fill|
              frames, ticks = tick_frames_array(fill.where, fill.longest)
              eval_call("rg_music_fill_song_length", @names.own("music"),
                        drawing_array("start_file_song_length", "int32_t",
                                      [fill.song_at, ticks, fill.longest, *start_file_tick_rules(fill.where.length),
                                       *start_file_tick_rules(fill.where.loop_from)]), frames)
            end
            lengths + @start_file_note_fills.map do |fill|
              frames, ticks = tick_frames_array(fill.where, fill.total_frames)
              eval_call("rg_music_fill_notes", @names.own("music"), @names.own("note_sounds"),
                        drawing_array("start_file_notes", "int32_t", [fill.notes_at, ticks, *fill.room, fill.song_at, *fill.rules]),
                        frames)
            end
          end

          # 1 and where a tick is in the file (#start_file_number_rules), or 0 and nothing there
          # for one the game wrote.
          def start_file_tick_rules(where) = where ? [1, *start_file_number_rules(where)] : [0, 0, 0, 0, 0]

          # What a part's voice sounds like, as two numbers. A square part: how many eighths of
          # its wave are high. A wave part: which waveform. A noise part: how many bits its hiss
          # comes out of, and how long a hit holds each step of volume as it fades. A recorded
          # part: its lane, since each note sets what it sounds like.
          def part_tone(kind, part, lane)
            sound = VBlank::Audio::Sound
            case kind
            when :square then [sound::SQUARE_HIGH_EIGHTHS.fetch(part.duty), 0]
            when :wave then [part_waveform_number(part), 0]
            when :noise then [sound.noise_register_bits(part.metallic), sound.fade_step(part.decay)]
            when :recorded then [lane, 0]
            when :fm then [@sound_log.fm_instrument_number(part.fm), IR::Tunes.first_fm_channel(@program) - IR::Tunes::FM_CHANNEL]
            end
          end

          # A note as the runtime reads it: when it starts, which of the songs' pitches it is (0 is
          # a rest; see SoundLog#pitch_number), its volume, and how many ticks of its voice's
          # clock it lasts — one wave of it on a square voice or the wave voice, one step of the
          # hiss on the noise voice — or, on a recorded part, the row of note_sounds_table it
          # sounds. A recorded note's volume is written as its loudness on the mixer, since it can
          # hold a fraction. Then how it fades or swells, when its part or the note asked for it
          # (IR::Tunes.said_fade): the voice's four bits of it, and HAS_FADE beside them; 0 for a
          # note that leaves it to the voice, and for a rest. With them, in the same number, how it
          # slides its pitch when it or its part asked for it (IR::Tunes.said_slide), how it wobbles
          # (IR::Tunes.said_vibrato), and which speaker it plays from (IR::Tunes.note_side). And
          # after that number, a square note's shapes (IR::Tunes.said_duty; see HAS_DUTY).
          def encoded_note(note, part, kind)
            at, pitch, _, volume = note
            volume ||= part.volume
            heard, last = if kind == :recorded
                            [Tunes.mix_loudness(volume), pitch.zero? ? -1 : note_sound_row(note, part)]
                          elsif kind == :fm
                            [volume, pitch.zero? ? 0 : fm_note_instrument_number(note, part)]
                          else
                            [volume, pitch.zero? ? 0 : note_ticks(kind, pitch)]
                          end
            fade = Tunes.said_fade(part, note) unless pitch.zero?
            slide = Tunes.said_slide(part, note) unless pitch.zero?
            wobble = Tunes.said_vibrato(part, note) unless pitch.zero?
            flags = (fade ? HAS_FADE | fade.bits : 0) | (slide ? HAS_SLIDE | (slide.bits << SLIDE_AT) : 0) |
                    (wobble ? HAS_VIBRATO | (wobble.bits << VIBRATO_AT) : 0)
            side = pitch.zero? ? 0 : Audio::Pan.bits_of(Tunes.note_side(part, note))
            shapes = Tunes.said_duty(part, note) unless pitch.zero?
            [at, @sound_log.pitch_number(pitch), heard, last, Int32.wrap(flags | (side << PAN_AT)),
             fall_bits(note, pitch) | (shapes ? HAS_DUTY | shapes.bits : 0) | (wobble&.carries ? CARRIES_VIBRATO : 0) | (Tunes.glides?(note) ? GLIDES | (note[3].nil? ? GLIDE_KEEPS_LOUDNESS : 0) : 0) |
               (pitch.zero? ? 0 : own_voice_bits(note, kind))]
          end

          # The place in SoundLog#fm_instruments of the instrument an FM note plays: its own, or the part's.
          def fm_note_instrument_number(note, part) = @sound_log.fm_instrument_number(note[2] || part.fm)

          # HAS_FALL and the note's row of note_sounds, for a note that falls (IR::Tunes.said_fall); nought for one that
          # does not. Rows are shared by notes that fall alike.
          def fall_bits(note, pitch)
            fall = Tunes.said_fall(note)
            return 0 if fall.nil? || pitch.zero?

            row = [fall.steps, fall.after, fall.every, (fall.attenuation || -1) + 1, 0, 0, 0, 0]
            at = note_sounds.index(row) || (note_sounds << row).size - 1
            if at >= MOST_FALL_ROWS
              raise NotMadeYet.new("This game's songs have more than #{MOST_FALL_ROWS} rows of notes that fall or play recordings. #{build_name} " \
                                   "does not make that yet. To fix this, give fewer different `fall:` settings.", part: "so many falls")
            end

            HAS_FALL | (at << FALL_AT)
          end

          # A drum hit's own noise bits, or a wave note's own waveform, where the note named them
          # (HAS_NOISE_BITS, HAS_WAVE); nought for a note that plays its part's.
          def own_voice_bits(note, kind)
            if kind == :noise
              own = note[Audio::Music::Part::METALLIC_SLOT]
              own.nil? ? 0 : HAS_NOISE_BITS | (VBlank::Audio::Sound.noise_register_bits(own) << NOISE_BITS_AT)
            elsif kind == :wave && (wave = Tunes.own_wave(note))
              HAS_WAVE | (@sound_log.note_waveform_number(wave) << WAVE_AT)
            else
              0
            end
          end

          # Everything a recorded note is but how loud, the interpreter's way
          # (Reference::Player#play_song_frame and Mixer#start_music_note): the recording — the
          # note's own, else its part's — read at the note's pitch, going back as far as it holds,
          # and shaped by the note's own shape, else its part's, else its recording's. Notes alike
          # share a row.
          #
          # A recording that reads a setting from the start file has a stand-in for it here, so two
          # of its notes at different pitches could come to one row and be two once the file is
          # read: its rows are told apart by their pitch as well, and each is filled from the file
          # (#build_start_file_sound_fills).
          def note_sound_row(note, part)
            _, pitch, instrument, _, envelope = note
            # A glide's step reads the recording its part's note sounds on (IR::Tunes.struck_instrument).
            instrument = Tunes.struck_instrument(part, note) if Tunes.glides?(note)
            sample = @sound_log.recording(instrument || part.instrument)
            info = Assets::Sample.of(sample)
            own_shape = envelope || part.envelope
            shape = own_shape || info.envelope
            shape = nil if shape&.plain?
            row = [@sound_log.recording_number(sample.name), Mixing.step(info, pitch, mix_clock.rate), info.loop_length,
                   shape ? 1 : 0, *(shape ? [shape.attack, shape.decay, shape.sustain, shape.release] : [0, 0, 0, 0])]
            settings = sample.settings_from_file
            kept = settings ? [row, pitch, own_shape.nil?] : row
            at = note_sound_row_numbers[kept]
            return at if at

            note_sound_row_numbers[kept] = note_sounds.size
            note_sounds << row
            if settings
              @start_file_note_rows << StartFileNoteRow.new(row: note_sounds.size - 1, recording: sample.name, pitch: pitch,
                                                            recording_shape: own_shape.nil?)
            end
            note_sounds.size - 1
          end

          def note_sounds = @note_sounds ||= []

          # What tells each row of note_sounds from the others, and the row it is: a note finds its row
          # in one lookup. A game playing every song of an original has thousands of rows, and
          # searching them in turn for each note made building it take minutes. The rows a recording
          # keeps room in (#hz_note_rules) are no note's, so they are not here.
          def note_sound_row_numbers = @note_sound_row_numbers ||= {}

          def note_sounds_table
            # rg_music_fill_notes is handed the table to write a note between keys into.
            sound_table("note_sounds", [note_sounds.size, *note_sounds.flatten],
                        writable: !@start_file_note_rows.empty? || !@start_file_note_fills.empty?)
          end

          def note_ticks(kind, pitch)
            sound = VBlank::Audio::Sound
            case kind
            when :square then sound.square_wave_ticks(pitch)
            when :wave then sound.wave_voice_ticks(pitch)
            when :noise then sound.noise_note_step_ticks(pitch)
            end
          end
        end
      end
    end
  end
end
