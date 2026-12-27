# frozen_string_literal: true

# Buttons for the game, to play it with nobody at the controls:
#
#   bundle exec vblank run checkers.rb --script play.rb --no-window --pictures-in build/shots
#   bundle exec vblank film checkers.rb --script play.rb

VBlank.playthrough "the title, then two moves" do
  wait frames: 30
  moment :title
  press :a
  wait frames: 20
  moment :start
  press :a
  wait frames: 4
  moment :picked
  press :up
  press :a
  wait frames: 8
  moment :moving
  wait frames: 300
  moment :answered
end
