# frozen_string_literal: true

# A song of four recorded parts, each on an instrument of its own and playing a number of pitches
# in turn: a row of the pitch table for each pitch and instrument, so four times as many rows. For
# the sound program's tests of a game up to 256 rows (each field of a row read from a table of its
# own) and of one with more (read through a pointer).
module RecordedRowGames
  ROW_GAME_WAKES = Rational(8000, 96)

  # The game, for +keys+ pitches a part (+parts+ * +keys+ rows); built with +program(console: ...)+.
  private def recorded_rows_game(keys, envelope: nil, parts: 4)
    score = VBlank::Audio::Score
    song = score.new(tempo: 240, ticks_per_beat: 24, length: keys * 16, plays_once: true, priority: 5,
                     parts: %i[pluck click thump tick].first(parts).map do |plays|
                       notes = Array.new(keys) { |at| score::Note.new(at: at * 16, key: at, length: 12) }
                       score::Part.new(plays: plays, notes: notes)
                     end)
    VBlank.game("ROW TABLES", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: ROW_GAME_WAKES
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4, envelope: envelope
      instrument :click, pcm: [70, -70] * 200, rate: 8000, note: :C4, envelope: envelope
      instrument :thump, pcm: [30, -30] * 300, rate: 8000, note: :C4, envelope: envelope
      instrument :tick, pcm: [60, -60] * 100, rate: 8000, note: :C4, envelope: envelope
      music = songs :music, [song]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 0
        count.store! count + 1
        wait_vblank
      end
    end
  end
end
