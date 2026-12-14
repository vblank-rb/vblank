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

  # A step taken once a frame, from power-on, counting in a field of the part.
  def steps_once_a_frame
    @steps = 0
    @build.once_a_frame { @steps += 1 }
  end

  # A step taken on every tick of a timer the method makes, counting in a field of the part.
  def steps_on_tick(name)
    @steps = 0
    @build.timer(name, per_second: 120).on_tick { @steps += 1 }
  end

  # The same steps counted in a local of the method, which the method gives back.
  def steps_once_a_frame_in_a_local
    steps = 0
    @build.once_a_frame { steps += 1 }
    steps
  end

  def steps_on_tick_in_a_local(name)
    steps = 0
    @build.timer(name, per_second: 120).on_tick { steps += 1 }
    steps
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
  # The steps after four passes of a step once a frame, written in the game or in a part method.
  private def steps_once_a_frame_after_passes(bare:)
    program = VBlank.game("FRAMES", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      part = MenuPickPart.new(self)
      steps = 0
      if bare
        once_a_frame { steps += 1 }
      else
        part.steps_once_a_frame
      end
      taken = 0
      game_loop { taken = bare ? steps : part.steps }
    end.program(console: game_console)
    player = game_player
    player.run(program, frames: 4)
    player[:taken]
  end

  # The same for a timer's tick.
  private def steps_on_tick_after_passes(bare:)
    program = VBlank.game("TICKS", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      part = MenuPickPart.new(self)
      steps = 0
      if bare
        timer(:bare_timer, per_second: 120).on_tick { steps += 1 }
      else
        part.steps_on_tick(:part_timer)
      end
      taken = 0
      game_loop { taken = bare ? steps : part.steps }
    end.program(console: game_console)
    player = game_player
    player.run(program, frames: 4)
    player[:taken]
  end

  def test_a_step_once_a_frame_in_a_parts_method_steps_as_the_bare_verb_does
    bare = steps_once_a_frame_after_passes(bare: true)

    assert_operator bare, :>, 1
    assert_equal bare, steps_once_a_frame_after_passes(bare: false)
  end

  def test_a_step_on_a_timers_tick_in_a_parts_method_steps_as_the_bare_verb_does
    bare = steps_on_tick_after_passes(bare: true)

    assert_operator bare, :>, 1
    assert_equal bare, steps_on_tick_after_passes(bare: false)
  end
  # The steps after four passes of a count kept in a local of the part's method.
  private def steps_in_a_local_after_passes(verb)
    program = VBlank.game("LOCALS", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      part = MenuPickPart.new(self)
      steps = 0
      if verb == :bare_frame
        once_a_frame { steps += 1 }
      elsif verb == :bare_tick
        timer(:bare_timer, per_second: 120).on_tick { steps += 1 }
      elsif verb == :part_frame
        steps = part.steps_once_a_frame_in_a_local
      else
        steps = part.steps_on_tick_in_a_local(:part_timer)
      end
      taken = 0
      game_loop { taken = steps }
    end.program(console: game_console)
    player = game_player
    player.run(program, frames: 4)
    player[:taken]
  end

  # A method gives back the number its local held as it ended, 0 here, and the steps the block
  # takes later count in the method's own local: in Ruby the game's name keeps the 0. Written in
  # the game, the same count is the game's own local, which the block steps.
  def test_a_count_a_parts_method_gives_back_from_its_local_stays_what_it_was
    assert_operator steps_in_a_local_after_passes(:bare_frame), :>, 1
    assert_equal 0, steps_in_a_local_after_passes(:part_frame)
  end

  def test_a_count_a_parts_method_gives_back_from_a_timers_local_stays_what_it_was
    assert_operator steps_in_a_local_after_passes(:bare_tick), :>, 1
    assert_equal 0, steps_in_a_local_after_passes(:part_tick)
  end
end
