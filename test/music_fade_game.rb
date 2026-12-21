# frozen_string_literal: true

# A tune of recorded notes fading in on a sound driver's timer, with a short sample of the game's
# own played a few frames in: the game the Advance's mix of sound is held to on the timer
# (test/console/gba/vblank/audio/test_music_fade_on_the_timer_on_the_advance.rb).
module MusicFadeGame
  Score = VBlank::Audio::Score

  # A short buzz the game plays itself, a few frames into the fade. Heard against the music, it puts
  # the slice it lands in beside the music's, so a model one frame off is seen.
  BUZZ = (0...400).map { |n| ((n / 6).even? ? 1 : -1) * (100 * (400 - n) / 400) }

  CLOCK = 16_777_216
  FRAME = 280_896

  # The game with its sound driver waking +wakes_a_second+ times a second.
  def self.program(wakes_a_second)
    tune = Score.new(tempo: 120, priority: 40, length: 96,
                     parts: [Score::Part.new(plays: :piano, volume: 4, notes: [Score::Note.new(at: 0, key: :C4, length: 96)])])
    VBlank.game("FADEIN", consoles: %i[gba]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: wakes_a_second
      instrument :piano, from: VBlank.root.join("examples/assets/piano.wav").to_s, note: :C4, holds_from: 0.3
      music = songs :tune, [tune]
      buzz = sample :buzz, pcm: BUZZ, rate: 8192
      pass = var :pass, 0
      game_loop do
        pass += 1
        buzz.play if pass == 9
        if pass == 3
          music_volume 0
          music.play 0
          fade_music_in
        end
      end
    end.program
  end

  # The same game with two backgrounds, each bent a row at a time. The bends and the game's sample
  # between them want more of the console's copying engines than there are, so one of them is fed by
  # the screen's interrupt at each line, and the cartridge then mixes in the blank's handler and not
  # at the display's first line (Backends::GBA#mixes_at_first_line?).
  def self.bent_program(wakes_a_second)
    tune = Score.new(tempo: 120, priority: 40, length: 96,
                     parts: [Score::Part.new(plays: :piano, volume: 4, notes: [Score::Note.new(at: 0, key: :C4, length: 96)])])
    VBlank.game("FADEBENT", consoles: %i[gba]) do
      screen :tiled
      enable_sound
      sound_driver interrupts_per_second: wakes_a_second
      instrument :piano, from: VBlank.root.join("examples/assets/piano.wav").to_s, note: :C4, holds_from: 0.3
      image(:back_bar, "." => :blue, "#" => :red) { (["##......"] * 8).join("\n") }
      image(:front_bar, "." => :transparent, "#" => :white) { (["....##.."] * 8).join("\n") }
      tiles :back_set, "#" => :back_bar
      tiles :front_set, "#" => :front_bar
      back = background :back, tiles: :back_set, map: Array.new(20) { "#" * 30 }
      front = background :front, tiles: :front_set, map: Array.new(20) { "#" * 30 }
      back.scroll_each_row { |row| row % 8 }
      front.scroll_each_row { |row| -(row % 8) }
      music = songs :tune, [tune]
      buzz = sample :buzz, pcm: BUZZ, rate: 8192
      pass = var :pass, 0
      game_loop do
        pass += 1
        buzz.play if pass == 9
        if pass == 3
          music_volume 0
          music.play 0
          fade_music_in
        end
      end
    end.program
  end
end
