# frozen_string_literal: true

require "test_helper"
require "lowering/gba/vblank/ir/backends/gba/test_late_row_feed"

# Where the screen's interrupt and the game's wake fall, held where a test wants them. Another
# interrupt that runs long (a sound mix, a timer's handler) can leave the screen's one answered part
# way down a picture, where the rows' engine can no longer be started from the top; and a handler
# that runs long leaves the game's wait woken in the picture.
class TestLateRowFeedHeldUp < Minitest::Test
  include CompiledProgram
  include LateRowFeedGames

  runs_on_the_main_ractor! # the holds stand in for methods of the lowering while it builds

  GBA = VBlank::IR::Backends::GBA
  HELD_TO_LINE = 60
  BELOW_HELD_LINE = (61...160)
  LAST_PICTURE_LINE = 159
  EVERY_ROW = (0...160)
  HBLANK_FLAG = 0x2 # of DISPSTAT
  DELAY_STEPS = 128       # waits in a sweep, each longer than the last by
  DELAY_STEP_CYCLES = 16  # this many, so the sweep spans more than a line's 1232
  BELOW_SWEPT_LINES = (64...160)

  # Code that waits, in a handler, for the display to reach +line+ and, with +hblank+, for that
  # line's pause after it.
  module Hold
    # Count the run in the word at +counter+, and go to +skip+ unless the count is a whole number
    # of +every+, a power of two.
    def self.emit_unless_counted(emitter, counter, every, skip)
      emitter.emit(GBA::ASM.load_immediate(GBA::TMP, counter))
      emitter.emit(GBA::ASM.ldr(GBA::ACC, GBA::TMP))
      emitter.emit(GBA::ASM.add_imm(GBA::ACC, GBA::ACC, 1))
      emitter.emit(GBA::ASM.str(GBA::ACC, GBA::TMP))
      emitter.emit(GBA::ASM.tst_imm(GBA::ACC, every - 1))
      emitter.emit_branch(:bcond, skip, cond: :ne)
    end

    # Go to +skip+ unless the display is on +line+.
    def self.emit_unless_on_line(emitter, line, skip)
      emitter.emit(GBA::ASM.load_immediate(GBA::TMP, VBlank::Console::Hardware::REG_VCOUNT))
      emitter.emit(GBA::ASM.load_halfword(GBA::ACC, GBA::TMP))
      emitter.emit(GBA::ASM.cmp_imm(GBA::ACC, line))
      emitter.emit_branch(:bcond, skip, cond: :ne)
    end

    # Wait a little longer each time round: nothing, then DELAY_STEP_CYCLES, and so on up to
    # +steps+ of them (a power of two) and from nothing again, counted in the word at +counter+.
    # The console's last timer counts the cycles, so the wait is the same length wherever this
    # code is placed.
    def self.emit_swept_wait(emitter, counter, steps)
      emitter.emit(GBA::ASM.load_immediate(GBA::TMP, counter))
      emitter.emit(GBA::ASM.ldr(GBA::ACC, GBA::TMP))
      emitter.emit(GBA::ASM.add_imm(GBA::ACC, GBA::ACC, 1))
      emitter.emit(GBA::ASM.str(GBA::ACC, GBA::TMP))
      emitter.emit(GBA::ASM.and_imm(GBA::ACC, GBA::ACC, steps - 1))
      emitter.emit(GBA::ASM.lsl_imm(GBA::ACC, GBA::ACC, Math.log2(DELAY_STEP_CYCLES).to_i))
      emit_restart_timer(emitter)
      top = emitter.gensym
      emitter.place_label(top)
      emitter.emit(GBA::ASM.load_halfword(GBA::SPARE, GBA::TMP))
      emitter.emit(GBA::ASM.cmp_reg(GBA::SPARE, GBA::ACC))
      emitter.emit_branch(:bcond, top, cond: :lt)
    end

    # Start the console's last timer from nothing, a count a cycle, and leave its address in TMP.
    def self.emit_restart_timer(emitter)
      emitter.emit(GBA::ASM.load_immediate(GBA::TMP, VBlank::Console::Hardware::REG_TM3CNT_L))
      [0, VBlank::Console::Hardware::TIMER_ENABLE << 16].each do |control|
        emitter.emit(GBA::ASM.load_immediate(GBA::SPARE, control))
        emitter.emit(GBA::ASM.str(GBA::SPARE, GBA::TMP))
      end
    end

    def self.emit_until(emitter, line, hblank: false)
      top = emitter.gensym
      emitter.place_label(top)
      emitter.emit(GBA::ASM.load_immediate(GBA::TMP, VBlank::Console::Hardware::REG_VCOUNT))
      emitter.emit(GBA::ASM.load_halfword(GBA::ACC, GBA::TMP))
      emitter.emit(GBA::ASM.cmp_imm(GBA::ACC, line))
      emitter.emit_branch(:bcond, top, cond: :ne)
      return unless hblank

      pause = emitter.gensym
      emitter.place_label(pause)
      emitter.emit(GBA::ASM.load_immediate(GBA::TMP, VBlank::Console::Hardware::REG_DISPSTAT))
      emitter.emit(GBA::ASM.load_halfword(GBA::ACC, GBA::TMP))
      emitter.emit(GBA::ASM.tst_imm(GBA::ACC, HBLANK_FLAG))
      emitter.emit_branch(:bcond, pause, cond: :eq)
    end
  end

  # A blank's handler waits before it starts the rows again: every one, or one in every +every+.
  # With +sweep+, it then waits one of that many lengths, each in turn. Switched on per thread, so
  # every other build in the process is left as it is.
  module HeldBlank
    private def emit_frame_count
      super
      line, hblank, every, sweep = Thread.current[:gba_blank_held_to]
      return unless line

      skip = @emit.gensym
      Hold.emit_unless_counted(@emit, @primitives.var_addr(:_test_blanks), every, skip) if every
      Hold.emit_until(@emit, line, hblank: hblank)
      Hold.emit_swept_wait(@emit, @primitives.var_addr(:_test_delay), sweep) if sweep
      @emit.place_label(skip)
    end
  end
  GBA.prepend(HeldBlank)

  # A blank's handler waits once it has started the rows again, so the game wakes that late:
  # every one, or those answered on line +answered_on+, which then run on past the next blank.
  module HeldWake
    def emit_rearm_row_feeds
      super
      line, answered_on = Thread.current[:gba_wake_held_to]
      return unless line

      skip = @emitter.gensym
      Hold.emit_unless_on_line(@emitter, answered_on, skip) if answered_on
      Hold.emit_until(@emitter, line)
      @emitter.place_label(skip)
    end
  end
  GBA::Raster.prepend(HeldWake)

  # Every scene's arrival waits for a gap to start once all of it is up, just before the console
  # notes which scene is up.
  module HeldArrival
    def emit_once_on_arrival(marker, scene)
      super do
        yield
        next unless marker == :scenery && Thread.current[:gba_held_arrival]

        Hold.emit_until(@emitter, LateRowFeedGames::PICTURE_LINE)
        Hold.emit_until(@emitter, LateRowFeedGames::GAP_LINE)
      end
    end
  end
  GBA::SceneEntry.prepend(HeldArrival)

  def setup
    require_emulator!
  end

  def test_a_light_answered_late_shows_its_own_rows_below
    assert_held(:light, rows: BELOW_HELD_LINE, blank: [HELD_TO_LINE])
  end

  def test_a_bend_answered_late_shows_its_own_rows_below
    assert_held(:bend, rows: BELOW_HELD_LINE, blank: [HELD_TO_LINE])
  end

  # The line's number still names the finished line, and the engine's copy for it has been missed.
  def test_a_light_answered_late_in_a_lines_pause_shows_its_own_rows_below
    assert_held(:light, rows: BELOW_HELD_LINE, blank: [HELD_TO_LINE, true])
  end

  def test_a_bend_answered_late_in_a_lines_pause_shows_its_own_rows_below
    assert_held(:bend, rows: BELOW_HELD_LINE, blank: [HELD_TO_LINE, true])
  end

  # A blank answered part way down a picture, at each of the sweep's moments in turn. Some fall
  # where a line's pause starts while the engine is being started: nothing hears the copy that
  # pause asks for, unless the line is looked at again afterwards.
  def test_a_line_pause_that_starts_while_the_engine_is_started_costs_no_row
    wrong = wrong_rows_by_picture(:bend, rows: BELOW_SWEPT_LINES, pictures: DELAY_STEPS,
                                         blank: [HELD_TO_LINE, false, nil, DELAY_STEPS])

    assert_equal [0] * DELAY_STEPS, wrong, "rows #{BELOW_SWEPT_LINES} that differ, on each picture"
  end

  # A blank answered a whole picture late, on its last line, with a handler that then runs on past
  # the next blank, which is lost. The picture it was held through was drawn with nothing to
  # start the rows again. The one after is fed by what the late answer started, which must start
  # from the top, since the one copy still to come when it started was the last line's.
  def test_a_light_answered_on_the_last_line_of_a_picture_shows_the_next_one_whole
    assert_only_held_pictures_broken(:light)
  end

  def test_a_bend_answered_on_the_last_line_of_a_picture_shows_the_next_one_whole
    assert_only_held_pictures_broken(:bend)
  end

  def test_a_light_whose_wait_wakes_part_way_down_a_picture_leaves_that_picture_whole
    assert_held(:light, rows: EVERY_ROW, wake: [HELD_TO_LINE])
  end

  def test_a_bend_whose_wait_wakes_part_way_down_a_picture_leaves_that_picture_whole
    assert_held(:bend, rows: EVERY_ROW, wake: [HELD_TO_LINE])
  end

  # The picture after that gap is the arriving scene's, bent its own way. No frame is black: the
  # arriving scene's layers are all on before the wait.
  def test_a_gap_that_starts_as_a_scene_arrives_feeds_the_arriving_scenes_bend
    Thread.current[:gba_held_arrival] = true
    shown = shown_frames(fed_game(:scenes, late: 0), frames: 60, name: "ARRIVE")
    answers = interpreted_pictures(fed_game(:scenes, late: 0), shown.map(&:pass),
                                   period: LateRowFeedGames::SCENE_TURN * 2)

    assert_frames_show(answers, shown, "a gap that starts as a scene arrives")
    assert_equal 2, answers.uniq.size, "both scenes came up"
  ensure
    Thread.current[:gba_held_arrival] = nil
  end

  # +rows+ of eight pictures of a game that stands still, built with its blank's handler or its
  # wake held.
  private def assert_held(kind, rows:, blank: nil, wake: nil)
    wrong = wrong_rows_by_picture(kind, rows: rows, pictures: 8, blank: blank, wake: wake)

    assert_equal [0] * 8, wrong, "rows #{rows} that differ, on each picture"
  end

  # How many of +rows+ differ from the game's picture, on each of +pictures+ in turn.
  private def wrong_rows_by_picture(kind, rows:, pictures:, blank: nil, wake: nil)
    program = fed_game(kind, late: 0)
    answer = interpreted_picture(program, 2)
    reader = started_reader(held_rom(program, blank: blank, wake: wake))
    Array.new(pictures) do
      reader.step
      picture = reader.frame_gba
      rows.count { |row| row_of(picture, row) != row_of(answer, row) }
    end
  end

  # One blank in four is held, and counted, and the next is lost to it. The picture it is held
  # through, the first one shown once the count reaches a fourth, is broken and no other: not the
  # one after, shown with the count still standing there.
  private def assert_only_held_pictures_broken(kind)
    program = fed_game(kind, late: 0)
    answer = interpreted_picture(program, 2)
    reader = started_reader(held_rom(program, blank: [LAST_PICTURE_LINE, false, 4],
                                              wake: [LateRowFeedGames::GAP_LINE, LAST_PICTURE_LINE]))
    shown = Array.new(20) do
      reader.step
      [reader.var(:_test_blanks), reader.frame_gba == answer ? :whole : :broken]
    end
    counts = shown.map(&:first)
    expected = counts.each_with_index.map do |blanks, at|
      held_through = (blanks % 4).zero? && (at.zero? || counts[at - 1] != blanks)
      [blanks, held_through ? :broken : :whole]
    end

    assert_equal expected, shown, "[blanks counted, the picture] on each frame"
    assert_equal 4, shown.count { |_, picture| picture == :broken }, "holds in twenty pictures"
  end

  private def started_reader(rom)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 0, vars: rom.var_addresses)
    reader.step while reader.var(:pass) < 4
    reader
  end

  private def held_rom(program, blank:, wake:)
    Thread.current[:gba_blank_held_to] = blank
    Thread.current[:gba_wake_held_to] = wake
    assemble_rom(program, name: "HELD")
  ensure
    Thread.current[:gba_blank_held_to] = nil
    Thread.current[:gba_wake_held_to] = nil
  end
end
