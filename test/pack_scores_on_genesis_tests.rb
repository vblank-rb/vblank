# frozen_string_literal: true

require "digest"
require "tmpdir"
require "pack_score_games"

# What only the Genesis makes of songs read from a data pack as the game starts: parts that loop
# on their own, notes that fall, and notes that name the chip's own attenuation or a pitch in hz.
# The games say they are for the Genesis. Like PackScoresAtStartTests, they are played by each run
# that reads a file as it starts: the interpreter, and the game as C, JavaScript and Ruby, whose
# players here are those lowerings' checked runs for a game of a named console
# (NamedConsoleRuns).
module PackScoresOnGenesisTests
  include PackScoreGames

  private def played_console = :genesis

  # A song whose parts each loop on their own (`length:` on a part): the lead comes round to its
  # second note, and the bass, the drum and the wave part come round to their starts at lengths of
  # their own. Each part's notes are read from the pack as the game starts, the part's own end and
  # loop frame cut and put right as the part is made (rg_music_fill_notes), and the song is heard
  # as the same song written by hand.
  def test_parts_that_loop_on_their_own_read_as_the_game_starts_play_as_the_song_written_by_hand
    assert_plays_as_written({ lead: LEAD, low: LOW, drum: DRUM, wave: WAVE }, frames: 260) do |notes_of|
      { songs: [Score.new(parts: [Part.new(notes: notes_of.(:lead), duty: :quarter, length: 84, loop_from: 20),
                                  Part.new(notes: notes_of.(:low), volume: 9, length: 70),
                                  Part.new(notes: notes_of.(:drum), plays: :noise, length: 50),
                                  Part.new(notes: notes_of.(:wave), plays: :wave, length: 60, loop_from: 24)],
                          tempo: 150)] }
    end
  end

  # Notes that fall (Original::PackNote's bytes 27 to 31), read as the game starts, for the
  # consoles that make a fall (the others refuse it), so the game says it is for the Genesis. At 54
  # ticks a second a tick is 10/9 of a frame, which a drop's time in whole frames cannot say: each
  # must round as Audio::NoteFall.in_frames does.
  FALL_TEMPO = 3240
  FALLING_LEAD = [
    [[0, 6, 69, OWN, { fall: { steps: 4, every: 1, after: 1 } }], { key: 69, fall: { steps: 4, every: 1, after: 1 } }],
    [[8, 6, 72, 9, { fall: { steps: 2, every: 2, after: 3 } }], { key: 72, volume: 9, fall: { steps: 2, every: 2, after: 3 } }],
    [[16, 6, 74, OWN, {}], { key: 74 }],
    [[24, 6, 76, OWN, { fall: { steps: 16, every: 1, after: 1 } }], { key: 76 }]
  ].freeze
  FALLING_DRUM = [
    [[0, 6, 60, OWN, { fall: { steps: 3, every: 1, after: 2 } }], { key: 60, fall: { steps: 3, every: 1, after: 2 } }],
    [[10, 6, 62, OWN, {}], { key: 62 }]
  ].freeze

  # A game of a song of a square part and a drum, for the Genesis, their notes read from voiced
  # slots with the pack left out (+folder+ given), or written by hand.
  private def falling_game(folder: nil, falls: true, tempo: FALL_TEMPO, wakes: nil, ticks_per_beat: 1)
    test = self
    b = VBlank::Builder.new(options: built_options(folder))
    from = folder && original_nowhere(folder)
    b.instance_eval do
      screen :bitmap
      sound_driver interrupts_per_second: wakes if wakes
      enable_sound
      pack = from && data_pack(from: from, version: "1") do |slots|
        slots.voiced_notes :lead, at: 0, count: MOST
        slots.voiced_notes :drum, at: MOST * PackNote::VOICED_BYTES, count: MOST
      end
      lead = pack ? pack[:lead].notes(falls: falls) : test.voiced_notes_by_hand(FALLING_LEAD)
      drum = pack ? pack[:drum].notes(falls: falls) : test.voiced_notes_by_hand(FALLING_DRUM)
      music = songs :music, [Score.new(parts: [Part.new(notes: lead), Part.new(notes: drum, plays: :noise)],
                                       tempo: tempo, ticks_per_beat: ticks_per_beat, length: 40, plays_once: true)]
      game_loop do
        wait_vblank
        music.play 0 if pressed(:a)
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_file_whose_note_falls_on_a_part_that_does_not_say_so_is_refused_as_the_game_starts
    Dir.mktmpdir do |folder|
      file = VBlank::Original::Pack.holding({ lead: voiced_records(FALLING_LEAD), drum: voiced_records(FALLING_DRUM) },
                                            sha1: Digest::SHA1.hexdigest("made up"), build_version: "1").to_bytes
      error = assert_raises(ArgumentError) do
        game_player.hand_file(file).input_each_frame { |frame| frame == 1 ? [:a] : [] }.run(falling_game(folder: folder, falls: false), frames: 10)
      end

      assert_includes error.message, "falls: true"
    end
  end

  def test_notes_that_fall_read_as_the_game_starts_log_their_fall_as_written_by_hand
    Dir.mktmpdir do |folder|
      by_hand = falling_game
      left_out = falling_game(folder: folder)
      file = VBlank::Original::Pack.holding({ lead: voiced_records(FALLING_LEAD), drum: voiced_records(FALLING_DRUM) },
                                            sha1: Digest::SHA1.hexdigest("made up"), build_version: "1").to_bytes
      once = ->(frame) { frame == 1 ? [:a] : [] }
      wanted = game_player.input_each_frame(&once).run(by_hand, frames: 60)
      played = game_player.hand_file(file).input_each_frame(&once).run(left_out, frames: 60)

      falls = wanted.audio.select { |entry| entry.first == :voice && entry[3].positive? }.map { |voice| voice[10] }
      assert_equal 3, falls.compact.size, "three of the notes fall"
      assert_equal wanted.audio, played.audio
    end
  end

  # On a sound driver's timer a song is laid out a tick a frame, and its falls keep the Score's
  # tempo: one tempo, then one that changes inside the first note's fall and before the others'.
  # Each fall is [steps, after, every], in 256ths of a frame as the tempo of its note's stretch
  # gives them: at 54 ticks a second a tick is 284 of them, at 30 it is 512. The drum's first drop
  # is on the tick the tempo changes at, so it waits in the new stretch from then on.
  FALLS_AT_TEMPO = {
    FALL_TEMPO => [[2, 853, 569], [3, 569, 284], [4, 284, 284]],
    [[0, FALL_TEMPO], [2, 1800], [20, 2400]] => [[2, 1536, 1024], [3, 569, 512], [4, 284, 284]]
  }.freeze

  def test_notes_that_fall_on_the_sound_timer_read_as_the_game_starts_log_their_fall_as_written_by_hand
    once = ->(frame) { frame == 1 ? [:a] : [] }
    file = VBlank::Original::Pack.holding({ lead: voiced_records(FALLING_LEAD), drum: voiced_records(FALLING_DRUM) },
                                          sha1: Digest::SHA1.hexdigest("made up"), build_version: "1").to_bytes
    FALLS_AT_TEMPO.each do |tempo, expected|
      Dir.mktmpdir do |folder|
        wanted = game_player.input_each_frame(&once).run(falling_game(tempo: tempo, wakes: 100), frames: 60)
        played = game_player.hand_file(file).input_each_frame(&once)
                            .run(falling_game(folder: folder, tempo: tempo, wakes: 100), frames: 60)

        falls = wanted.audio.select { |entry| entry.first == :voice && entry[3].positive? }.filter_map { |voice| voice[10] }
        assert_equal expected, falls.map { |fall| [fall.steps, fall.after, fall.every] }.sort, "at tempo #{tempo}"
        assert_equal wanted.audio, played.audio, "at tempo #{tempo}"
      end
    end
  end

  # A Float tempo is one fraction to the build and to the game reading the pack: at 204.8 a beat of
  # 24 ticks, a tick is 187.5 of the 256ths of a frame a fall counts in, where rounding the Float's
  # own value and rounding the fraction it stands for differ.
  def test_notes_that_fall_at_a_float_tempo_read_as_the_game_starts_log_their_fall_as_written_by_hand
    once = ->(frame) { frame == 1 ? [:a] : [] }
    file = VBlank::Original::Pack.holding({ lead: voiced_records(FALLING_LEAD), drum: voiced_records(FALLING_DRUM) },
                                          sha1: Digest::SHA1.hexdigest("made up"), build_version: "1").to_bytes
    Dir.mktmpdir do |folder|
      game = { tempo: 204.8, ticks_per_beat: 24, wakes: 100 }
      wanted = game_player.input_each_frame(&once).run(falling_game(**game), frames: 60)
      played = game_player.hand_file(file).input_each_frame(&once).run(falling_game(folder: folder, **game), frames: 60)

      assert_equal wanted.audio, played.audio
    end
  end

  # A tick's length the game keeps as whole numbers: tempos whose lengths need a larger
  # denominator than it holds are refused as the game is built, never played with no fall.
  def test_tempos_too_fine_to_keep_refuse_a_part_that_falls
    tempos = (113..120).to_a.reverse.each_with_index.map { |bpm, at| [at, bpm] }
    error = assert_raises(ArgumentError) do
      Dir.mktmpdir { |folder| falling_game(folder: folder, tempo: tempos, wakes: 100) }
    end

    assert_match(/The song :"music\.0" reads falling notes from slot :lead .* cannot keep exactly/, error.message)
  end

  # Notes that name the chip's own attenuation (Original::PackNote's byte 11, names bit 4096), read
  # as the game starts, one beside a fall that drops from it. A record's volume byte means nothing
  # beside one: the nearest linear volume is the note's.
  ATTENUATING_LEAD = [
    [[0, 6, 69, OWN, { attenuation: 8 }], { key: 69, attenuation: 8 }],
    [[8, 6, 72, 3, { attenuation: 13, fall: { steps: 2, every: 2, after: 3 } }], { key: 72, attenuation: 13, fall: { steps: 2, every: 2, after: 3 } }],
    [[16, 6, 74, 9, {}], { key: 74, volume: 9 }],
    [[24, 6, 76, OWN, { attenuation: 16 }], { key: 76 }]
  ].freeze
  ATTENUATING_DRUM = [
    [[0, 6, 60, OWN, { attenuation: 11 }], { key: 60, attenuation: 11 }],
    [[10, 6, 62, OWN, {}], { key: 62 }]
  ].freeze

  private def attenuating_game(folder: nil)
    test = self
    b = VBlank::Builder.new(options: built_options(folder))
    from = folder && original_nowhere(folder)
    b.instance_eval do
      screen :bitmap
      enable_sound
      pack = from && data_pack(from: from, version: "1") do |slots|
        slots.voiced_notes :lead, at: 0, count: MOST
        slots.voiced_notes :drum, at: MOST * PackNote::VOICED_BYTES, count: MOST
      end
      lead = pack ? pack[:lead].notes(falls: true) : test.voiced_notes_by_hand(ATTENUATING_LEAD)
      drum = pack ? pack[:drum].notes(falls: true) : test.voiced_notes_by_hand(ATTENUATING_DRUM)
      music = songs :music, [Score.new(parts: [Part.new(notes: lead), Part.new(notes: drum, plays: :noise)],
                                       tempo: FALL_TEMPO, ticks_per_beat: 1, length: 40, plays_once: true)]
      game_loop do
        wait_vblank
        music.play 0 if pressed(:a)
      end
    end
    b.finalize_program
    b.program
  end

  def test_notes_that_name_an_attenuation_read_as_the_game_starts_log_it_as_written_by_hand
    Dir.mktmpdir do |folder|
      by_hand = attenuating_game
      left_out = attenuating_game(folder: folder)
      file = VBlank::Original::Pack.holding({ lead: voiced_records(ATTENUATING_LEAD), drum: voiced_records(ATTENUATING_DRUM) },
                                            sha1: Digest::SHA1.hexdigest("made up"), build_version: "1").to_bytes
      once = ->(frame) { frame == 1 ? [:a] : [] }
      wanted = game_player.input_each_frame(&once).run(by_hand, frames: 60)
      played = game_player.hand_file(file).input_each_frame(&once).run(left_out, frames: 60)

      named = wanted.audio.select { |entry| entry.first == :voice && entry[3].positive? }.map { |voice| voice[10]&.attenuation }
      assert_equal [8, 11, 13, nil, nil, nil], named, "three of the notes name an attenuation"
      assert_equal wanted.audio, played.audio
    end
  end

  # A square part's notes that name hz in 16ths (Original::PackNote's bytes 22 to 24, names bit
  # 128), a pitch between keys: one at a retail driver's own tuning, 443.9 Hz, beside a note of a
  # key and one past the range (its key).
  HZ_LEAD = [
    [[0, 6, 69, OWN, { hz: 7102 }], { hz: Rational(7102, 16) }],
    [[8, 6, 72, 9, { hz: 4186 * 16 }], { hz: 4186, volume: 9 }],
    [[16, 6, 74, 9, {}], { key: 74, volume: 9 }],
    [[24, 6, 76, OWN, { hz: 0 }], { key: 76 }]
  ].freeze

  private def hz_square_game(folder: nil)
    test = self
    b = VBlank::Builder.new(options: built_options(folder))
    from = folder && original_nowhere(folder)
    b.instance_eval do
      screen :bitmap
      enable_sound
      pack = from && data_pack(from: from, version: "1") do |slots|
        slots.voiced_notes :lead, at: 0, count: MOST
      end
      lead = pack ? pack[:lead].notes : test.voiced_notes_by_hand(HZ_LEAD)
      music = songs :music, [Score.new(parts: [Part.new(notes: lead)], tempo: FALL_TEMPO, ticks_per_beat: 1, length: 40, plays_once: true)]
      game_loop do
        wait_vblank
        music.play 0 if pressed(:a)
      end
    end
    b.finalize_program
    b.program
  end

  def test_square_notes_that_name_hz_read_as_the_game_starts_play_as_written_by_hand
    Dir.mktmpdir do |folder|
      by_hand = hz_square_game
      left_out = hz_square_game(folder: folder)
      file = VBlank::Original::Pack.holding({ lead: voiced_records(HZ_LEAD) },
                                            sha1: Digest::SHA1.hexdigest("made up"), build_version: "1").to_bytes
      once = ->(frame) { frame == 1 ? [:a] : [] }
      wanted = game_player.input_each_frame(&once).run(by_hand, frames: 60)
      played = game_player.hand_file(file).input_each_frame(&once).run(left_out, frames: 60)

      pitches = wanted.audio.select { |entry| entry.first == :voice && entry[3].positive? }.map { |voice| voice[3].to_f.round(3) }
      assert_equal [443.875, 4186.0], pitches.values_at(0, 1), "the notes of hz play between keys"
      assert_equal wanted.audio, played.audio
    end
  end
end
