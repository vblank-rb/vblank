# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        class Lowering
          # SOUND, lowered for a Super Nintendo: each sound statement the S-DSP register writes its
          # entry of the interpreter's sound log means (DSPWrites), sent one at a time through the
          # sound unit's program (Runtime::Sound's rt_sound_write), and then the entry's number added
          # to the cartridge's own sound log (rt_sound_log), which a run reads back as the
          # interpreter's words (#sound_entries). Mixed into Lowering.
          module Sound
            STATEMENT_KINDS = %i[
              enable_sound beep noise wave stop_wave play_song stop_music hold_music play_from_list
              play_sound_effect play_sample stop_sample
            ].freeze

            # The statements that play a sound of the game's own, as against a song or a sound
            # effect.
            OWN_SOUND_KINDS = %i[beep noise wave stop_wave].freeze

            # The statements that start and free a recording of the game's own.
            RECORDING_KINDS = %i[play_sample stop_sample].freeze

            # The most different plays a game on the sound program can have, a byte naming each's
            # row, and the most recordings, a place keeping one's number and one in a byte.
            MOST_PROGRAM_PLAYS = 256
            MOST_PROGRAM_RECORDINGS = 254

            # The most different sounds of its own a game on the sound program can have: the console
            # names one by a byte, and the sound unit jumps through a table of two bytes each
            # (Runtime::SoundProgram, "The game's own sounds").
            MOST_OWN_SOUNDS = 128

            # The most frames a play's place is counted for on the sound program, a count of two
            # bytes below the one that stands for a recording that holds.
            MOST_PLAY_FRAMES = Runtime::Recordings::NEVER_ENDS - 1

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

            # A recording's step (IR::Mixing.step: samples of it a sample of the DSP's, in 65536ths) as
            # the pitch register (fullsnes: $1000 reads one sample of a recording each of the DSP's).
            RECORDING_STEP_TO_PITCH = (1 << VBlank::Audio::Sound::STEP_SHIFT) / DSPWrites::PITCH_ONE

            # What the plays are to the author, for a cartridge too full for them.
            PLAYS = W65816::Holding.new(what: "the game's recordings", fix: "play fewer different recordings")

            # Whether +program+ makes any sound, or has a song: a program with neither is built
            # without the sound unit. A song carries its player, which calls the sound routines,
            # so a game that declares one and never plays it carries them too.
            def self.sounds?(program)
              program.walk.any? { |node| node.kind == :song || STATEMENT_KINDS.include?(node.kind) }
            end

            # Whether +program+'s songs play from the program on the sound unit (Runtime::SoundProgram),
            # where the console's own games played theirs, rather than from the console's processor
            # (Runtime::Music). That program is built up a kind of sound at a time, so for now a game
            # plays on it only where it covers every sound the game makes; any other game keeps the
            # console's player until the sound unit's covers it too, and the console's is removed.
            #
            # Covered now: songs of at most two square parts (DSPWrites::SQUARE_VOICES), a wave part
            # and a noise part, each note a pitch and nothing more but these: a square note's
            # volume, shapes and fade or swell, a square or wave note's vibrato, the first square
            # part's slide, and a drum hit's fade or swell; a note's pan and a wave or noise note's
            # own volume, at a music volume on a driver's timer only; and on a driver's timer its
            # own rattle or waveform, a song's where the game sets no music volume (#plain_part?).
            # The songs come round at their end, are started with `play_song` at the end of the
            # pass, stopped with `stop_music` and held with `hold_music`. Then switching the sound
            # on; the music volume, `music_volume` and the fades (Runtime::SoundProgram, "The music
            # volume"), which leave a note that changes by itself alone and hold a swelling one
            # under them (CompactSongs, "Fades"); and sound effects of the same plain parts, with
            # their ranks and groups, asked with `play_sound_effect` at the end of the pass, each in
            # one list, as many as the program has room for (EffectPlan#fits?). Not on a board with
            # a Super FX (+chip+), whose copy of the blank's interrupt in work RAM sends no mark.
            #
            # And recorded parts (#plain_recorded_part?) of songs and sound effects, in a game whose
            # recordings nothing else plays, a song's at the music volume where the game sets one, each
            # taking a voice by the interpreter's rule (CompactSongs, "Recorded parts"), by rank where more
            # sound at once than its mixer has places.
            def self.sound_program?(program, chip: false)
              return false if chip

              nodes = program.walk.to_a
              return false unless nodes.any? { |node| %i[play_song play_from_list play_sound_effect].include?(node.kind) }
              return false unless effects_fit?(program)
              return false unless timer_on_program?(program)
              return false unless recorded_parts_played?(program)
              return false unless recordings_played?(program)
              return false unless ends_counted?(program)

              timer = IR::SoundTimeline.of(program, program.described_console).timer?
              effects = IR::Tunes.effects(program)
              nodes.all? do |node|
                case node.kind
                when :enable_sound, :stop_music, :hold_music, :sound_effect_list then true
                when :play_song, :play_sound_effect then (!node.sent_after_rows || rows_sent?(program)) && call_sent?(program, node)
                when :play_from_list then (!node.sent_after_rows || rows_sent?(program)) && call_sent?(program, node) && !list_span(program, node.name).nil?
                when :song then plain_song?(node, levels: SNES::Music.follows_level?(program), timer: timer, effect: effects.include?(node.name))
                when :define_sound, *OWN_SOUND_KINDS then own_sounds_played?(program)
                when *RECORDING_KINDS then true # asked of the program together (#recordings_played?)
                else !STATEMENT_KINDS.include?(node.kind)
                end
              end
            end

            # Whether the sound program plays +program+'s own `play` and `stop` of a recording
            # beside its songs and sound effects (Runtime::SoundProgram, "The game's own
            # recordings"): on a driver's timer, with nothing in the way (#recording_blocks).
            def self.recordings_played?(program)
              return true if program.walk.none? { |node| RECORDING_KINDS.include?(node.kind) }

              IR::SoundTimeline.of(program, program.described_console).timer? && recording_blocks(program).empty?
            end

            # One thing the sound program does not play of a game's `play` and `stop`: +why+ names
            # it, +recording+ the recording it is about, +beside+ the song or effect it is beside,
            # and +count+ how many there are of what is too many.
            RecordingBlock = Data.define(:why, :recording, :beside, :count) do
              def initialize(why:, recording: nil, beside: nil, count: nil) = super
            end

            # Why the sound program cannot play +program+'s own `play` and `stop` of a recording: a
            # RecordingBlock each, none where it can.
            def self.recording_blocks(program)
              nodes = program.walk.to_a
              asked = nodes.select { |node| RECORDING_KINDS.include?(node.kind) }
              return [] if asked.empty?

              plays = nodes.select { |node| node.kind == :play_sample }
              recordings = nodes.select { |node| node.kind == :sample }.to_h { |node| [node.name, node] }
              ways = plays.map { |node| [node.name, node.pitch, node.volume] }.uniq.size
              parted = IR::Tunes.declared_songs(program).select { |song| IR::Tunes.recorded_parts(song).positive? }
              found = parted.map { |song| RecordingBlock.new(why: :recorded_part, recording: asked.filter_map(&:name).first, beside: song.name) }
              found += plays.select(&:loop).map(&:name).uniq.map { |name| RecordingBlock.new(why: :loop, recording: name) }
              shaped = plays.map(&:name).uniq.select { |name| shaped_recording?(recordings[name]) }
              found += shaped.map { |name| RecordingBlock.new(why: :shape, recording: name) }
              found << RecordingBlock.new(why: :recordings, count: recordings.size) if recordings.size > MOST_PROGRAM_RECORDINGS
              found << RecordingBlock.new(why: :plays, count: ways) if ways > MOST_PROGRAM_PLAYS
              found
            end

            # The most plays and stops one wake can hear, and +asked+, the most one pass can ask
            # the sound unit to take, before it is held to what the sound unit takes a pass.
            RecordingsPerWake = Data.define(:plays, :stops, :asked)

            # What a count of a pass's plays and stops looks things up in: the program's routines,
            # by name, and the most items each of its lists is declared to hold.
            Declared = Data.define(:funcs, :capacities)

            # The most plays and stops of a recording one wake on +timer+
            # (Runtime::SoundProgram::TimerClock) can hear of +program+'s, or nil where it has none:
            # the dearest of what one pass can send, a statement in a loop counted as often as
            # #loop_times says, times the passes that can end between two wakes. A ninth play since
            # a stop is not sent, and neither is a stop with no play since the same stop.
            def self.recording_calls_per_wake(program, timer)
              declared = declared_in(program)
              counts = Hash.new(0)
              count_recording_calls(program, counts, declared: declared, times: 1, calling: [])
              return if counts.empty?

              places = Runtime::SoundProgram::MOST_PLACES
              most = Runtime::SoundProgram::PLAY_TURNS_MOST
              plays = [counts[:play_sample], places * (counts[:stop_sample] + 1)].min
              stopped = program.walk.select { |node| node.kind == :stop_sample }.map(&:name).uniq.size
              stops = [counts[:stop_sample], stopped * (plays + 1)].min
              # The stops free places, so which mix of the two is dearest is what the sum says.
              split = (0..[stops, most].min).map { |some| [[counts[:play_sample], places * (some + 1), most - some].min, some] }
              dearest_plays, dearest_stops = split.max_by { |some_plays, some_stops| EffectWakeCost.recordings_heard_cycles(some_plays, some_stops) }
              console = program.described_console
              passes = Rational(console.cycles_a_second * timer.target,
                                console.cycles_a_frame * Console::SNESHardware::SOUND_TIMER_COUNTS_A_SECOND).ceil
              RecordingsPerWake.new(plays: dearest_plays * passes, stops: dearest_stops * passes, asked: plays + stops)
            end

            def self.declared_in(program)
              funcs = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
              lists = program.walk.select { |node| node.kind == :list_new }.group_by(&:name)
              Declared.new(funcs: funcs, capacities: lists.transform_values { |made| made.map(&:capacity).max })
            end

            # Adds to +counts+, by kind, the plays and stops +node+ and what it calls run in one
            # pass, +times+ each. +calling+ names the routines being counted, which are not entered
            # again.
            def self.count_recording_calls(node, counts, declared:, times:, calling:)
              counts[node.kind] += times if RECORDING_KINDS.include?(node.kind)
              return count_dearest_scene(node, counts, declared: declared, times: times, calling: calling) if node.kind == :case

              times = loop_times(node, times, declared: declared, calling: calling) if loop_within_pass?(node)
              count_recording_calls_inside(node, counts, declared: declared, times: times, calling: calling)
            end

            # The same for what +node+ holds and calls, without the node itself.
            def self.count_recording_calls_inside(node, counts, declared:, times:, calling:)
              (node.children + node.operand_nodes).each do |inner|
                count_recording_calls(inner, counts, declared: declared, times: times, calling: calling) unless inner.kind == :func
              end
              IR::Reach.routines_named([node]).each do |name|
                count_recording_routine(name, counts, declared: declared, times: times, calling: calling)
              end
            end

            # How many times the statements of the loop +node+, itself reached +times+ times, are
            # counted: once for each place, or once for each turn a pass can send where the loop
            # stops a recording, since each stop lets eight more plays be sent. A `repeat` of a
            # written number is counted no higher than that number, and a walk of a list no higher
            # than the list holds.
            def self.loop_times(node, times, declared:, calling:)
              body = Hash.new(0)
              count_recording_calls_inside(node, body, declared: declared, times: 1, calling: calling)
              round = body[:stop_sample].positive? ? Runtime::SoundProgram::PLAY_TURNS_MOST : Runtime::SoundProgram::MOST_PLACES
              round = [round, node.count.value].min if node.kind == :repeat && node.count.kind == :int
              list = list_ending_loop(node)
              round = [round, declared.capacities.fetch(list, round)].min if list
              [times * round, Runtime::SoundProgram::PLAY_TURNS_MOST].min
            end

            # The list whose length ends the loop +node+, or nil: a `repeat` of its length, or a
            # walk of it, which stops at its length.
            def self.list_ending_loop(node)
              return unless node.kind == :repeat
              return node.count.name if node.count.kind == :list_len

              stop = node.stop_when
              stop.rhs.name if stop&.kind == :binop && stop.op == :>= && stop.rhs.kind == :list_len &&
                               stop.lhs.kind == :var_ref && stop.lhs.name == node.index
            end

            def self.count_recording_routine(name, counts, declared:, times:, calling:)
              return if calling.include?(name) || !declared.funcs.key?(name)

              declared.funcs[name].children.each { |inner| count_recording_calls(inner, counts, declared: declared, times: times, calling: calling + [name]) }
            end

            # A +case+ runs the clauses of one value in a pass, so it counts as its dearest value.
            def self.count_dearest_scene(node, counts, declared:, times:, calling:)
              values = node.clauses.group_by(&:first).values.map do |clauses|
                Hash.new(0).tap do |one|
                  clauses.each { |_, name| count_recording_routine(name, one, declared: declared, times: times, calling: calling) }
                end
              end
              RECORDING_KINDS.each { |kind| counts[kind] += values.map { |one| one[kind] }.max.to_i }
            end

            # Whether +node+ runs its statements again within one pass.
            def self.loop_within_pass?(node)
              node.kind == :repeat || (node.kind == :loop && node.walk.none? { |inner| inner.kind == :wait_vblank })
            end

            # Whether +declared+ (a sample node, or nil) has a shape: an envelope that is not plain,
            # or the chip's own envelope bytes.
            def self.shaped_recording?(declared)
              return false unless declared

              envelope = Assets::Sample.of(declared).envelope
              !declared.chip_envelope.nil? || !(envelope.nil? || envelope.plain?)
            end

            # Whether the sound program plays +program+'s own sounds, each asked of it at the end of
            # the pass (Runtime::SoundProgram, "The game's own sounds"): on a driver's timer, and no
            # more different ones than it can name. A game that names no timer keeps the console's
            # player for them.
            def self.own_sounds_played?(program)
              IR::SoundTimeline.of(program, program.described_console).timer? && own_sound_count(program) <= MOST_OWN_SOUNDS
            end

            # How many of the ways a sound of the game's own writes a voice
            # (DSPWrites::OWN_SOUND_WRITE_SETS) +program+ uses: the most turns the console sends the
            # sound unit for such sounds in one pass, since it sends the last of each way.
            def self.own_sound_way_count(program)
              ways = program.walk.filter_map do |node|
                next unless OWN_SOUND_KINDS.include?(node.kind)
                next node.kind unless node.kind == :noise

                [:noise, VBlank::Audio::Sound.resolve_noise(node.preset, pitch: node.pitch, decay: node.decay,
                                                                       volume: node.volume, metallic: node.metallic)[:metallic]]
              end
              ways.uniq.size
            end

            # How many different sounds of its own +program+ asks for, two lines asking alike
            # counted once.
            def self.own_sound_count(program)
              program.walk.select { |node| OWN_SOUND_KINDS.include?(node.kind) }.map { |node| [node.kind, node.attrs] }.uniq.size
            end

            # Whether the sound program sends requests at a screen row (`sent_after_rows:`): it wakes on a timer of its
            # own (Runtime::SoundRows). On a driver that keeps the last request too: a row's request reaches the sound unit
            # in a word before the pass's own, so the sound unit's choice of the last of the requests before a wake is
            # the interpreter's, which stamps a row's request inside its pass.
            def self.rows_sent?(program)
              IR::SoundTimeline.of(program, program.described_console).timer?
            end

            # Whether the sound program can send +node+ where the game asks (`now: true`): on
            # the driver's own timer, whose next wake hears it (Runtime::SoundProgram, "A request at
            # its call").
            def self.call_sent?(program, node) = !node.at_call || rows_sent?(program)

            # The number the first song of +program+'s song list +name+ is played by (SongTable#number) and how
            # many the list holds, where its songs are numbered one after another, as `songs` declares them, so
            # a place in the list is a song's number with no table (Runtime::SoundProgram's
            # rt_spc_play_from_list); nil for any other list.
            def self.list_span(program, name)
              numbers = IR::Tunes.declared_songs(program).each_with_index.to_h { |song, index| [song.name, index + 1] }
              list = program.walk.find { |node| node.kind == :song_list && node.name == name } or return
              members = list.songs.map { |member| numbers.fetch(member) }
              [members.first, members.size] if members.each_cons(2).all? { |one, other| other == one + 1 }
            end

            # Whether +program+ picks a song from a list on the sound program, which then carries
            # rt_spc_play_from_list.
            def songs_from_lists? = sound_program? && @program.walk.any? { |node| node.kind == :play_from_list }
            public :songs_from_lists?

            # Whether the sound program counts each of +program+'s songs that plays once to its end
            # (Runtime::SoundProgram, "A song that plays once"): its frames in two bytes, and every song's
            # number below SoundProgram::SONG_ENDING, the mark the program sets on a song at its end.
            def self.ends_counted?(program)
              songs = IR::Tunes.declared_songs(program)
              ending = songs.select { |song| IR::Tunes.plays_once?(song) }
              ending.empty? || (songs.size < Runtime::SoundProgram::SONG_ENDING && ending.all? { |song| song.total_frames <= 0xFFFF })
            end

            # Whether +program+'s recorded parts are ones the sound program plays (#sound_program?): none,
            # or each a #plain_recorded_part? of a song or a sound effect, a song's at the music volume where the
            # game sets one (Runtime::SoundProgram, "Recorded parts"), but for a glide that names a side and no
            # volume (#glides_to_side_without_volume?). One past the voices recordings play on is held in a place and
            # heard by nobody (Runtime::SoundProgram, "Recorded parts").
            def self.recorded_parts_played?(program)
              songs = IR::Tunes.declared_songs(program)
              lanes = songs.map { |song| IR::Tunes.recorded_parts(song) }.max || 0
              return true if lanes.zero?

              recordings = program.walk.select { |node| node.kind == :sample }.to_h { |node| [node.name, node] }
              levels = SNES::Music.follows_level?(program)
              effects = IR::Tunes.effects(program)
              songs.all? do |song|
                recorded = song.voices.select { |part| IR::Tunes.part_kind(part) == :recorded }
                next true if recorded.empty?
                next false if levels && !effects.include?(song.name) && recorded.any? { |part| glides_to_side_without_volume?(part) }

                # A part's events a frame apart at least, and a song of a frame or more: any other has a
                # note that never plays, which a build refuses (Guardrails::Checks::NoteNeverPlays).
                song.total_frames.positive? &&
                  recorded.all? { |part| plain_recorded_part?(part, recordings) && part.events.each_cons(2).all? { |one, other| other.first > one.first } }
              end
            end

            # Whether recorded +part+ has a note that glides and names a side but no volume. Such a glide keeps the
            # loudness its voice sounds at (Reference::Mixer#glide_music_note), which at the music volume is the one
            # a new level last gave it or the note it carries on was struck at, and only the running game knows which;
            # the sound program's lane knows the loudness its part holds, which a glide naming no volume moves to the
            # part's (CompactSongs, "Recorded parts"). So a song with one keeps the console's player in a game that
            # sets the music volume.
            def self.glides_to_side_without_volume?(part)
              part.events.any? { |event| IR::Tunes.glides?(event) && event[3].nil? && !event[VBlank::Audio::Music::Part::PAN_SLOT].nil? }
            end

            # A recorded part of #recorded_parts_played?'s: an instrument of the game's (+recordings+, by name)
            # on every note, its part's or one the note names, flat out or shaped by an envelope, its own or the
            # chip's own bytes (CompactSongs::RecordedEnvelope); each note at its part's volume or its own,
            # fractions and nought among them (CompactSongs.note_silent?), or gliding from the note before; and panned
            # wherever the part or the note says (CompactSongs.lane_pan). A part that glides plays one recording
            # on every note a glide can carry on (#glides_carry_one_recording?).
            def self.plain_recorded_part?(part, recordings)
              return false unless [part.from_file, part.slide, part.fade, part.duties, part.vibrato].all?(&:nil?)
              return false unless recordings[part.instrument]
              return false unless part.events.all? { |event| event[2].nil? || recordings[event[2]] }
              return false unless glides_carry_one_recording?(part)

              part.events.all? do |event|
                said = event.drop(4) # past the note's own instrument and volume
                said[0] = nil # the note's own envelope, and its bytes
                said[VBlank::Audio::Music::Part::CHIP_ENVELOPE_SLOT - 4] = nil
                said[VBlank::Audio::Music::Part::GLIDE_SLOT - 4] = nil
                said[VBlank::Audio::Music::Part::PAN_SLOT - 4] = nil
                said.all? { |given| given.nil? || given == false }
              end
            end

            # Whether every note of recorded +part+ a glide can carry on plays one recording, so a glide's pitch
            # (IR::Mixing.step, of the recording the voice sounds; Reference::Mixer#glide_music_note) is worked out
            # when the game is built, from the recording CompactSongs.struck_instrument names. A glide carries on a
            # note of the time round before, or of its effect's last run, as well as the note before it, so every
            # note the part strikes is held to that one recording; a part with no glide is not.
            def self.glides_carry_one_recording?(part)
              glides = part.events.select { |event| IR::Tunes.glides?(event) }
              return true if glides.empty?

              struck = part.events.reject { |event| event[1].zero? || IR::Tunes.glides?(event) }.map { |event| event[2] || part.instrument }
              (struck + glides.map { |event| CompactSongs.struck_instrument(part, event) }).uniq.size <= 1
            end

            # The song settings the sound unit's program plays as the interpreter does (#sound_program?).
            # A song that plays once goes quiet at its end as the interpreter's does (Runtime::SoundProgram,
            # "A song that plays once"), in a game of fewer songs than that program's mark for an end
            # (#ends_counted?).
            # A song's parts take no notice of +cuts_own_notes+, and an effect's recorded parts play it
            # (Runtime::SoundProgram, "Recorded parts").
            # A score's +tick_rate+ and the timer's own settings (+timer_rate+, +interrupt_rate+, +laid_in_ticks+ and +tick_rates+)
            # are read only on a sound driver's timer, and a game names one only where #timer_on_program? lets it.
            PLAIN_SONG_SETTINGS = %i[name voices total_frames loop_frame low_notes_intended priority group tick_rate cuts_own_notes note_fade_out
                                     plays_once timer_rate interrupt_rate laid_in_ticks tick_rates starts_on_tick tick_count_at_song_start first_wake_at keeps_last_request silent_music_stops_ticks on_tune_tempo effects_at_once keeps_voices].freeze

            # Whether +program+'s sound effects, each in one list, all have room in the sound program
            # (EffectPlan#fits?), and, on the blank clock, every one of them asked in one pass still
            # leaves each wake inside its frame and each key-on within the budget of its blank
            # (EffectWakeCost#fits?). The cost grows with the effects' parts and voices, not their
            # count alone. A game on a driver's timer has no other player to go to, so
            # its cost keeps it nowhere: the build warns instead (SNES#slow_wake_findings).
            def self.effects_fit?(program)
              lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
              names = lists.flat_map(&:effects)
              names.uniq.size == names.size && EffectPlan.new(IR::Tunes.declared_songs(program), lists).fits? &&
                (IR::SoundTimeline.of(program, program.described_console).timer? || EffectWakeCost.passed_over? ||
                 EffectWakeCost.from_program(program).fits?)
            end

            # Whether a game's sound driver is one the program plays: none that names a timer, or one whose
            # timer is a divider of timer 0 (SoundProgram.timer_clock) and whose habits are made so far.
            # On the timer it plays sound effects and songs of one tempo each, of plain parts, and no more
            # yet: no `play_song`, no recorded part, no music volume, none of the driver's habits and no
            # request at a row.
            #
            # A driver that keeps the last request is played on the blank's wakes and the timer's alike. With
            # `effects_start: :on_next_tick` the asks of earlier wakes wait for the tick (beside the last of the wake after, on a
            # driver that keeps the last request), and an ask of an effect in a group is weighed at the wake that hears it. A
            # driver whose tick stops while the music is silent is played where the effects have a tempo of their own to count.
            # Effects on the song's tempo (`effects_tempo: :song`) tick on the song's count, with either of those two habits too:
            # the count steps at the wake's start, so an ask that waits for a tick finds it (Runtime::SoundProgram).
            def self.timer_on_program?(program)
              return true unless IR::SoundTimeline.of(program, program.described_console).timer?

              timer_habits_played?(program)
            end

            # Whether the timer and the driver's habits in +program+ are ones the sound program plays.
            def self.timer_habits_played?(program)
              clock = SNES::Runtime::SoundProgram.timer_clock(program)
              clock &&
                !ticks_past_wakes?(program) &&
                (IR::Tunes.effect_count_at_song_start(program).nil? || clock.counts_effects?) &&
                !(clock.silent_stops && !clock.counts_effects?) &&
                songs_in_one_tempo?(program)
            end

            # Whether a song or sound effect ticks faster than the timer wakes. The sound program
            # walks one tick a wake, and the count it keeps for a song holds less than one.
            def self.ticks_past_wakes?(program) = IR::Tunes.fastest_tick_rate(program) > IR::Tunes.effect_interrupt_rate(program)

            # Whether every song the game plays (not its effects) keeps one tempo, so the song count adds one step
            # while it plays: a song with stretches of tempo would add another from the tick it reaches.
            def self.songs_in_one_tempo?(program)
              rate = IR::Tunes.effect_interrupt_rate(program)
              effects = IR::Tunes.effects(program)
              IR::Tunes.declared_songs(program).all? do |song|
                effects.include?(song.name) || IR::Tunes.song_wake_steps(song, rate).size == 1
              end
            end

            # The parts of each kind a song of #sound_program?'s kind has at most: a voice each.
            PLAIN_SONG_PARTS = { square: DSPWrites::SQUARE_VOICES.size, wave: 1, noise: 1 }.freeze

            # A song of #sound_program?'s kind: square, wave and noise parts, plain notes, nothing
            # set but its frames. A setting left nil or false is one not set. Its recorded parts are
            # #recorded_parts_played?'s to judge. +levels+ for a game that sets the music volume,
            # +timer+ for one whose sound driver names a timer, and +effect+ for a sound effect's
            # song (#plain_part?).
            #
            # A song has as many parts of each kind as the console has voices for, at most: more are refused
            # before a build (Guardrails::Checks::SongTooManyParts), as the interpreter names a third square
            # part by the wave voice's channel (Reference::Player#console_channel). The count is held here
            # for a tree made by hand.
            def self.plain_song?(song, levels: false, timer: false, effect: false)
              set = song.attrs.reject { |_, value| value.nil? || value == false }.keys
              return false unless (set - PLAIN_SONG_SETTINGS).empty?

              kinds = song.voices.map { |part| IR::Tunes.part_kind(part) }
              return false unless kinds.tally.all? { |kind, count| kind == :recorded || count <= PLAIN_SONG_PARTS.fetch(kind, 0) }

              song.voices.zip(kinds).all? { |part, kind| kind == :recorded || plain_part?(part, kind, levels: levels, timer: timer, effect: effect) }
            end

            # A part of #plain_song?'s, of kind +kind+: no chip envelope or file of its own, no
            # slide but a square part's, no fade but one #fade_played?, and each event a plain note
            # or rest: no instrument, envelope or anything after them of its own
            # (Music::Part::FADE_SLOT on) but a fade #fade_played?, a vibrato and a square note's
            # shape and slide, and a pan. A square or wave part's notes can wobble, and a square
            # part's can step their shapes (CompactSongs, "Wobbles"), fade or swell ("Fades") and
            # slide ("Slides"); the noise voice has no pitch to wobble. A note at a volume of nought
            # is logged and holds no voice (CompactSongs.note_unsounding?), and so is a wave
            # note too quiet for the wave voice (volumes nought and one). A game that sets the music
            # volume and names no timer keeps the console's player for a wave part that quiet.
            #
            # A part and its notes can pan, and a note can name a volume of its own: a wave note one
            # the voice can be heard at (CompactSongs, "Sides and volumes of the console's voices").
            # A game that names no timer (+timer+) keeps the console's player for a note's own
            # rattle or waveform, and in one that sets the music volume (+levels+) for a pan and for
            # a wave or noise note's own volume too.
            def self.plain_part?(part, kind, levels: false, timer: false, effect: false)
              return false unless [part.chip_envelope, part.from_file].all?(&:nil?)
              pans_played = !levels || timer
              own_voices = timer && (!levels || effect)
              return false if part.pan && !pans_played
              return false if part.slide && kind != :square
              return false unless part.fade.nil? || fade_played?(part.fade, kind)
              return false if part.duties && kind != :square
              return false if kind == :wave && levels && !timer && VBlank::Audio::Sound.wave_level(part.volume) == :mute
              return false if kind == :noise && part.vibrato

              part.events.all? do |event|
                said = event.drop(VBlank::Audio::Music::Part::FADE_SLOT)
                said[0] = nil if said[0] && fade_played?(said[0], kind)
                said[VBlank::Audio::Music::Part::SLIDE_SLOT - VBlank::Audio::Music::Part::FADE_SLOT] = nil if kind == :square
                said[VBlank::Audio::Music::Part::VIBRATO_SLOT - VBlank::Audio::Music::Part::FADE_SLOT] = nil unless kind == :noise
                said[VBlank::Audio::Music::Part::DUTY_SLOT - VBlank::Audio::Music::Part::FADE_SLOT] = nil if kind == :square
                said[VBlank::Audio::Music::Part::PAN_SLOT - VBlank::Audio::Music::Part::FADE_SLOT] = nil if pans_played
                # A drum hit's own rattle and a wave note's own waveform are its pitch table row's,
                # on a driver's timer. A song's part under a music volume has one loudness table,
                # made of its own rattle or waveform; a sound effect does not follow the music
                # volume.
                said[VBlank::Audio::Music::Part::METALLIC_SLOT - VBlank::Audio::Music::Part::FADE_SLOT] = nil if kind == :noise && own_voices
                said[VBlank::Audio::Music::Part::WAVE_SLOT - VBlank::Audio::Music::Part::FADE_SLOT] = nil if kind == :wave && own_voices
                said.compact.empty? && event[2].nil? && event[4].nil? &&
                  (event[3].nil? || own_volume_played?(kind, event, levels: levels, timer: timer))
              end
            end

            # Whether the sound program plays the volume note +event+ of a part of kind +kind+ names
            # of its own (#plain_part?): a square note's, or a wave or noise note's, in a game that
            # sets the music volume (+levels+) on a driver's timer only (+timer+). A rest there
            # names none.
            def self.own_volume_played?(kind, event, levels:, timer:)
              return true if kind == :square
              return false if event[1].zero?

              !levels || timer
            end

            # Whether the sound program plays +fade+ (an Audio::NoteFade) on a part of kind +kind+: a
            # square note's fade or swell and a drum hit's, in its envelope (CompactSongs, "Fades").
            # The wave voice plays its notes at a fixed gain.
            def self.fade_played?(_fade, kind) = %i[square noise].include?(kind)

            # Whether +program+ plays songs, and so carries their player (Runtime::Music).
            def self.songs?(program) = program.walk.any? { |node| %i[song play_song stop_music hold_music play_from_list play_sound_effect].include?(node.kind) }

            # Whether +program+ holds its music, so its player looks (Runtime::Music::TUNE_HELD).
            def self.holds_music?(program) = program.walk.any? { |node| node.kind == :hold_music }

            # Whether +program+ plays or stops recordings — of its own, or as a song's part — and so
            # carries their count (Runtime::Recordings).
            def self.samples?(program)
              program.walk.any? { |node| RECORDING_KINDS.include?(node.kind) } ||
                program.walk.any? { |node| node.kind == :song && node.voices.any? { |part| IR::Tunes.part_kind(part) == :recorded } }
            end

            # Whether +program+ has a recording shaped by the sound chip's own envelope bytes
            # (Audio::SNESEnvelope), whose voice is then told them (Runtime::Recordings::CHIP_ENVELOPES):
            # a recording declared with them, or a song's part or note given them.
            def self.chip_envelopes?(program)
              program.walk.any? do |node|
                next node.chip_envelope if node.kind == :sample
                next false unless node.kind == :song

                node.voices.any? do |part|
                  part.chip_envelope || part.events.any? { |event| event[VBlank::Audio::Music::Part::CHIP_ENVELOPE_SLOT] }
                end
              end
            end

            # Every entry of the sound log the cartridge can write, by the number it writes.
            def sound_entries = @sound_entries.dup

            # The game's recordings as the sound unit keeps them (Samples.recording, or Samples.brr_as_given
            # for one in the chip's own format), each once for every way it is played — through to its
            # end, or round from where it holds — in the order their source numbers follow the waves'.
            #
            # In a game that loads each scene's recordings, those every scene can play come first, and
            # then each scene's own, scene by scene (#scene_recording_loads), so the source numbers of
            # the recordings scenes load are the highest (Runtime::Sound, "Each scene's recordings").
            def sound_recordings
              recordings_in_source_order.map do |kept, back|
                kept.is_a?(VBlank::Audio::SNESRecording) ? Samples.brr_as_given(kept, back) : Samples.recording(kept, back)
              end
            end

            # Some recordings are played by one scene alone (#scene_of_recording), so a game whose
            # recordings do not all fit the sound unit's memory at once can be built loading them by
            # scene (SNES#build).
            def recordings_of_one_scene? = @recordings.any? { |kept, _| scene_of_recording(kept) }

            # For a game built loading each scene's recordings, a Runtime::Sound::SceneLoad for each
            # scene that has recordings of its own (#own_recordings?, which the scene's arrival was
            # lowered by), in the order #sound_recordings lists them; nil for any other game.
            def scene_recording_loads
              return nil unless @scene_recordings

              loads = recording_turns.keys.select { |scene| own_recordings?(scene) }.map do |scene|
                count = @recordings.count { |kept, _| scene_of_recording(kept) == scene }
                raise ArgumentError, "the scene #{scene.inspect} plays recordings of its own and none was lowered" if count.zero?

                Runtime::Sound::SceneLoad.new(scene: scene, label: turn_recordings_label(scene), count: count)
              end
              loads unless loads.empty?
            end

            # What a scene change costs, given once a build for each scene whose own recordings take
            # more than a frame to send (Runtime::Sound::BYTES_A_FRAME): the pass that scene takes
            # over on waits for them, and nothing else shows it.
            def scene_recording_findings
              loads = scene_recording_loads or return []
              own = sound_recordings.last(loads.sum(&:count))
              loads.filter_map do |load|
                bytes = own.shift(load.count).sum { |kept, _| kept.size }
                frames = bytes.ceildiv(Runtime::Sound::BYTES_A_FRAME)
                next if frames <= 1

                scene = Runtime::Sound.turn_name(load.scene)
                Guardrails::Finding.new(
                  check: :snes_scene_recordings_load, severity: :warning, node: @funcs.fetch(load.scene, :program),
                  message: "The #{scene} sends #{bytes} bytes of its own recordings to the Super Nintendo's " \
                           "sound memory when it starts. The game stops for about #{frames} frames while they go. " \
                           "To make this shorter, use shorter recordings in the #{scene}, or record them at " \
                           "a lower rate."
                )
              end
            end

            # The table of the recordings the scene the game opens on loads, sent at power-on; nil
            # where it has none, or the game does not load them by scene.
            def opening_scene_recordings_label
              scene = opening_scene
              turn_recordings_label(scene) if @scene_recordings && recording_turns.key?(scene) && own_recordings?(scene)
            end

            # The recordings' names, by the number a place playing one keeps (Runtime::Recordings).
            def recording_names = @samples.keys

            # The table of the game's plays, one row each (Runtime::Recordings), labelled "recording_plays";
            # and after it, in a game with a recording shaped by the chip's own envelope bytes, those
            # bytes a row each, labelled "recording_chip_envelopes"; and in a game with a recorded note
            # off the middle of the speakers, each play's two sides, a word a row, labelled
            # "recording_sides" (Runtime::Recordings::SIDES).
            def recordings_section
              asm = W65816.new("recording plays", holds: PLAYS)
              asm.label("recording_plays")
              moved = source_places_moved
              @plays.each { |row, _| asm.data_words(row_in_source_order(row, moved)) }
              asm.data_words(0) if @plays.empty? # a label has to be somewhere
              if Sound.chip_envelopes?(@program)
                asm.label("recording_chip_envelopes")
                @chip_envelopes.each { |row| asm.data_bytes(row) }
              end
              if IR::Tunes.recorded_pans?(@program)
                asm.label("recording_sides")
                @plays.each { |_, sides| asm.data_words(sides) }
              end
              asm.section
            end

            # The wave voice's waveforms this game plays, each at the loudness it plays it, in the
            # order they are recorded beside the sound program (Samples::FIRST_WAVE on).
            def sound_waves = @sound_waves.dup

            # The game's songs as the sound unit's own program reads them (CompactSongs), for a game whose
            # songs play there (Sound.sound_program?); nil for any other. Worked out once: a recorded
            # part's notes keep their recordings for the sound unit as they are worked out
            # (#program_recorded_sound), so it is asked before #sound_recordings is.
            def compact_songs
              return unless sound_program?

              @compact_songs ||= CompactSongs.of(@program, waves: @sound_waves, own_sounds: own_sounds, plays: (@program_plays if recordings?),
                                                           recorded: ->(part, event, fade_out) { program_recorded_sound(part, event, fade_out) })
            end

            # Whether the game plays or stops a recording of its own.
            def recordings? = @program.walk.any? { |node| RECORDING_KINDS.include?(node.kind) }

            # The sound log's entry for each different sound of its own the game asks for, numbered
            # as the console names them to the sound program (Runtime::SoundProgram, "The game's own
            # sounds").
            def own_sounds
              @own_sounds ||= @program.walk.select { |node| OWN_SOUND_KINDS.include?(node.kind) }.map { |node| own_sound_entry(node) }.uniq
            end

            # How each of #own_sounds writes its voice, by its number.
            def own_sound_write_sets = sound_program? ? own_sounds.map { |entry| DSPWrites.own_sound_write_set(entry) } : []
            public :own_sound_write_sets

            # A recorded part's note or rest as the sound program plays it (CompactSongs, "Recorded
            # parts"), as Reference::Player#play_recorded_note and Reference::Mixer#start_music_note
            # play it: the recording the note names, or its part's, read at its pitch from its start,
            # back to where it holds from at its end; the voice's volume registers at its written
            # volume as a mixer voice's loudness; and the frames it sounds before its recording runs
            # out (Runtime::Recordings.frames_left). A rest keeps the part's level. A note at a loudness
            # of nought (CompactSongs.note_silent?) keeps its row, which the log names, and sets no level.
            def program_recorded_sound(part, event, fade_out)
              frequency = event[1]
              loudness = IR::Tunes.mix_loudness(event[3] || part.volume)
              level = (loudness * DSPWrites::VOICE_VOLUME_LOUDEST / IR::Tunes::MIX_FULL.to_f).round
              return CompactSongs::EventSound.new(pitch: nil, source: nil, level: level) unless frequency.positive?

              name = CompactSongs.struck_instrument(part, event)
              declared = declared_sample(name)
              info = Assets::Sample.of(declared)
              clock = Console::SUPER_NINTENDO.sample_clock(declared.rate)
              back = info.loop_length
              step = IR::Mixing.step(info, frequency, clock.rate)
              prefix = CompactSongs.lane_prefix(part, event)
              # Heard as a rest: never read, so any pitch will do, and no volume or side to set. Its row is only
              # logged, by its frequency, and its pitch kept to what the register holds.
              silent = prefix == CompactSongs::SILENT
              refuse_unreadable_play!(name, step, back) unless silent
              envelope = CompactSongs::RecordedEnvelope.of(part, event, info, declared, fade_out)
              pitch = [step / RECORDING_STEP_TO_PITCH, 1].max
              CompactSongs::EventSound.new(pitch: silent ? [pitch, DSPWrites::PITCH_TOP].min : pitch, source: source_of_recording(declared, back),
                                           level: (level unless silent || (prefix && event[3].nil?)), frequency: frequency,
                                           recording: @samples.keys.index(name) + 1, prefix: prefix,
                                           pan: (CompactSongs.lane_pan(part, event) unless silent), envelope_kept: envelope,
                                           frames: envelope&.walk ? CompactSongs::WALKED : Sound.recorded_frames(info, step, clock))
            end

            # The frames a note reading a recording of +info+ by +step+ on +clock+ sounds before it runs
            # out (Runtime::Recordings.frames_left), as the interpreter's mix reads it.
            def self.recorded_frames(info, step, clock) = Runtime::Recordings.frames_left(info.length, info.loop_length, step * clock.samples_a_frame)

            # What the DSP writes for this game's sound-log entries are worked out with.
            def sound_voicing = DSPWrites::Voicing.new(waves: @sound_waves, parts: @music.parts, effects: @music.effect_names)

            # What a reader needs to tell which voices the sound effects hold as the game runs: in
            # the sound unit's own memory on the sound program, in work RAM on the console's player.
            def sound_effect_voicing
              if sound_program?
                return Runtime::SoundProgram::HeldVoices.new(recording_voices: SNES::Music.recording_voices(@program),
                                                             first_effect_lane: compact_songs.most_lanes)
              end

              Runtime::Effects::HeldVoices.new(effect_ranks: @music.effect_rank_places,
                                               recording_voices: SNES::Music.recording_voices(@program))
            end

            # The sections of the game's songs (SNES::Music), each note's sound-log entries numbered
            # among the rest, over as many banks as they need (SongBanks::Laid).
            def songs_laid_out
              SongBanks.lay_out(@music) do |notes_apart|
                @music.words(sound_voicing, recordings: self, notes_apart: notes_apart) do |entry|
                  sound_entry_number(entry)
                end
              end
            end

            # Whether a song has a part that plays a recording, whose notes are played in the places
            # Runtime::Recordings keeps.
            def recorded_parts? = @music.recorded_parts?

            # The row a note of a recorded part plays (Reference::Mixer#start_music_note): recording +name+
            # read at +frequency+, from its start, back to where it holds from at its end (or played
            # once, for one that does not hold), at its written +volume+ as a mixer voice's loudness,
            # shaped by +envelope+ (the note's or its part's), or by the recording's own when it has none:
            # and then by the chip's own envelope bytes, when the recording was given them. Where the
            # note's or its part's envelope was given as the chip's bytes, +chip_envelope+ is those
            # (an Audio::SNESEnvelope, +envelope+ then the nearest shape) and the voice is told them.
            # Nothing is logged as it comes round. Its number in "recording_plays". A note of a part
            # that glides +walks+ its samples, which every frame pays for while it sounds, since its
            # end cannot be counted ahead; every other note counts its frames. +pan+ is where the note
            # sits between the speakers (an Audio::Pan, nil for the middle; Runtime::Recordings::SIDES).
            #
            # A glide that names no volume (+keeps_loudness+) or no side (+keeps_side+) of its own keeps the
            # note's: its row holds Runtime::Recordings::KEPT there, which the glide leaves as it was.
            #
            # +fade_out+ (Audio::Score's +note_fade_out+) ends a note with the chip's own bytes by a fall of
            # GAIN's (Runtime::Recordings, "fading out").
            def recorded_note_row(name, frequency, volume, envelope = nil, walks: false, chip_envelope: nil, pan: nil,
                                  keeps_loudness: false, keeps_side: false, fade_out: nil)
              declared = declared_sample(name)
              info = Assets::Sample.of(declared)
              clock = Console::SUPER_NINTENDO.sample_clock(declared.rate)
              back = info.loop_length
              step = IR::Mixing.step(info, frequency, clock.rate)
              refuse_unreadable_play!(name, step, back)
              source = source_of_recording(declared, back)
              row = Runtime::Recordings.row(
                source: source,
                pitch: [step / RECORDING_STEP_TO_PITCH, 1].max,
                volume: keeps_loudness ? Runtime::Recordings::KEPT : (IR::Tunes.mix_loudness(volume) * DSPWrites::VOICE_VOLUME_LOUDEST / IR::Tunes::MIX_FULL.to_f).round,
                length: info.length, back: back, advance: step * clock.samples_a_frame,
                logged: Runtime::Recordings::NOT_LOGGED, name: @samples.keys.index(name), shape: shape_of(envelope || info.envelope),
                walks: walks, chip_envelope: chip_envelope_number(envelope ? chip_envelope : declared.chip_envelope, fade_out)
              )
              play_number(row, pan, keeps_side: keeps_side)
            end

            def declared_sample(name)
              @samples.fetch(name) { raise LoweringError, "the instrument #{name.inspect} is not declared" }
            end

            private

            def prepare_sound
              @sound_entries = []
              @defined_sounds = @program.walk.select { |node| node.kind == :define_sound }.to_h { |node| [node.name, node.effect] }
              @music = SNES::Music.new(@program)
              verb_waves = @program.walk.select { |node| node.kind == :wave }.map { |node| wave_params(node) }
              @sound_waves = (verb_waves + @music.waves).map { |params| DSPWrites.wave_steps(params) }.uniq
              @samples = @program.walk.select { |node| node.kind == :sample }.to_h { |node| [node.name, node] }
              @recordings = [] # [samples, read-back] for each recording the sound unit keeps (#source_of_recording)
              @plays = []      # each play's row of "recording_plays", and its word of "recording_sides"
              @program_plays = [] # on the sound program, each play's row (Runtime::SoundProgram::PlaysAt)
              @chip_envelopes = [Runtime::Recordings::NO_CHIP_ENVELOPE] # each row of "recording_chip_envelopes"
            end

            # The one scene that plays the samples +kept+ (a recording's samples, or its bytes in the
            # chip's format), or nil where something else can play them too. A recording is a scene's
            # own when every name it is declared under is played only from that scene's routine and
            # what it calls, and from nowhere else: not from the game loop or a routine it calls
            # outside the scenes, not from a timer's tick or a bend, and not from any song, which can
            # go on playing from one scene into the next. A scene that calls another scene's routine
            # reaches its recordings too, so those are kept by neither.
            def scene_of_recording(kept)
              (@scene_of_recording ||= {}.compare_by_identity).fetch(kept) do
                @scene_of_recording[kept] = only_scene_playing(kept)
              end
            end

            # #scene_of_recording, worked out: the scenes playing each name declared with +kept+, which
            # must all be the same one scene.
            def only_scene_playing(kept)
              names = @samples.values.select { |node| (node.chip_recording || node.bytes) == kept }.map(&:name)
              scenes = names.map { |name| scenes_playing_samples.fetch(name, []) }.uniq
              scenes.first.first if scenes.one? && scenes.first.one? && !scenes.first.first.nil?
            end

            # Each sample's name, beside the scenes that can play it, nil standing for anything outside
            # one: worked out once.
            #
            # A mode taking turns (#modes_taking_turns) is reached only through the call that picks it,
            # which brings its recordings in, so a walk from anywhere stops there.
            def scenes_playing_samples
              @scenes_playing_samples ||= begin
                playing = Hash.new { |hash, name| hash[name] = [] }
                turns = recording_turns.keys
                modes = turns - @scenes.keys
                (@scenes.keys | turns).each do |scene|
                  next unless @funcs.key?(scene)

                  owner = (scene if turns.include?(scene))
                  samples_played_from([@funcs.fetch(scene)], past: modes).each { |name| playing[name] |= [owner] }
                end
                elsewhere = [@program, *@tick_handlers.values, *@program.walk.select { |node| node.kind == :scroll_rows }]
                samples_played_from(elsewhere, past: @scenes.keys | turns).each { |name| playing[name] |= [nil] }
                song_instrument_names.each { |name| playing[name] |= [nil] }
                playing
              end
            end

            # The scenes that take turns: those one variable picks, never two up at once. A game can
            # pick scenes by more than one variable, and a scene another variable picks can be up
            # beside one of these, so only the variable picking the most scenes has its scenes keep
            # recordings of their own, less any scene another variable picks too; every other scene's
            # recordings stay in the sound unit throughout. A scene's routine called by name (`call`, or
            # a call picking from a list) runs without taking over, so its recordings would never be
            # sent: such a scene keeps none of its own either.
            def scenes_taking_turns
              picked = Hash.new { |hash, var| hash[var] = [] }
              called = []
              @program.walk.each do |node|
                case node.kind
                when :case then picked[node.var] |= node.clauses.map(&:last)
                when :call then called << node.target
                when :call_one_of then called.concat(node.targets)
                end
              end
              return [] if picked.empty?

              var, scenes = picked.max_by { |_, named| named.size }
              scenes - picked.reject { |other, _| other == var }.values.flatten - called
            end

            # The routines that keep recordings of their own, each by the number that says which one's
            # are in the sound unit: the scenes taking turns, by their numbers; or in a game with none,
            # the modes taking turns (#modes_taking_turns), by their places in the call's list.
            def recording_turns
              @recording_turns ||= begin
                scenes = scenes_taking_turns
                scenes.empty? ? modes_taking_turns : @scenes.select { |scene, _| scenes.include?(scene) }
              end
            end

            # A call that picks one of +routines+ by the number +variable+ holds (#mode_call_of).
            ModeCall = Data.define(:variable, :routines)
            # What the note of whose recordings are in the sound unit holds while none are: no
            # routine's number.
            NO_TURN_RECORDINGS = -1

            # The modes that take turns: the routines a call through a variable picks from (`call mode`,
            # or a list picked by a variable's number), which runs one of them at a time, as a scene
            # runs. Where the game has several such calls, those naming the same variable and the same
            # routines are one mode call, and the one with the most routines keeps recordings of its
            # own. A routine run any other way (called by name, by another such call, or as a scene)
            # could run without its recordings brought in, so it keeps none. A pick by a value read
            # afresh each time (a script's step, from a list) is not a mode call: it can call a
            # different routine every time.
            def modes_taking_turns
              chosen = mode_call_chosen or return {}
              others = Reach.routines_named(@reachable.reject { |node| mode_call_of(node) == chosen })
              routines = chosen.routines
              routines.each_with_index.to_h.select do |routine, _|
                @funcs.key?(routine) && routines.count(routine) == 1 && !others.include?(routine)
              end
            end

            # The mode call a run can reach whose routines keep recordings of their own, or nil.
            def mode_call_chosen
              @mode_call_chosen ||= @reachable.filter_map { |node| mode_call_of(node) }.uniq.max_by { |call| call.routines.size }
            end

            # +node+ as a ModeCall, when it is a call picking a routine by a variable; nil for any other.
            def mode_call_of(node)
              ModeCall.new(variable: node.which.name, routines: node.targets) if node.kind == :call_one_of && node.which.kind == :var_ref
            end

            # The samples played by the statements under +roots+ and the routines they call, however
            # deep, not following a call into a routine named in +past+.
            def samples_played_from(roots, past: [])
              statements = Reach.statements_from(*roots)
              waiting = Reach.routines_named(statements) - past
              reached = []
              until waiting.empty?
                name = waiting.shift
                next if reached.include?(name) || !@funcs.key?(name)

                reached << name
                under = Reach.statements_under(@funcs.fetch(name))
                statements.concat(under)
                waiting.concat(Reach.routines_named(under) - past)
              end
              statements.select { |node| node.kind == :play_sample }.map(&:name).uniq
            end

            # Every name a song's parts or notes play as an instrument.
            def song_instrument_names
              @program.walk.select { |node| node.kind == :song }.flat_map do |song|
                song.voices.flat_map { |part| [part.instrument, *part.events.map { |event| event[2] }] }
              end.compact.uniq
            end

            # Whether +scene+ plays recordings of its own, from the program alone: a scene's arrival can
            # be lowered before the routines that play them.
            def own_recordings?(scene)
              scenes_playing_samples.any? do |name, scenes|
                node = @samples[name]
                node && scenes == [scene] && scene_of_recording(node.chip_recording || node.bytes) == scene
              end
            end

            def turn_recordings_label(routine) = "turn recordings of #{routine}"

            # #sound_recordings' order of the game's recordings: as they were first played, or in a game
            # that loads them by scene, those every scene can play and then each scene's own.
            def recordings_in_source_order
              return @recordings unless @scene_recordings

              always = @recordings.reject { |kept, _| scene_of_recording(kept) }
              always + recording_turns.keys.flat_map { |scene| @recordings.select { |kept, _| scene_of_recording(kept) == scene } }
            end

            # A row of "recording_plays" with its source number in #sound_recordings' order. +moved+ is
            # each recording's place in that order, by its place in the order first played
            # (#source_places_moved).
            def row_in_source_order(row, moved)
              return row unless moved

              first = Samples::FIRST_WAVE + @sound_waves.size
              at = Runtime::Recordings::SOURCE / 2
              row.dup.tap { |words| words[at] = first + moved.fetch(row[at] - first) }
            end

            # Where each recording moved to in #sound_recordings' order, by its place in the order first
            # played; nil where nothing moved. Each recording is kept once (#source_of_recording), so its
            # place in either order is its own.
            def source_places_moved
              return nil unless @scene_recordings

              recordings_in_source_order.each_with_index.to_h { |kept, place| [@recordings.index(kept), place] }
            end

            # A scene taking over brings its own recordings into the sound unit, unless they are the
            # ones there (Runtime::Sound's rt_sound_load_scene). A scene with none leaves the last
            # scene's where they are.
            def emit_scene_recordings(scene)
              return unless @turn_recordings_up && own_recordings?(scene)

              emit_turn_recordings(scene)
            end

            # A mode call (#modes_taking_turns) brings in the recordings of the mode it is about to
            # call, as a scene taking over does, before the call: a mode with none leaves the last
            # one's where they are. The variable is read again for each mode with recordings of its
            # own, which changes nothing, since reading it does nothing else.
            def emit_mode_recordings(node)
              call = mode_call_of(node)
              return unless @turn_recordings_up && call && call == mode_call_chosen

              recording_turns.each do |mode, number|
                emit_turn_recordings(mode, Build.binop(:==, node.which, Build.int(number))) if own_recordings?(mode)
              end
            end

            # The recordings of +routine+ sent, where +picked+ holds when given, unless they are the
            # ones there.
            def emit_turn_recordings(routine, picked = nil)
              number = Build.int(recording_turns.fetch(routine))
              same = fresh("turn_recordings_up")
              elsewhere = Build.binop(:!=, Build.var_ref(@turn_recordings_up), number)
              jump_unless(picked ? Build.binop(:and, picked, elsewhere) : elsewhere, same)
              statement(Build.set(@turn_recordings_up, number))
              runtime_call("rt_sound_load_scene", [LongAddress.new(turn_recordings_label(routine))])
              @asm.label(same)
            end

            # Which routine's own recordings are in the sound unit, in a game that loads them by scene
            # or mode: from power-on, the scene the game opens on (Runtime#emit_start); in a game whose
            # modes take turns, none (NO_TURN_RECORDINGS) until a mode call brings one in.
            def keep_turn_recordings_up
              return unless @scene_recordings && !recording_turns.empty?

              scene = opening_scene
              modes = !(recording_turns.keys - @scenes.keys).empty?
              start = scene && !modes ? @scenes.fetch(scene) : NO_TURN_RECORDINGS
              @turn_recordings_up = keep_local(:turn_recordings_up, start: start)
            end

            # The source number a play of the recording +declared+ READS, going +back+ at its end: the
            # next one the first time those samples are played that way.
            #
            # What the sound unit keeps of a recording is its samples and where it reads back to, and
            # nothing else: the rate it was recorded at and the note it plays are the voice's pitch
            # register, and its shape the voice's envelope registers, both written for each note
            # (Runtime::Recordings' row). So recordings declared under several names with the same
            # samples, as one instrument's recording played with several envelopes is, are kept
            # once, and every one of them reads the same source. Which recording a place holds is
            # still each one's own name (the row's name).
            #
            # A recording the game gave in the chip's own format (an Audio::SNESRecording) is kept as
            # those bytes (Samples.brr_as_given), however its samples compare with another's.
            def source_of_recording(declared, back)
              kept = [declared.chip_recording || declared.bytes, back]
              @recordings << kept unless @recordings.include?(kept)
              Samples::FIRST_WAVE + @sound_waves.size + @recordings.index(kept)
            end

            # The row of "recording_chip_envelopes" that holds +envelope+ (an Audio::SNESEnvelope's
            # three bytes, a recording's or a note's), the next row the first time; nought for nil.
            def chip_envelope_number(envelope, fade_out = nil)
              return 0 unless envelope

              row = Runtime::Recordings.chip_envelope_row(envelope, fade_out)
              @chip_envelopes << row unless @chip_envelopes.include?(row)
              @chip_envelopes.index(row)
            end

            # Reference#exec_play_sample (Reference::Mixer#start): a row of the table for the play —
            # the voice's source, pitch and volume, and the count the interpreter's mix keeps for it —
            # and the runtime handed its number.
            def emit_play_sample(node)
              declared = @samples.fetch(node.name) { raise LoweringError, "the sample #{node.name.inspect} is not declared" }
              info = Assets::Sample.of(declared)
              clock = Console::SUPER_NINTENDO.sample_clock(declared.rate)
              frequency = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(node.pitch || info.note || :C4)
              back = node.loop ? (info.loop_length.positive? ? info.loop_length : info.length) : 0
              step = IR::Mixing.step(info, frequency, clock.rate)
              refuse_unreadable_play!(node.name, step, back)
              source = source_of_recording(declared, back)
              loudness = VBlank::Audio::Sound::MIX_LEVELS.fetch(node.volume, VBlank::Audio::Sound::MIX_LEVELS[:full])
              volume = (loudness * DSPWrites::VOICE_VOLUME_LOUDEST / VBlank::Audio::Sound::MIX_LEVELS[:full].to_f).round
              if sound_program?
                frames = Runtime::Recordings.frames_left(info.length, back, step * clock.samples_a_frame)
                return emit_play_on_program([[step / RECORDING_STEP_TO_PITCH, 1].max, source, volume, [frames, MOST_PLAY_FRAMES].min,
                                             @samples.keys.index(node.name) + 1], sound_entry_number([:sample, node.name]))
              end

              row = Runtime::Recordings.row(
                source: source,
                pitch: [step / RECORDING_STEP_TO_PITCH, 1].max,
                volume: (loudness * DSPWrites::VOICE_VOLUME_LOUDEST / VBlank::Audio::Sound::MIX_LEVELS[:full].to_f).round,
                length: info.length, back: back, advance: step * clock.samples_a_frame,
                logged: sound_entry_number([:sample, node.name]), name: @samples.keys.index(node.name),
                shape: shape_of(info.envelope), chip_envelope: chip_envelope_number(declared.chip_envelope)
              )
              runtime_call("rt_recordings_play", [Build.int(play_number(row, nil))])
            end

            # A play on the sound program: its row (Runtime::SoundProgram::PlaysAt) and its sound
            # log entry's number handed to the console's side.
            def emit_play_on_program(row, entry)
              @program_plays << row unless @program_plays.include?(row)
              runtime_call("rt_spc_play_recording", [Build.int(@program_plays.index(row)), Build.int(entry)])
            end

            # The number in "recording_plays" of a play of +row+ heard where +pan+ (an Audio::Pan, nil
            # for the middle) puts it: the next the first time the two are played together.
            def play_number(row, pan, keeps_side: false)
              play = [row, keeps_side ? Runtime::Recordings::KEPT : VBlank::Audio::Pan.shares_word(pan)]
              @plays << play unless @plays.include?(play)
              @plays.index(play)
            end

            # Reference#exec_stop_sample (Reference::Mixer#stop): the recording's places freed, or every place.
            def emit_stop_sample(node)
              name = node.name ? @samples.keys.index(node.name) : Runtime::Recordings::ALL
              entry = Build.int(sound_entry_number([:stop_sample]))
              return runtime_call("rt_recordings_stop", [Build.int(name), entry]) unless sound_program?

              runtime_call("rt_spc_stop_recording", [Build.int(node.name ? name + 1 : 0), entry])
            end

            # The loudness shape a play climbs and falls by (Reference::Mixer#recording_fields): the
            # envelope it was given, unless that envelope is plain and sounds flat out like none.
            def shape_of(envelope) = (envelope unless envelope.nil? || envelope.plain?)

            # A play the sound unit cannot keep with the interpreter's count: one read more than four
            # times as fast as the DSP plays (fullsnes: the pitch register reads at most $3FFF), and
            # one so fast that a single sample of the mix goes past the whole part a recording holds
            # (the interpreter logs that once, where the cartridge's count would log each time round).
            def refuse_unreadable_play!(name, step, back)
              if step / RECORDING_STEP_TO_PITCH > DSPWrites::PITCH_TOP
                raise LoweringError, "The sample #{name.inspect} plays more than four times faster than its recording. A " \
                                     "Super Nintendo cannot read a recording that fast. To fix this, play it at a " \
                                     "lower note."
              end
              return unless back.positive? && step > (back << VBlank::Audio::Sound::STEP_SHIFT)

              raise LoweringError, "The sample #{name.inspect} plays so fast that one step goes past the whole part it " \
                                   "holds. To fix this, hold it from an earlier point, or play it at a lower note."
            end

            # Reference#exec_play_song: the tune named, from the next frame or from here.
            def emit_play_song(node)
              tune = Build.int(@music.number(node.name))
              return runtime_call("rt_spc_play_at_row", [tune, row_line(node)]) if sound_program? && node.sent_after_rows
              return emit_program_request("rt_spc_play", [tune], node) if sound_program?
              return runtime_call("rt_music_play_at_row", [tune, row_share(node)]) if node.sent_after_rows

              routine = node.at_call ? "rt_music_play_now" : "rt_music_play"
              runtime_call(routine, [tune])
            end

            # The row a request sent at a screen row (`sent_after_rows:`) is sent at on the sound program: its whole
            # lines, the timed interrupt coming at the start of a line (Runtime::SoundRows).
            def row_line(node) = Build.int(node.sent_after_rows.floor)

            # How far into the frame a request sent at a screen row (`sent_after_rows:`) is, in 65536ths
            # of a wake of the sound driver, worked out here (IR::Tunes.request_row_share; Runtime::DriverWakes).
            def row_share(node) = Build.int(IR::Tunes.request_row_share(@program, node.sent_after_rows))

            def emit_stop_music(_node) = runtime_call(sound_program? ? "rt_spc_stop" : "rt_music_stop", [])

            # Whether this game's songs play on the sound unit (Sound.sound_program?). Public for SNES#build,
            # which builds a game whose songs do not fit there again on the console's own player.
            def sound_program?
              @sound_program = !@console_player && Sound.sound_program?(@program, chip: @chip) if @sound_program.nil?
              @sound_program
            end
            public :sound_program?

            # Whether the game's sound driver names a timer, which only the sound program follows.
            # Public for SNES#settings_after.
            def timer_driver? = IR::SoundTimeline.of(@program, @program.described_console).timer?
            public :timer_driver?

            def emit_hold_music(node)
              return runtime_call(node.held ? "rt_spc_hold" : "rt_spc_release", []) if sound_program?

              runtime_call(node.held ? "rt_music_hold_tune" : "rt_music_release_tune", [])
            end

            # Reference#exec_play_from_list: the song at the place the game works out, of the list. On the sound
            # program, the song's number is worked out from the list's first (#list_span).
            def emit_play_from_list(node)
              if sound_program?
                first, length = Sound.list_span(@program, node.name)
                arguments = [node.which, Build.int(first), Build.int(length)]
                return runtime_call("rt_spc_play_from_list_at_row", [*arguments, row_line(node)]) if node.sent_after_rows

                return emit_program_request("rt_spc_play_from_list", arguments, node)
              end

              list = [node.which, Build.int(@music.list_number(node.name))]
              return runtime_call("rt_music_play_from_list_at_row", [*list, row_share(node)]) if node.sent_after_rows

              routine = node.at_call ? "rt_music_play_from_list_now" : "rt_music_play_from_list"
              runtime_call(routine, list)
            end

            # Reference#exec_play_sound_effect: the effect at the place the game works out, of the list.
            def emit_play_sound_effect(node)
              if sound_program? # the list's first effect, in the order declared, and how many it holds (EffectPlan#lists)
                first, length = EffectPlan.list_spans(@program).fetch(node.name)
                arguments = [node.which, Build.int(first), Build.int(length)]
                return runtime_call("rt_spc_effect_at_row", [*arguments, row_line(node)]) if node.sent_after_rows

                ask = literal_ungrouped_effect(node, first, length)
                return emit_program_request("rt_spc_ask_#{ask}", [], node) if ask

                return emit_program_request("rt_spc_effect", arguments, node)
              end

              list = [node.which, Build.int(@music.effect_list_number(node.name))]
              return runtime_call("rt_sfx_play_at_row", [*list, row_share(node)]) if node.sent_after_rows

              routine = node.at_call ? "rt_sfx_play_now" : "rt_sfx_play"
              runtime_call(routine, list)
            end

            # A request with no row, kept for the pass's end by +routine+, and with `now:
            # true` sent to the sound unit at once (Runtime::SoundProgram, "A request at its call").
            def emit_program_request(routine, arguments, node)
              runtime_call(routine, arguments)
              runtime_call("rt_spc_send_now", []) if node.at_call
            end

            # The number, in the order declared, of the effect a play_sound_effect asks for where the game names it (a
            # literal place in a list of +length+ starting at +first+) and it is in no group, in a game whose asks are made
            # ahead (Runtime::SoundProgram.stages_asks_in?): the routine rt_spc_ask_<n> has the turn ready. Nil otherwise.
            def literal_ungrouped_effect(node, first, length)
              return unless node.which.kind == :int && node.which.value.between?(0, length - 1)
              return unless Runtime::SoundProgram.stages_asks_in?(@program)

              declared = first + node.which.value
              declared if EffectPlan.ungrouped_declared(@program).include?(declared)
            end

            # Reference#exec_wave's entry.
            def wave_params(node) = { shape: node.shape, frequency: node.frequency, volume: node.volume }

            def emit_wave(node) = emit_own_sound(node, channel: Reference::Player::WAVE_CHANNEL)

            def emit_stop_wave(node) = emit_own_sound(node, channel: Reference::Player::WAVE_CHANNEL)

            # Reference::Player#game_sound_on: a note of a song's wobbles no more on +channel+.
            def emit_game_sound_on(channel)
              runtime_call("rt_music_stop_wobble", [Build.int(channel)]) if Music.wobbles?(@program)
              runtime_call("rt_music_stop_shapes", [Build.int(channel)]) if Music.steps_shapes?(@program)
              runtime_call("rt_music_stop_swell", [Build.int(channel)]) if Music.swells_under_level?(@program)
            end

            # Reference#exec_enable_sound.
            def emit_enable_sound(_node) = emit_sound_entry([:enabled, *@program.main_volume])

            def emit_beep(node) = emit_own_sound(node, channel: Reference::Player::BEEP_CHANNEL)

            # A noise hit stops no wobble, shape or swell (Reference#exec_noise), so it names no
            # channel.
            def emit_noise(node) = emit_own_sound(node)

            # A sound of the game's own, on +channel+ where a song's note there wobbles, steps its
            # shapes or swells no more once it sounds (#emit_game_sound_on). On the sound program it
            # is asked for, and made at the end of the pass as the interpreter makes it
            # (Runtime::SoundProgram, "The game's own sounds"); on the console's player it is
            # written at once.
            def emit_own_sound(node, channel: nil)
              entry = own_sound_entry(node)
              return emit_own_sound_asked(entry) if sound_program?

              emit_game_sound_on(channel) if channel
              emit_sound_entry(entry)
            end

            def emit_own_sound_asked(entry)
              number = own_sounds.index(entry) or raise LoweringError, "the sound #{entry.inspect} was not counted for the sound program"
              named = number | (DSPWrites::OWN_SOUND_WRITE_SETS.index(DSPWrites.own_sound_write_set(entry)) << 8)
              runtime_call("rt_spc_own_sound", [Build.int(named), Build.int(sound_entry_number(entry))])
            end

            # The sound log's entry for a `beep`, `noise`, `wave` or `stop_wave`, resolved as the
            # interpreter resolves it (Reference#exec_beep, #exec_noise, #exec_wave,
            # #exec_stop_wave).
            def own_sound_entry(node)
              case node.kind
              when :beep
                [:beep, VBlank::Audio::Sound.resolve_effect(node.tone, duty: node.duty, decay: node.decay,
                                                                       volume: node.volume, defined: @defined_sounds)]
              when :noise
                [:noise, VBlank::Audio::Sound.resolve_noise(node.preset, pitch: node.pitch, decay: node.decay,
                                                                         volume: node.volume, metallic: node.metallic)]
              when :wave then [:wave, wave_params(node)]
              when :stop_wave then [:stop_wave]
              end
            end

            # The voice each kind of the game's own sound plays on, as against a song's or an effect's.
            GAME_SOUND_VOICES = { beep: DSPWrites::BEEP_VOICE, noise: DSPWrites::NOISE_VOICE,
                                  wave: DSPWrites::WAVE_VOICE, stop_wave: DSPWrites::WAVE_VOICE }.freeze

            # +entry+'s DSP writes, then its number into the cartridge's sound log. The game's own sound,
            # in a game that strikes its effects inside the frame, first drops what the list still holds
            # for its voice (Runtime::Strikes, DROP).
            def emit_sound_entry(entry)
              voice = GAME_SOUND_VOICES[entry.first]
              runtime_call("rt_strikes_drop", [Build.int(voice << 4)]) if voice && strikes_in_frame?
              DSPWrites.for_entry(entry, sound_voicing).each do |write|
                command, *numbers = Runtime::Sound.command_for(write)
                runtime_call(Runtime::Sound::ROUTINES.fetch(command), numbers.map { |number| Build.int(number) })
              end
              runtime_call("rt_sound_log", [Build.int(sound_entry_number(entry))])
            end

            # Whether the game's sound effects are struck inside the frame (Runtime::Strikes).
            def strikes_in_frame? = !IR::Tunes.effect_clock_step(@program, @program.described_console).nil?

            # The number the cartridge's sound log keeps +entry+ as, the next one the first time.
            def sound_entry_number(entry)
              @sound_entry_numbers ||= {}
              @sound_entry_numbers[entry] ||= (@sound_entries << entry).size - 1
            end
          end
        end
      end
    end
  end
end
