# frozen_string_literal: true

# A game on its sound driver's timer that asks for effects and a song `this_frame: true`, for the
# tests of which wake takes each up. A test names its console and how long its long pass is.
module ThisFrameOnTheTimerGame
  Score = VBlank::Audio::Score

  # More than four wakes a frame.
  FASTER = Rational(30, 7)
  private def timer_console = :ps1

  # Turns of an empty loop that take more than two frames of the console.
  private def long_turns = 80_000

  # The timer's interrupts a second for +wakes+ wakes a frame.
  private def timer_rate(console, wakes) = Rational(console.cycles_a_second, console.cycles_a_frame) * wakes

  # A game that, every eighth pass, does what +asks+ names, in order, at +wakes+ wakes a frame.
  # :now and :now_song are asked `this_frame: true`; :bell, :plain_song and :stop plainly;
  # :quieter turns the music down, :mute off; :louder turns it up; :bell_at_row sends the
  # other effect at +row+, and :other_at_row the other song. +setup+ names what to ask the same
  # way before the game loop, +turns+ is the work before each eighth pass's asks and +after+ the
  # work after them.
  private def mixed_game(asks, wakes:, setup: [], row: 0, turns: 0, after: 0, **driver)
    console = VBlank::Console.described(timer_console)
    rate = timer_rate(console, wakes)
    chime, bell = %i[A5 C5].map do |key|
      Score.new(tempo: 125, ticks_per_beat: 24, length: 2, plays_once: true,
                parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: key, length: 1)])])
    end
    target = timer_console
    VBlank.game("MIXED", consoles: [target]) do
      enable_sound
      sound_driver interrupts_per_second: rate, **driver
      song(:tune) do
        tempo 150
        voice(:lead) { |v| 8.times { v.note :C5, :eighth } }
      end
      song(:other) { |s| s.voice(:lead) { |v| v.note :G4, :whole } }
      sfx = sound_effects :sfx, { chime: chime, bell: bell }
      count = var(:count, 0)
      busy = var(:busy, 0)
      setup.each do |ask|
        play_song :tune, this_frame: true if ask == :now_song
        music_volume 40 if ask == :quieter
        music_volume 100 if ask == :louder
        sfx.play :chime, this_frame: true if ask == :now
        play_song :other, sent_after_rows: row if ask == :other_at_row
        sfx.play :bell, sent_after_rows: row if ask == :bell_at_row
      end
      game_loop do
        repeat(turns) { busy += 1 } if turns.positive? && count & 7 == 5
        play_song :other if count == 1
        music_volume 100 if count == 5 && asks.include?(:quieter)
        music_volume 100 if count & 7 == 2 && asks.include?(:mute)
        asks.each do |ask|
          play_song :tune, this_frame: true if ask == :now_song && count & 7 == 5
          play_song :tune if ask == :plain_song && count & 7 == 5
          stop_music if ask == :stop && count & 7 == 5
          music_volume 40 if ask == :quieter && count & 7 == 5
          music_volume 0 if ask == :mute && count & 7 == 5
          sfx.play :chime, this_frame: true if ask == :now && count & 7 == 5
          sfx.play :bell if ask == :bell && count & 7 == 5
          sfx.play :bell, sent_after_rows: row if ask == :bell_at_row && count & 7 == 5
          play_song :other, sent_after_rows: row if ask == :other_at_row && count & 7 == 5
        end
        repeat(after) { busy += 1 } if after.positive? && count & 7 == 5
        count += 1
        wait_vblank
      end
    end.program(console: target)
  end

  # A game whose pass, every eighth, asks for an effect plainly, takes +turns+ turns of work, asks
  # for it again `this_frame: true`, and on one pass, with +song+, starts a song the same way.
  private def this_frame_game(wakes:, turns: 0, song: true)
    console = VBlank::Console.described(timer_console)
    rate = timer_rate(console, wakes)
    chime = Score.new(tempo: 125, ticks_per_beat: 24, length: 2, plays_once: true,
                      parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :A5, length: 1)])])
    target = timer_console
    VBlank.game("THIS FRAME", consoles: [target]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      song(:tune) do
        tempo 150
        voice(:lead) { |v| 8.times { v.note :C5, :eighth } }
      end
      sfx = sound_effects :sfx, { chime: chime }
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        asking = count & 7 == 5
        sfx.play :chime if asking
        repeat(turns) { busy += 1 } if turns.positive? && asking
        sfx.play :chime, this_frame: true if asking
        play_song :tune, this_frame: true if song && count == 5
        count += 1
        wait_vblank
      end
    end.program(console: target)
  end
end
