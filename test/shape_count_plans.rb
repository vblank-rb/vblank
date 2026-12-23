# frozen_string_literal: true

# A console's plan of its timer keeps a count of the shapes' frames only for a game with something
# to step by it, so a game with none is built as it was (Audio::ShapeClock).
#
# Each console's test includes this and says which it is (+console+) and how its build reads a
# program's timer (+plan_of+).
module ShapeCountPlans
  def test_a_game_with_nothing_to_step_keeps_no_count
    assert_nil plan_of(program_with).shape_step
    assert_nil plan_of(program_with(slide_down: { every: 4, shift: 5 })).shape_step, "a slide is stepped once a wake"
    refute_nil plan_of(program_with(vibrato: { depth: 8, speed: 4 })).shape_step
    refute_nil plan_of(program_with(duty: %i[eighth half])).shape_step
  end

  private def program_with(**part)
    notes = [VBlank::Audio::Score::Note.new(at: 0, key: :C5, length: 40)]
    tune = VBlank::Audio::Score.new(tempo: 150, parts: [VBlank::Audio::Score::Part.new(notes: notes, **part)])
    on = console
    game = VBlank.game("SHAPE PLAN", consoles: [on]) do
      enable_sound
      sound_driver interrupts_per_second: 125
      music = songs :music, [tune]
      music.play 0
      game_loop { wait_vblank }
    end
    game.program(console: on)
  end
end
