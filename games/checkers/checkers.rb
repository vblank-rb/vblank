# frozen_string_literal: true

# CHECKERS: play against the computer, on a board seen from a corner.
#
# The pad moves the cursor from square to square, along the diagonals that the pieces use. A
# picks a piece up and puts it down, and B lets go of it. Pieces with a golden rim can move.
#
#   bundle exec vblank run checkers.rb      play it in a window
#   bundle exec vblank build checkers.rb    make checkers.gba, checkers.sfc, checkers.gen and checkers.exe in build/

require "vblank"
require_relative "checkers/match"
require_relative "checkers/title"
require_relative "checkers/tunes"

# How hard each console can think: the steps of the search on each frame, and how many turns
# ahead the computer looks on easy, normal and hard. Measured with `vblank profile`: a step takes
# a twenty-fifth of a frame on the Advance and the PlayStation, half a frame on the Genesis, and
# three quarters of one on the Super Nintendo. Nothing on the screen moves while the computer
# thinks, so the slow two can take several frames for each go.
Thinking = Data.define(:steps_each_frame, :depths)
THINKING = {
  gba: Thinking.new(steps_each_frame: 16, depths: [1, 3, 5]),
  snes: Thinking.new(steps_each_frame: 4, depths: [1, 2, 3]),
  genesis: Thinking.new(steps_each_frame: 4, depths: [1, 3, 4]),
  ps1: Thinking.new(steps_each_frame: 16, depths: [1, 3, 5])
}.freeze

Checkers = VBlank.game "CHECKERS", consoles: %i[gba snes genesis ps1] do
  screen :tiled, backdrop: Palette::TABLE

  define_sound :tick, frequency: 880, duty: :eighth, decay: :fast, volume: 6
  define_sound :lift, frequency: 660, duty: :quarter, decay: :fast
  define_sound :land, frequency: 330, duty: :half, decay: :fast
  define_sound :take, frequency: 220, duty: :half, decay: :medium
  define_sound :crown, frequency: 1320, duty: :half, decay: :slow
  define_sound :refuse, frequency: 130, duty: :half, decay: :fast

  song :welcome do
    tempo 120
    volume 8
    %i[C4 E4 G4 E4 F4 A4 G4].each { |pitch| note pitch, :eighth }
    rest :eighth
    %i[E4 G4 C5 G4 A4 G4 E4].each { |pitch| note pitch, :eighth }
    rest :eighth
  end
  endings = sound_effects :endings, { glad: Tunes::GLAD, sad: Tunes::SAD }

  title = scene Title
  match = scene Match, THINKING.find { |console, _| built_for?(console) }.last, endings
  playing = false

  game_loop do
    if playing
      match.update
      if match.done?
        playing = false
        title.arrive
      end
    else
      title.update
      if title.chosen?
        randomize
        stop_music
        match.start title.level
        playing = true
      end
    end
  end
end

Checkers.write_if_main
