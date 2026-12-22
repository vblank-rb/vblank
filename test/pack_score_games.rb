# frozen_string_literal: true

require "digest"
require "tmpdir"

# The games, the made-up pack and the comparison that the tests of songs read from a data pack as
# the game starts share (PackScoresAtStartTests, PackScoresOnGenesisTests).
module PackScoreGames
  Note = VBlank::Audio::Score::Note
  Part = VBlank::Audio::Score::Part
  Score = VBlank::Audio::Score
  PackNote = VBlank::Original::PackNote

  PACK_AT_START = VBlank::Cartridge::Options.new(for_computer: true, pack_at_start: true)

  # The console the games are built for: the Advance's, unless the tests are of another's.
  private def played_console = VBlank::Cartridge::Options.new.console

  # The options of a game written by hand, or, with +folder+, of one built with its pack left out.
  private def built_options(folder)
    VBlank::Cartridge::Options.new(console: played_console, for_computer: !folder.nil?, pack_at_start: !folder.nil?)
  end

  # Each part's slot holds this many notes, and a shorter part ends at an END_OF_PART note.
  MOST = 10
  OWN = PackNote::PART_OWN

  # A part's notes as the records a pack holds: [at, length, key, instrument, volume] each, a
  # length of 0 for until the next note, a key of REST for a rest, and a loudness in 512ths after
  # the volume where a note gives one, then its speaker and its noise clock where it gives them.
  # Then a note that ends the part, and filler after it that no part may play.
  private def records(notes)
    ending = [PackNote::END_OF_PART, 0, 0, 0, 0]
    filler = [[5, 7, 64, OWN, 15, 300, 1, 0x21]] * (MOST - notes.length - 1)
    [*notes, ending, *filler].flat_map do |at, length, key, instrument, volume, loudness, pan, clock|
      [at, length, key, instrument, volume, pan || OWN, loudness || PackNote::NO_LOUDNESS, clock || OWN, 0]
    end.pack(PackNote::LAYOUT.delete(" ") * MOST)
  end

  # The speaker a record's byte names, as a note gives it.
  SIDE_OF_BYTE = { 0 => :center, 1 => :left, 2 => :right }.freeze

  # The notes a Score written by hand holds for the same records, as the game plays them: a key no
  # voice has is a rest, and an instrument the part does not name or a volume past 15 is the
  # part's own. A loudness on a part that plays a recording is its volume, all of the recording at
  # most; elsewhere it means nothing. A speaker is the note's on a part of the console's voices, and
  # means nothing on a recorded part; one that is no speaker is the part's own. A noise clock with
  # its halvings 13 or fewer is the note's pitch, in place of its key. +instruments+ are the part's.
  private def written(notes, instruments = [], recorded: false)
    notes.map do |at, length, key, instrument, volume, loudness, pan, clock|
      volume = Rational(15 * [loudness, 512].min, 512) if recorded && loudness
      clock = ([clock & 7, clock >> 4] if clock && (clock >> 4) <= 13 && key <= 127)
      Note.new(at: at, length: (length unless length.zero?), key: (key if key <= 127 && !clock), instrument: instruments[instrument],
               volume: (volume if volume <= 15), pan: (SIDE_OF_BYTE[pan] unless recorded), noise_clock: clock)
    end
  end

  # A made-up original nobody has a copy of: a build that leaves its pack out reads none.
  private def original_nowhere(folder)
    VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: {}, platform: :snes,
                               settings_file: File.join(folder, "made_up.yml"),
                               releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest("made up"), "size" => 4096 } })
  end

  # An instrument's settings, which every pack here holds after its notes: an envelope's four
  # bytes, and the sample a held note reads back to.
  SHAPE = [255, 200, 120, 90].freeze
  HOLDS_FROM = 16
  SETTINGS_AT = 2048

  # A song's length and the tick it comes round to, two numbers of two bytes after the settings,
  # which a song can read in place of numbers of its own (`length: pack[:timing].number(0)`).
  TIMING = [84, 36].freeze
  TIMING_AT = 2064

  # Two waves of the wave voice, sixteen bytes each, two steps a byte with the earlier in the high
  # four bits, as a sound driver keeps its wave voice's patterns; a part plays one with
  # `plays: pack[:waves].wave(1)`.
  WAVES = [(0...16).map { |at| at * 17 }, (0...16).map { |at| ((15 - at) << 4) | (at % 7) }].freeze
  WAVES_AT = 2096

  # Two FM patches of 46 bytes, as a sound driver's copy keeps them: for each operator its
  # multiple, detune, total level, attack, rate scaling, decay, amplitude modulation, sustain rate,
  # release, sustain level and SSG-EG, then the algorithm and the feedback. A part plays one with
  # `plays: pack[:patches].fm_instrument(1)`, and a note names one in its part's
  # `notes(instruments: [...])`.
  FM_PATCHES = [
    [[1, 0, 0, 31, 0, 8, 0, 0, 7, 6, 0], [14, 0, 30, 31, 1, 12, 0, 2, 15, 0, 0], [1, 0, 0, 31, 0, 6, 0, 0, 7, 0, 0],
     [2, 3, 25, 31, 2, 10, 0, 1, 9, 4, 0]].flatten + [4, 3],
    [[1, 0, 0, 31, 0, 0, 0, 0, 15, 0, 0], [2, 1, 10, 31, 0, 0, 0, 0, 15, 0, 0], [4, 5, 20, 31, 0, 0, 0, 0, 15, 0, 8],
     [8, 7, 30, 20, 3, 31, 0, 0, 15, 0, 0]].flatten + [7, 0]
  ].then { |patches| [*patches, patches.first] }.freeze # the third is the first again, at another place
  FM_PATCHES_AT = 2200
  FM_SETTINGS = %i[multiple detune total_level attack rate_scaling decay amplitude_modulation sustain_rate release sustain_level ssg_eg].freeze

  # The FM instrument patch +index+ of FM_PATCHES comes to, written out by hand. Called back from
  # the game's block, so it is public.
  def fm_patch_by_hand(index)
    bytes = FM_PATCHES.fetch(index)
    operators = bytes.first(44).each_slice(FM_SETTINGS.length).map do |numbers|
      FM_SETTINGS.zip(numbers).to_h.merge(amplitude_modulation: numbers[6] == 1)
    end
    VBlank::Audio::FMInstrument.new(algorithm: bytes[44], feedback: bytes[45], operators: operators)
  end

  # Wave +index+ of WAVES as the 32 steps a part written by hand plays.
  private def wave_steps(index) = WAVES.fetch(index).flat_map { |byte| [byte >> 4, byte & 0xF] }

  # The pack file holding +parts+ (their records by slot name), as a player's machine would make it.
  # +timing+ is what its song's length and loop hold, and with +waves+ it holds WAVES.
  # +timing_packing+ is how the timing slot's numbers are written: two bytes, low byte first, unless
  # the game names another shape for the slot (+timing_slot+ of #scored_game).
  private def pack_file(parts, timing: TIMING, waves: false, patches: false, timing_packing: "v*")
    slots = parts.transform_values { |notes| records(notes) }.merge(settings: [*SHAPE, HOLDS_FROM].pack("C*"),
                                                                    timing: timing.pack(timing_packing))
    slots[:waves] = WAVES.flatten.pack("C*") if waves
    slots[:patches] = FM_PATCHES.flatten.pack("C*") if patches
    VBlank::Original::Pack.holding(slots, sha1: Digest::SHA1.hexdigest("made up"), build_version: "1").to_bytes
  end

  # A game whose songs and sound effects are made by the block, which is handed a way to get a
  # part's notes by slot name: the slot's handle with the pack left out (+folder+ given), or the
  # notes written by hand. It plays song 0 on A and sound effect 0 on B, or with +plays+ false
  # declares them and plays neither. With +waves+ the pack has a slot of WAVES, and the block is
  # handed a way to get one of them for a part's `plays:`, the same way.
  # +timing_slot+ is the timing slot's shape: its width and whether it goes below zero, and its
  # byte order where it names one. +driver+ is the game's `sound_driver` settings, or nil for none.
  private def scored_game(parts, folder: nil, instruments: {}, plays: true, waves: false, patches: false,
                          timing_slot: { width: :half, signed: false }, driver: nil, &scores)
    test = self
    b = VBlank::Builder.new(options: built_options(folder))
    from = folder && original_nowhere(folder)
    b.instance_eval do
      screen :bitmap
      enable_sound
      sound_driver(**driver) if driver
      pack = from && data_pack(from: from, version: "1") do |slots|
        parts.each_key.with_index { |name, place| slots.notes name, at: place * MOST * PackNote::BYTES, count: MOST }
        slots.numbers :settings, at: SETTINGS_AT, count: SHAPE.length + 1, width: :byte, signed: false
        slots.numbers :timing, at: TIMING_AT, count: TIMING.length, **timing_slot
        slots.numbers :waves, at: WAVES_AT, count: WAVES.flatten.length, width: :byte, signed: false if waves
        slots.numbers :patches, at: FM_PATCHES_AT, count: FM_PATCHES.flatten.length, width: :byte, signed: false if patches
      end
      wave_of = ->(index) { pack ? pack[:waves].wave(index) : test.wave_steps_by_hand(index) }
      patch_of = ->(index) { pack ? pack[:patches].fm_instrument(index) : test.fm_patch_by_hand(index) }
      notes_of = lambda do |name, recorded: false, patch_names: nil|
        named = patch_names || instruments.fetch(name, [])
        pack ? pack[name].notes(instruments: named) : test.written_notes(parts.fetch(name), named, recorded)
      end
      # An instrument's settings from the pack too, or the same numbers written by hand.
      settings = if pack
                   { envelope: pack[:settings].envelope(0), holds_from: pack[:settings].number(SHAPE.length) }
                 else
                   { envelope: VBlank::Audio::Envelope.new(**%i[attack decay sustain release].zip(SHAPE).to_h), holds_from: HOLDS_FROM }
                 end
      # A song's length and loop from the pack, or the same numbers written by hand.
      timing = pack ? { length: pack[:timing].number(0), loop_from: pack[:timing].number(1) } : { length: TIMING[0], loop_from: TIMING[1] }
      # A block may be a lambda, which takes only the arguments it names.
      made = instance_exec(notes_of, settings, timing, *(wave_of if waves), *(patch_of if patches), &scores)
      music = songs :music, made.fetch(:songs)
      effects = (sound_effects :sfx, made[:effects] if made[:effects])
      game_loop do
        wait_vblank
        music.play 0 if plays && pressed(:a)
        effects.play 0 if plays && effects && pressed(:b)
      end
    end
    b.finalize_program
    b.program
  end

  # Called back from the game's block, so it is public.
  def written_notes(notes, instruments, recorded) = written(notes, instruments, recorded: recorded)

  # Called back from the game's block, so it is public.
  def wave_steps_by_hand(index) = wave_steps(index)

  # The game with its pack left out, handed its pack, is heard as the game written by hand is: the
  # same sound log and the same mixed samples, on each of +buttons+ pressed once.
  # +player+ keeping what each speaker plays, where it can: a game built as C, JavaScript or Ruby,
  # whose speakers are the voices as the console's own chip plays them (the PlayStation's reads them
  # out of sound memory), which the sound log and the recordings' mix do not show.
  private def speakers_kept(player) = player.respond_to?(:recording_sound) ? player.recording_sound : player

  private def assert_plays_as_written(parts, frames:, buttons: %i[a], instruments: {}, waves: false, patches: false, driver: nil, &scores)
    Dir.mktmpdir do |folder|
      by_hand = scored_game(parts, instruments: instruments, waves: waves, patches: patches, driver: driver, &scores)
      left_out = scored_game(parts, folder: folder, instruments: instruments, waves: waves, patches: patches, driver: driver, &scores)
      buttons.each do |button|
        once = ->(frame) { frame == 1 ? [button] : [] }
        wanted = speakers_kept(game_player).input_each_frame(&once).run(by_hand, frames: frames)
        played = speakers_kept(game_player.hand_file(pack_file(parts, waves: waves, patches: patches))).input_each_frame(&once).run(left_out, frames: frames)

        refute_empty wanted.audio.select { |entry| entry.first == :note }, "the song written by hand plays notes on #{button}"
        assert_equal wanted.audio, played.audio, "the sound log on #{button}"
        assert_equal wanted.mixed_sound, played.mixed_sound, "the mixed sound on #{button}"
        next unless wanted.respond_to?(:recording_sound)

        assert_equal [wanted.sound, wanted.sound_right], [played.sound, played.sound_right], "the speakers on #{button}"
      end
    end
  end

  # A song that comes round to a point part way through. The lead holds a note across that
  # point, so it is struck again there each time round; the bass is silent there and still
  # sounding at the end, so it is silenced there; and the drum starts a hit right on it.
  LEAD = [[0, 20, 72, OWN, OWN], [20, 0, 74, OWN, OWN], [60, 0, 76, OWN, OWN]].freeze
  LOW = [[0, 8, 48, OWN, OWN], [70, 0, 50, OWN, OWN]].freeze
  DRUM = [[0, 4, 60, OWN, OWN], [36, 4, 72, OWN, 9], [48, 4, 60, OWN, OWN]].freeze
  WAVE = [[0, 12, 57, OWN, OWN], [24, 0, 60, OWN, 8], [50, 10, 64, OWN, OWN]].freeze

  # A part's voiced records as a slot's bytes, ended, with filler after that no part may play.
  private def voiced_records(notes)
    tuples = notes.map { |(at, length, key, volume, settings), _| [at, length, key, OWN, volume, nil, nil, nil, settings] }
    filler = [5, 7, 64, OWN, 15, nil, 1, nil, { pitch_number: 1000, fade: 4 }]
    ending = [[PackNote::END_OF_PART, 0, 0, 0, 0, nil, nil, nil, {}]]
    PackNote.bytes_of([*tuples, *ending, *([filler] * (MOST - tuples.length - 1))], count: MOST, voiced: true)
  end

  # The notes written by hand beside +notes+' records.
  private def voiced_written(notes)
    notes.map { |(at, length, *), words| Note.new(at: at, length: (length unless length.zero?), **words) }
  end

  # Called back from the game's block, so it is public.
  def voiced_notes_by_hand(notes) = voiced_written(notes)
end
