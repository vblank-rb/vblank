# frozen_string_literal: true

# A tune the shape of a retail title tune with its melody on the Genesis's FM chip: two square parts and a
# noise part that loop on their own every 1920 ticks, and five FM parts that loop on their own about every 3456
# ticks, from an introduction of 384 ticks (the last from 400). Played at 150 beats a minute and 24 ticks a beat, a
# tick is a frame.
#
# Written as one Score whose parts all came round together, the tune would run until every loop lined up, 3472
# ticks, and the song table would hold each note of it many times over. With each part looping on its own
# (Audio::Score::Part's `length:`), every note is in the table once.
#
# The note counts are those a decoded tune of this shape has: 579 notes on the squares and the noise, and about
# 725 on the FM parts. The pitches and where the notes fall are made up, but the same every time.
module TitleTuneGames
  Score = VBlank::Audio::Score

  # [what it plays, how many ticks it is, the tick it comes round to, how many notes it has]
  PSG_PARTS = [[nil, 1920, 0, 90], [nil, 1920, 0, 64], [:noise, 1920, 0, 425]].freeze
  FM_PARTS = [[3456, 384, 150], [3456, 384, 140], [3456, 384, 160], [3456, 384, 145], [3472, 400, 130]].freeze

  # The FM instruments the parts play: one each, as a driver's patches are shared by several parts.
  private def title_instruments
    organ = VBlank::Audio::FMInstrument.new(algorithm: 7, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 }, { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])
    bell = VBlank::Audio::FMInstrument.new(algorithm: 4, feedback: 3, operators: [
                                             { multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                             { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                             { multiple: 1, attack: 31, decay: 6, release: 7 },
                                             { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }
                                           ])
    [organ, bell, organ, bell, organ]
  end

  # +count+ notes spread over +length+ ticks, one every length / count ticks and half that long, on a scale of
  # +keys+ that +seed+ walks through in steps of its own.
  private def title_notes(count, length, from, seed, keys)
    start = from
    span = length - from
    # Notes before the loop point cover the introduction in the same proportion.
    Array.new(count) do |n|
      at = (start - from) + (n * span / count)
      at = (n * length / count) if n * length / count < from
      Score::Note.new(at: at, key: keys[((n * (seed + 3)) + seed) % keys.size], length: [span / count / 2, 1].max)
    end.uniq(&:at)
  end

  # The one Score of the tune.
  private def title_score(exact: false)
    @exact = exact
    scale = [0, 2, 3, 5, 7, 8, 10].flat_map { |step| [48 + step, 60 + step, 72 + step] }
    squares = PSG_PARTS.each_with_index.map do |(plays, length, from, count), n|
      Score::Part.new(notes: title_notes(count, length, from, n + 1, scale), plays: plays, volume: 9, length: length, loop_from: from)
    end
    instruments = title_instruments
    fms = FM_PARTS.each_with_index.map do |(length, from, count), n|
      Score::Part.new(notes: title_notes(count, length, from, n + 5, scale.first(14)), plays: instruments.fetch(n), length: length, loop_from: from)
    end
    Score.new(tempo: 150, ticks_per_beat: 24, parts: squares + fms, exact_loop: @exact)
  end

  # A Genesis game that plays the tune from its first frame.
  # With +volume+ the music volume moves to it on the twentieth pass.
  private def title_tune_game(score = title_score, volume: nil)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    b.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        music_volume volume if volume && count == 20
        count.write_value count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end
end
