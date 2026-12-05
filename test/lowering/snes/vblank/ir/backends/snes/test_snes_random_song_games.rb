# frozen_string_literal: true

require "test_helper"

# Three games of songs, an effect and a music volume made from fixed seeds, played on the Super Nintendo
# and checked against the interpreter (SNES::CheckedRun) every frame. A review of the sound program's
# songs found these three disagreeing with the interpreter in the sound unit's key-off register while
# they were played by the console's own player; the sound program takes them now, and they agree.
# Each holds its voices' stops, holds and releases at other moments than the song's end.
class TestSNESRandomSongGames < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score
  KEYS = %i[C4 D4 E4 G4 A4 C5 E5 G5 C6].freeze
  KINDS = [nil, nil, :sine, :noise, :organ].freeze
  SEEDS = [42, 49, 95].freeze
  FRAMES = 260

  def test_each_game_is_played_by_the_sound_program
    SEEDS.each do |seed|
      assert SNES::Lowering::Sound.sound_program?(random_game(seed).program(console: :snes)), "seed #{seed}: on the sound program"
    end
  end

  def test_each_game_sounds_as_the_interpreter_says
    SEEDS.each { |seed| SNES::CheckedRun.new.run(random_game(seed).program(console: :snes), frames: FRAMES) }
  end

  private

  # One song of up to three parts, each of up to eight notes; part of the songs play once. +organ_before+ is
  # whether an earlier song has an organ part; gives the song and whether any has now.
  def random_score(random, organ_before)
    length = random.rand(1..50)
    kinds = Array.new(random.rand(1..3)) { KINDS.sample(random: random) }
    seen = Hash.new(0)
    kinds = kinds.select { |kind| (seen[kind] += 1) <= (kind.nil? ? 2 : (kind == :organ ? 3 : 1)) }
    organ = organ_before || kinds.include?(:organ)
    parts = kinds.map do |plays|
      at = 0
      notes = []
      while at < length && notes.size < 8
        long = random.rand(1..12)
        long = random.rand(length..(length + 30)) if random.rand < 0.15 # held past the end
        notes << Score::Note.new(at: at, key: KEYS.sample(random: random), length: long)
        at += long + random.rand(0..4)
      end
      notes = [Score::Note.new(at: 0, key: :C5, length: 2)] if notes.empty?
      settings = { plays: plays, notes: notes }
      settings[:decay] = :fast if plays.nil? && random.rand < 0.3
      Score::Part.new(**settings)
    end
    once = random.rand < 0.7
    fade = organ && random.rand < 0.3 ? [0.002, 0.008, 1.0 / 60].sample(random: random) : nil
    [Score.new(tempo: 150, length: length, plays_once: once, parts: parts, note_fade_out: fade), organ]
  end

  # A game of +seed+'s songs (by name or as a list), which one plays when, an effect asked every few
  # passes, and the stops, holds and releases of the music.
  def random_game(seed)
    random = Random.new(seed)
    song_count = random.rand(1..3)
    as_list = random.rand < 0.5
    organ = false
    scores = Array.new(song_count) do
      score, organ = random_score(random, organ)
      score
    end
    effect = random.rand < 0.35 ? Score.new(tempo: 150, priority: 10, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :B5, length: 3), Score::Note.new(at: 4, key: :G5, length: 3)])]) : nil
    every = random.rand(7..29)
    levels = random.rand < 0.25
    moments = Hash.new { |known, pass| known[pass] = [] }
    picks = { 1 => 0 }
    random.rand(2..8).times do
      at = random.rand(2..200)
      if random.rand < 0.2
        moments[at] << :stop
        picks[at] = random.rand(0...song_count) if random.rand < 0.7
      elsif random.rand < 0.15
        moments[at] << :hold
        moments[at + random.rand(1..60)] << :release
      else
        pick = random.rand(0...song_count)
        pick = [song_count + random.rand(0..3), -1].sample(random: random) if as_list && random.rand < 0.15
        picks[at] = pick
      end
    end
    stops, holds, releases = %i[stop hold release].map { |action| moments.select { |_, actions| actions.include?(action) }.keys }
    picks = picks.sort
    VBlank.game("RANDOM SONGS", consoles: %i[gba snes]) do
      enable_sound
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0 if organ
      music = as_list ? songs(:music, scores) : songs(:music, scores.each_with_index.to_h { |score, number| [:"s#{number}", score] })
      sfx = sound_effects :sfx, { ping: effect } if effect
      music_volume 60 if levels
      pass = 0
      pick = 0
      game_loop do
        pass += 1
        picks.each { |at, which| pick = which if pass == at }
        stops.each { |at| stop_music if pass == at }
        holds.each { |at| hold_music if pass == at }
        releases.each { |at| release_music if pass == at }
        if as_list
          music.play pick
        else
          scores.each_index { |number| play_song :"music.s#{number}" if pick == number }
        end
        sfx.play :ping if effect && pass % every == 3
      end
    end
  end
end
