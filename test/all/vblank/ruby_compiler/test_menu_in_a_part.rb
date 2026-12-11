# frozen_string_literal: true

require "test_helper"

# A part that holds the game's builder, as game code the compiler walks where a game calls it.
class MenuPickPart
  def initialize(build)
    @build = build
  end

  attr_reader :steps

  # A step taken once a pass from when it starts, counting in a field of the part. A job is made
  # once, so a game calls this while setting up.
  def steps_each_pass(name)
    @steps = 0
    @build.each_pass(name) { |_job| @steps += 1 }.start
  end

  # A row picked with A: 1 on the pass the press picks it, and 0 on the others.
  def picks_by_menu(name)
    picks = 0
    @build.menu(name, at: [40, 40], press: :a) { |rows| rows.item("GO") { picks += 1 } }
    picks
  end
end

# A menu row picked, or a job started, from a part's method counts as the same verb written in
# the game.
class TestMenuInAPart < Minitest::Test
  # The steps a job has taken after four passes, started in the game's own code or in a part's.
  private def steps_after_passes(bare:)
    program = VBlank.game("STEPS", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      part = MenuPickPart.new(self)
      steps = 0
      if bare
        each_pass(:bare_job) { |_job| steps += 1 }.start
      else
        part.steps_each_pass(:part_job)
      end
      taken = 0
      game_loop { taken = bare ? steps : part.steps }
    end.program(console: game_console)
    player = game_player
    player.run(program, frames: 4)
    player[:taken]
  end

  def test_a_job_started_in_a_parts_method_steps_as_the_bare_verb_does
    bare = steps_after_passes(bare: true)

    assert_equal 5, bare, "one step as it starts, and one for each of four passes"
    assert_equal bare, steps_after_passes(bare: false)
  end

  # The picks each pass of a compiled game reports, with A held from the start.
  private def picks_each_pass(bare:)
    program = VBlank.game("PICKS", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      part = MenuPickPart.new(self)
      last = 0
      game_loop do
        if bare
          picks = 0
          menu(:bare_menu, at: [40, 40], press: :a) { |rows| rows.item("GO") { picks += 1 } }
          last = picks
        else
          last = part.picks_by_menu(:part_menu)
        end
      end
    end.program(console: game_console)
    seen = []
    player = game_player
    player.hold(:a)
    player.each_vblank { seen << player[:last] }
    player.run(program, frames: 4)
    seen
  end

  def test_a_menu_row_picked_in_a_parts_method_counts_as_the_bare_verb_does
    bare = picks_each_pass(bare: true)

    assert_equal [0, 1, 0, 0], bare, "one on the pass the press picks the row, none on the others"
    assert_equal bare, picks_each_pass(bare: false)
  end
end
