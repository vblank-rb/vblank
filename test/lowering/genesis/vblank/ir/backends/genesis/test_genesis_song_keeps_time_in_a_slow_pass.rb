# frozen_string_literal: true

require "test_helper"
require "slow_pass_games"
require "stringio"
require "tmpdir"

# A song keeps its notes a frame (or its driver's wake) apart when one pass of the game takes three
# frames, in Genesis Plus GX. A console's own sound driver is run by its blank interrupt or by the
# sound processor's own timer, never by where the game's pass happens to end, so a pass that runs
# long must not bunch the notes of the frames it took.
#
# The notes are read off the sound chip's own write log (Core#take_sound_writes): the moment of each
# write that sets a square voice's pitch, which is what starts a note of this song, in frames of the
# console's clock. A build that played a slow pass's notes back to back at its end would show a gap
# of several frames and then gaps of a hundredth of one.
class TestGenesisSongKeepsTimeInASlowPass < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Driver = Runtime::ClockDriver
  Score = VBlank::Audio::Score

  FRAMES = 140
  PASSES = 120
  SLOW_PASS = 60
  SLOW_PASS_FRAMES = 3

  # The turns of the busy loop that make a pass of three frames: two and a half frames' worth, since
  # the pass's own work and its wait take the rest of the third.
  private def slow_turns = SlowPassGames.pass_turns(:genesis, 2.5).round

  # A song with a note on every tick, the notes alternating in pitch (the player writes a square
  # voice's pitch only where it changes, so each note is one write), at +ticks_a_second+ ticks a
  # second.
  private def song(ticks_a_second)
    notes = (0...8).map { |at| Score::Note.new(at: at, key: at.even? ? :C4 : :E4, length: 1) }
    Score.new(tempo: ticks_a_second * 60 / 24, ticks_per_beat: 24, length: 8, parts: [Score::Part.new(notes: notes)])
  end

  # The game: the song asked for on the second pass, one pass of three frames, and the passes
  # counted.
  # +timer+ is the driver's interrupts a second, or nil for a driver with no timer of its own, whose
  # song moves on a frame at a time.
  # +ask+ moves the song's request into the slow pass itself: :early, before its busy loop, or :late,
  # after it.
  private def game(timer:, turns: slow_turns, ask: nil, recording: false)
    tune = song(timer || 60)
    clip_pcm = (0...400).map { |index| ((index * 5) % 60) - 30 }
    proc do
      enable_sound
      sound_driver interrupts_per_second: timer if timer
      music = songs :music, [tune]
      clip = sample :clip, pcm: clip_pcm, rate: 8000 if recording
      count = var(:count, 0)
      work = var(:work, 0)
      game_loop do
        clip.play if recording && count == 5
        music.play 0 if count == 1 && ask.nil?
        music.play 0 if count == SLOW_PASS && ask == :early
        repeat(turns) { work += 3 } if count == SLOW_PASS
        music.play 0 if count == SLOW_PASS && ask == :late
        count = count + 1
        wait_vblank
      end
    end
  end

  private def program_of(timer:, ask: nil, recording: false)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval(&game(timer: timer, ask: ask, recording: recording))
    builder.finalize_program
    builder.program
  end

  Played = Data.define(:note_frames, :longest_pass)

  # The cartridge played for FRAMES frames: when each note began, in frames from power-on, and the
  # most frames the pass count stood still.
  private def played(timer:, z80: false)
    body = game(timer: timer) # its busy loop is measured on a build without the sound processor's driver
    build = -> { VBlank.build("SLOW SONG", console: :genesis, out: StringIO.new, err: StringIO.new, &body) }
    rom = z80 ? Driver.with_clock_driver_built(plays_songs: true, &build) : build.call
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.bin")
      rom.write(path)
      core = VBlank::Console.for(:genesis).open_core(path, save_dir: dir)
      begin
        core.take_sound_writes # starts the log
        at = rom.built.runtime
        passes = Array.new(FRAMES) do
          core.run_frame
          core.wram_read32(at.fetch(Runtime::Frame::PASSES))
        end
        _, writes = core.take_sound_writes(timed: true)
        pitches = writes.select { |chip, _, value, _| chip == :psg && (value & 0x90) == 0x80 }
        Played.new(note_frames: pitches.map { |*, clock| clock / frame_clock }, longest_pass: passes.chunk_while { |a, b| a == b }.map(&:size).max)
      ensure
        core.destroy
      end
    end
  end

  # The console's clock in a frame: a line of the picture is cycles_a_line, and a frame 262 of them.
  private def frame_clock = VBlank::Console.described(:genesis).cycles_a_line * Runtime::Wakes::LINES_A_FRAME.to_f

  # The frames between one note and the next, all along the run.
  private def gaps(played) = played.note_frames.each_cons(2).map { |first, second| second - first }

  # +period+ is the frames between two notes of the song when nothing is slow. A slow pass moves a
  # note no more than half a period from where it would be, and none comes twice.
  private def assert_notes_keep_time(played, period)
    assert_equal SLOW_PASS_FRAMES, played.longest_pass, "the busy pass takes three frames"
    assert_operator played.note_frames.size, :>=, 100
    gaps = gaps(played)

    assert_operator gaps.max, :<=, period * 1.5, "the longest wait between two notes, in frames: #{gaps.max.round(2)}"
    assert_operator gaps.min, :>=, period * 0.5, "the shortest wait between two notes, in frames: #{gaps.min.round(2)}"
  end

  # A driver with no timer plays a note a frame. Its ticks came back to back at the end of a slow
  # pass (a gap of three frames, then two of a hundredth of one).
  def test_a_song_on_the_frame_keeps_its_notes_a_frame_apart_through_a_pass_of_three_frames
    assert_notes_keep_time(played(timer: nil), 1.0)
  end

  # Held as the way the 68000's player on a timer keeps time, which is the way the 68000's blank and
  # line interrupts serve each wake whatever the pass is doing.
  def test_a_song_on_a_timer_served_by_the_68000_keeps_its_notes_a_wake_apart_through_a_pass_of_three_frames
    assert_notes_keep_time(played(timer: 50), 60.0 / 50)
  end

  # ...and as the sound processor's own timer does, which no pass of the 68000's can hold up.
  def test_a_song_on_a_timer_served_by_the_sound_processor_keeps_its_notes_a_wake_apart_through_a_pass_of_three_frames
    assert_notes_keep_time(played(timer: 50, z80: true), 60.0 / 50)
  end

  # The notes the cartridge made in the slow pass are the ones the interpreter made, in the same
  # order, pass for pass.
  def test_the_sound_log_of_a_driver_with_no_timer_is_the_interpreters_through_a_pass_of_three_frames
    run = Genesis::CheckedRun.new.run(program_of(timer: nil), frames: PASSES)

    assert_equal PASSES, run[:count]
  end

  # A song asked for in the slow pass is heard from the blank that ends the pass, whether the game
  # asked before the pass's long work or after it: the blanks in between move the sound that was
  # playing, which here is none. The interpreter stamps the request there
  # (IR::SoundTimeline#plain_stamp_frame), so the cartridge's log must be the same.
  def test_a_song_asked_for_early_in_a_pass_of_three_frames_starts_where_the_pass_ends
    run = Genesis::CheckedRun.new.run(program_of(timer: nil, ask: :early), frames: PASSES)

    assert_equal PASSES, run[:count]
  end

  def test_a_song_asked_for_late_in_a_pass_of_three_frames_starts_where_the_pass_ends
    run = Genesis::CheckedRun.new.run(program_of(timer: nil, ask: :late), frames: PASSES)

    assert_equal PASSES, run[:count]
  end

  # A game with a recording of its own keeps the old way: the recordings share the sound with the
  # sound processor, so a request is heard at the blank after the pass starts, not where it ends
  # (Runtime.reserve holds requests to the pass end only where no recording plays). The interpreter
  # stamps the request where the cartridge hears it, whichever way a pass of three frames asks.
  %i[early late].each do |ask|
    define_method(:"test_a_song_asked_for_#{ask}_in_a_pass_of_three_frames_is_heard_where_the_cartridge_of_a_game_with_a_recording_hears_it") do
      run = Genesis::CheckedRun.new.run(program_of(timer: nil, ask: ask, recording: true), frames: PASSES)

      assert_equal PASSES, run[:count]
    end
  end
end
