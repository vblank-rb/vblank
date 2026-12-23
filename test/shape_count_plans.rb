# frozen_string_literal: true

# A console's plan of its timer keeps a count of the shapes' frames only for a game with something
# to step by it, so a game with none is built as it was (Audio::ShapeClock).
#
# Each console's test includes this and says which it is (+console+) and how its build reads a
# program's timer (+plan_of+), and, where its player steps a slide itself, that it keeps a count for
# one too (+counts_slides?+).
module ShapeCountPlans
  private def counts_slides? = false

  def test_a_game_with_nothing_to_step_keeps_no_count
    assert_nil plan_of(program_with).shape_step
    refute_nil plan_of(program_with(vibrato: { depth: 8, speed: 4 })).shape_step
    refute_nil plan_of(program_with(duty: %i[eighth half])).shape_step
  end

  def test_a_slide_keeps_a_count_only_where_the_player_steps_it
    step = plan_of(program_with(slide_down: { every: 4, shift: 5 })).shape_step

    assert_equal counts_slides?, !step.nil?, "a count for a slide"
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
