# frozen_string_literal: true

require "test_helper"

# A request sent at a screen row (`sent_after_rows:`) reaches the sound unit at that row of the frame, from
# the screen's own timed interrupt (fullsnes, "SNES Timing H/V Counters" and "SNES Interrupts": NMITIMEN's
# bit 5, VTIME), and not at the blank as a plain request does. Played in bsnes through SNES::CheckedRun, the
# sound program agrees with the interpreter's row stamp (Reference#row_stamp, SoundTimeline#row).
class TestSNESRowRequests < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  # Timer 0 on the sound unit counts 8000 a second, so a divider of 96 wakes 83 and a third a second.
  WAKES = Rational(8000, 96)

  private def chime(key)
    Score.new(tempo: 150, ticks_per_beat: 24, length: 4, plays_once: true,
              parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key), Score::Note.new(at: 1, key: :C5)])])
  end

  private def tune(key)
    Score.new(tempo: 125, ticks_per_beat: 24, length: 8,
              parts: [Score::Part.new(notes: (0...8).map { |at| Score::Note.new(at: at, key: key, length: 1) })])
  end

  # A game asking its effects, on each pass that +effects+ names, at the row given: { pass => [[effect, row]] }, and
  # its song on the pass +song+ names, { pass => row }.
  private def game(effects: {}, song: {}, plain_song: {})
    chimes = { low: chime(:C4), high: chime(:G5) }
    tunes = [tune(:C4), tune(:E4)]
    VBlank.game("ROW REQUESTS", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES
      list = sound_effects :sfx, chimes
      music = songs :music, tunes
      count = var(:count, 0)
      game_loop do
        effects.each do |pass, asks|
          asks.each { |name, row| list.play name, sent_after_rows: row if count == pass }
        end
        plain_song.each { |pass, index| music.play(index) if count == pass }
        song.each { |pass, row| music.play(pass.odd? ? 1 : 0, sent_after_rows: row) if count == pass }
        count.store! count + 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  private def on_the_sound_program?(program)
    SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS)
  end

  # A game that asks a sound effect at a row stays on the sound unit's program, instead of the console's
  # own player, and plays as the interpreter does for a row early in the frame and one late in it.
  def test_effects_sent_at_an_early_and_a_late_row_agree_with_the_interpreter
    program = game(effects: { 20 => [[:low, 10]], 60 => [[:high, 200]] })
    assert on_the_sound_program?(program), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 120)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 2
  end

  # Two rows in one pass, asked out of order, are each sent at their own row.
  def test_effects_asked_at_two_rows_in_one_pass_are_sent_in_row_order
    program = game(effects: { 20 => [[:low, 150], [:high, 30]] })
    assert on_the_sound_program?(program), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 120)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 2
  end

  # A song asked at a row starts as the interpreter's does.
  def test_a_song_sent_at_a_row_agrees_with_the_interpreter
    program = game(song: { 5 => 120 })
    assert on_the_sound_program?(program), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 120)

    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 1
  end

  # A song asked plainly and then at a row, in one pass: the plain request is stamped at the pass's end, after the
  # row's, so the interpreter plays the plain one last, and the cartridge must not let the row's take its place.
  def test_a_plain_song_asked_before_a_row_song_in_one_pass_still_plays_last
    program = game(plain_song: { 20 => 1 }, song: { 20 => 100 })
    assert on_the_sound_program?(program), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 120)

    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 1
  end

  # More requests held for a row than the sound player has room for stop the game in plain words: none goes out
  # early with no word.
  def test_more_row_requests_than_the_player_holds_stop_the_game_saying_so
    chimes = { low: chime(:C4) }
    program = VBlank.game("ROW OVERFLOW", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES
      list = sound_effects :sfx, chimes
      count = var(:count, 0)
      game_loop do
        repeat(12) { list.play :low, sent_after_rows: 200 } if count == 5
        count.store! count + 1
        wait_vblank
      end
    end.program(console: :snes)

    error = assert_raises(VBlank::IR::ProgramError) { SNES::HeadlessRun.new.run(program, frames: 30) }

    assert_match(/more than 8 .*at a screen row/, error.message)
  end

  # Room is made for as many requests as the game has places that ask at a row, past the usual eight.
  def test_the_player_holds_as_many_row_requests_as_the_game_asks_in_one_pass
    chimes = { low: chime(:C4) }
    program = VBlank.game("ROW MANY", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES
      list = sound_effects :sfx, chimes
      count = var(:count, 0)
      game_loop do
        if count == 5
          10.times { |i| list.play :low, sent_after_rows: 100 + i * 10 }
        end
        count.store! count + 1
        wait_vblank
      end
    end.program(console: :snes)

    run = SNES::CheckedRun.new.run(program, frames: 30)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 1
  end

  # The timed interrupt reads the line counter too (STAT78, SLHV, OPVCT), and a read of STAT78 sends the next
  # OPVCT read back to the low byte (fullsnes, "SNES PPU Timers and Status"). One that came between the pass's
  # two OPVCT reads would turn its second read into the low byte again. So the pass's read holds the interrupt
  # off from before STAT78 until after the second OPVCT, as PHP, SEI ... PLP.
  def test_the_pass_reads_the_line_counter_with_the_timed_interrupt_held_off
    asm = SNES::W65816.new("line")
    SNES::Runtime::Blank.emit_line_now(asm, guarded: true)
    bytes = asm.bytes.unpack("C*")
    php = 0x08
    sei = 0x78
    plp = 0x28
    rep_a = [0xC2, 0x20]
    stat78 = [0xAD, 0x3F, 0x21]
    opvct = [0xAD, 0x3D, 0x21]
    triples = bytes.each_cons(3).to_a

    assert_equal [php, sei], bytes.first(2)
    assert_equal [plp, *rep_a], bytes.last(3)
    assert_operator triples.index(stat78), :>, 1
    assert_operator triples.rindex(opvct), :<, bytes.size - 3
  end

  # A pass that asks +crowd+ effects plainly (two words of asks, whose publishing holds the sound unit's mailboxes
  # for a while) and one more at +row+.
  private def crowded_game(row, crowd: 24)
    keys = %i[C4 D4 E4 F4 G4 A4 B4 C5]
    asked = (0...crowd).map { |n| :"e#{n}" }
    chimes = asked.to_h { |name| [name, chime(keys[name.to_s[1..].to_i % keys.size])] }
    chimes[:late] = chime(:G5)
    VBlank.game("ROW BUSY", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES
      list = sound_effects :sfx, chimes
      count = var(:count, 0)
      game_loop do
        if count == 20
          list.play :late, sent_after_rows: row
          asked.each { |name| list.play name }
        end
        count.store! count + 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  # A row whose line comes while the pass holds the mailboxes (publishing its asks) is not sent over the pass's
  # words: the interrupt puts the request off and the pass goes on. The retry must leave the pass time to finish:
  # an interrupt that came back the very next line, taking longer than a line itself, left the pass none and the
  # game never ended the pass. Row 27 lands in the publishing of this pass (found by sweeping the rows).
  def test_a_row_that_comes_while_the_pass_sends_its_own_words_is_put_off_and_the_game_goes_on
    run = SNES::HeadlessRun.new
    SNES::EffectWakeCost.passing_over { run.run(crowded_game(27), frames: 40) } # 24 effects asked at once are over the tick

    assert_operator run.rows_deferred, :>, 0
    assert_equal 25, run.audio.count { |entry| entry.first == :sound_effect }
  end

  # A driver that keeps the last request hears only the last effect and the last song of those that reach it before a
  # wake (Reference::SoundProgram, REQUEST_SLOT_BY_KIND), the requests at a row among them, in the order of their
  # stamps: a row's is stamped inside its pass, so a plain request of the pass comes after it. Each pass here asks
  # its effects, a row's and a plain one, with a wake that hears one pass or two, and at rows early and late.
  private def keeping_game(asks:, tunes_asked: [])
    slow = ->(key) { Score.new(tempo: 30, ticks_per_beat: 24, length: 12, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key)])]) }
    chimes = { low: slow.(:C4), high: slow.(:G5), middle: slow.(:E5) }
    tunes = [:C4, :E4].map { |key| Score.new(tempo: 30, ticks_per_beat: 24, length: 8, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key, length: 2)])]) }
    VBlank.game("ROW KEEPS", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 250), keeps_last_request: true
      list = sound_effects :sfx, chimes
      music = songs :music, tunes
      count = var(:count, 0)
      game_loop do
        asks.each { |pass, name, row| list.play name, sent_after_rows: row if count == pass }
        tunes_asked.each { |pass, index, row| music.play index, sent_after_rows: row if count == pass }
        count.store! count + 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  def test_a_row_effect_and_a_plain_one_in_a_pass_keep_only_the_last_on_a_driver_that_keeps_it
    program = keeping_game(asks: [[10, :low, 50], [10, :high, nil], [20, :low, 200], [21, :middle, nil], [30, :high, 5],
                                  [30, :low, 240], [40, :middle, 120], [41, :low, 10], [41, :high, nil]])
    assert on_the_sound_program?(program), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 120)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 4
  end

  def test_a_row_song_and_a_plain_one_keep_only_the_last_on_a_driver_that_keeps_it
    program = keeping_game(asks: [], tunes_asked: [[10, 0, 60], [10, 1, nil], [30, 1, 200], [31, 0, nil], [50, 0, 20]])
    assert on_the_sound_program?(program), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 120)

    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 1
  end

  # A row whose moment falls within a timer count of a wake: the interpreter's wake and the cartridge's tick can
  # fall either side of the row's word. The wake before the row on the timeline is found late by the sound unit
  # (a tick is found when its program next reads the timer), after the word, so the cartridge takes the request
  # one wake before the interpreter does. The word's own moment, as the sound unit read it, says which was right.
  def test_a_row_close_to_a_wake_is_taken_in_by_the_wake_its_word_reached
    program = game(effects: { 21 => [[:low, 160]] })

    run = SNES::CheckedRun.new.run(program, frames: 34)

    assert_equal 1, run.audio.count { |entry| entry.first == :sound_effect }
  end

  # The same for a song, whose first note sounds a wake after the wake that takes the request in. The song's word
  # is a command of three writes, not four, which the checker reads too.
  def test_a_row_song_close_to_a_wake_is_taken_in_by_the_wake_its_word_reached
    program = game(song: { 21 => 160 })

    run = SNES::CheckedRun.new.run(program, frames: 34)

    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 1
  end

  # A game that names no row builds with no row code at all.
  def test_a_game_with_no_row_requests_has_no_row_state
    program = game(effects: { 20 => [[:low, nil]] })

    assert on_the_sound_program?(program)
    refute SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundRows::HELD_COUNT)
  end
end
