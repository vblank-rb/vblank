# frozen_string_literal: true

# A game that changes its sound driver's clock keeps a note's vibrato in time on both: a wake of
# the frame's pace is one frame of it, and a wake of the timer the time it takes.
#
# Each console that can change its clock includes this and says which it is (+console+).
module SongShapesAcrossAClockChange
  def test_a_vibrato_turns_in_time_on_each_clock
    score = VBlank::Audio::Score
    tune = score.new(tempo: 150, parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :C5, length: 400)],
                                                         vibrato: { depth: 2, speed: 6 })])
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    b.instance_eval do
      enable_sound
      sound_driver interrupts_per_second: 240
      music = songs :music, [tune]
      music.play 0
      pass = var(:pass, 0)
      game_loop do
        sound_driver_clock :timer if pass == 60
        sound_driver_clock :frames if pass == 120
        pass += 1
      end
    end
    b.finalize_program
    player = game_player
    turns = []
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each { |entry| turns << frame if entry[0] == :wobble }
      logged = player.audio.size
    end
    player.run(b.program, frames: 180)

    assert_operator turns.size, :>=, 25
    # Six frames a swing on either clock, read to a frame each way.
    turns.each_cons(2) { |was, now| assert_in_delta 6, now - was, 1.1 }
  end
end
