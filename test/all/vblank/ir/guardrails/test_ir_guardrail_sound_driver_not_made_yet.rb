# frozen_string_literal: true

require "test_helper"

# A sound driver's habit no console's cartridge makes yet is refused by name, on every console, and
# a request at a row in a game whose driver has no wakes is refused, rather than either playing
# other beats than the interpreter. Sound on the driver's timer is one: the interpreter and the C,
# JavaScript and Ruby builds play it on its exact moments, and the check is a cartridge build's
# alone.
class TestSoundDriverNotMadeYetGuardrail < Minitest::Test
  include VBlank::IR::Build

  Check = VBlank::IR::Guardrails::Checks::SoundDriverNotMadeYet
  Rows = VBlank::IR::Guardrails::Checks::RowWithoutWakes

  private def game(console, starts_on_tick: false, per_wake: nil, rows: nil, played: true, timer_rate: Rational(50), interrupt_rate: Rational(250, 3))
    effect = song(:"sfx.a", total_frames: 4, events: [[0, 880]], timer_rate: timer_rate, interrupt_rate: interrupt_rate,
                            starts_on_tick: starts_on_tick, effects_at_once: per_wake)
    asks = played ? [play_sound_effect(:sfx, which: 0, sent_after_rows: rows)] : []
    program(effect, sound_effect_list(:sfx, [:"sfx.a"]), *asks).tap do |made|
      made.console = console
    end
  end

  private def messages(program) = Check.new.detect(program).map(&:message)

  def test_the_dos_build_is_named_as_the_other_refusals_name_it
    message = Check.new.detect(game(:dos, starts_on_tick: true)).map(&:message).join

    assert_includes message, "built for DOS."
    assert_includes message, "the DOS build"
    refute_includes message, "DOS's"
  end

  # A sound program that walks one tick a wake plays a tempo faster than the wakes wrong, so a
  # build that does not walk every due tick (Console::Description#sound_walks_every_due_tick)
  # refuses it, and a tempo no faster than the wakes is still allowed.
  def test_a_tempo_faster_than_the_wakes_is_refused_where_the_program_walks_one_tick_a_wake
    %i[gba gbc snes genesis ps1 dos].each do |name|
      console = VBlank::Console.described(name)
      fast = messages(game(name, timer_rate: Rational(200), interrupt_rate: Rational(100))).join("\n")

      assert_empty messages(game(name, timer_rate: Rational(100), interrupt_rate: Rational(100))).grep(/faster/)
      if console.sound_walks_every_due_tick
        refute_match(/faster than the timer wakes/, fast, name.to_s)
      else
        assert_match(/ticks faster than the timer wakes/, fast, name.to_s)
      end
    end
  end

  # A song laid out in its own ticks is refused by its tick rates, and a `song` block, which walks a
  # tick a wake at most, never is.
  def test_a_song_faster_than_the_wakes_is_refused_and_a_song_block_is_not
    fast = song(:tune, total_frames: 4, events: [[0, 440]], interrupt_rate: Rational(60), laid_in_ticks: true,
                       tick_rate: Rational(240), tick_rates: [[0, Rational(240)]])
    slow = song(:tune, total_frames: 4, events: [[0, 440]], interrupt_rate: Rational(60), laid_in_ticks: true,
                       tick_rate: Rational(60), tick_rates: [[0, Rational(60)]])
    block = song(:tune, total_frames: 4, events: [[0, 440]], interrupt_rate: Rational(50))

    assert_match(/faster than the timer wakes/, messages(program(fast).tap { |made| made.console = :snes }).join)
    assert_empty messages(program(slow).tap { |made| made.console = :snes }).grep(/faster/)
    assert_empty messages(program(block).tap { |made| made.console = :snes }).grep(/faster/)
  end

  # One thing is wrong, so it is said once, with the numbers and what to change.
  def test_the_super_nintendo_says_a_fast_tempo_once_with_what_to_change
    fast = song(:"sfx.a", total_frames: 4, events: [[0, 880]], interrupt_rate: Rational(60), laid_in_ticks: true,
                          tick_rate: Rational(96), tick_rates: [[0, Rational(96)]])
    made = program(fast, sound_effect_list(:sfx, [:"sfx.a"]), play_sound_effect(:sfx, which: 0))
    made.console = :snes
    found = messages(made)

    assert_equal 1, found.size
    assert_match(/96 ticks a second/, found.first)
    assert_match(%r{Rational\(8000, 83\)}, found.first)
    refute_match(/can play that habit/, found.first)
  end

# The PlayStation walks 12 ticks in a wake and no more, the Genesis 14 (Console::Description#sound_most_ticks_a_wake).
  def test_a_song_with_more_ticks_between_wakes_than_the_console_walks_is_refused
    song_at = lambda do |rate|
      song(:tune, total_frames: 4, events: [[0, 440]], interrupt_rate: Rational(60), laid_in_ticks: true,
                  tick_rate: Rational(rate), tick_rates: [[0, Rational(rate)]])
    end
    refused = ->(rate, console) { messages(program(song_at.call(rate)).tap { |made| made.console = console }).join }

    assert_match(/more than 12 times between two wakes/, refused.call(780, :ps1))
    refute_match(/more than 12 times/, refused.call(720, :ps1))
    refute_match(/more than 12 times/, refused.call(1440, :gbc))
    assert_match(/more than 14 times between two wakes/, refused.call(900, :genesis))
    refute_match(/more than 14 times/, refused.call(840, :genesis))
  end

  # A fast tempo hides nothing else: each other reason for the refusal is said too.
  def test_the_super_nintendo_says_a_clock_change_beside_a_fast_tempo
    said = messages(fast_tempo_game(tempo: 240, clock_changes: true))

    assert_equal 2, said.length
    assert_match(/96 ticks a second/, said.join)
    assert_match(/sound_driver_clock/, said.join)
    refute_match(/can play that habit/, said.join)
  end

  def test_the_super_nintendo_says_a_tempo_change_beside_a_fast_tempo
    said = messages(fast_tempo_game(tempo: [[0, 100], [48, 240]]))

    assert_equal 1, said.length
    assert_match(/96 ticks a second/, said.first)
    assert_match(/changes its tempo/, said.first)
  end

  private def fast_tempo_game(tempo:, clock_changes: false)
    note = VBlank::Audio::Score::Note.new(at: 0, key: :A5, length: 1)
    tune = VBlank::Audio::Score.new(tempo: tempo, ticks_per_beat: 24, length: 96, parts: [VBlank::Audio::Score::Part.new(notes: [note])])
    VBlank.game("FAST", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 133)
      music = songs :music, [tune]
      game_loop do
        sound_driver_clock :timer if clock_changes
        music.play 0
        wait_vblank
      end
    end.program(console: :snes)
  end

  def test_sound_on_the_drivers_timer_is_refused_where_the_cartridge_does_not_make_it
    # The Super Nintendo's sound program makes it only in a game that asks for sound.
    findings = Check.new.detect(game(:snes, played: false))

    assert_equal 1, findings.length
    assert_predicate findings.first, :error?
    assert_match(/a timer \(`interrupts_per_second:`\)/, findings.first.message)
  end

  # The Genesis's build plays the timer's wakes on the 68000, and a request started where the game
  # asks beside them. The other habits are still refused.
  def test_genesis_makes_the_timer_and_a_request_where_the_game_asks
    assert_empty Check.new.detect(game(:genesis))

    now = game(:genesis).tap { |made| made.children << play_sound_effect(:sfx, which: 0, at_call: true) }

    assert_empty Check.new.detect(now)
    assert_match(/on_next_tick/, messages(game(:genesis, starts_on_tick: true)).join("\n"))
  end

  # The Advance's build plays the timer's wakes, effects keyed on a tick, ticks that silent music
  # stops and requests sent at a row. A request started where the game asks is not made beside them.
  def test_gba_makes_the_timer_and_its_habits_but_not_now
    assert_empty Check.new.detect(game(:gba))
    assert_empty Check.new.detect(game(:gba, starts_on_tick: true))
    assert_empty Check.new.detect(game(:gba, rows: 30))

    now = game(:gba).tap { |made| made.children << play_sound_effect(:sfx, which: 0, at_call: true) }

    assert_match(/now: true/, messages(now).join("\n"))
  end

  # A game need not name a timer to have one, so the refusal names what the author wrote,
  # `now:`, and no timer.
  def test_a_request_where_the_game_asks_is_refused_by_name_and_names_no_timer
    now = game(:gba).tap { |made| made.children << play_sound_effect(:sfx, which: 0, at_call: true) }
    said = messages(now)

    assert_equal 1, said.length
    assert_match(/now: true/, said.first)
    refute_match(/timer|interrupts_per_second/, said.first)
  end

  # The Super Nintendo's sound program takes a request where the game asks beside its timer.
  def test_snes_makes_a_request_where_the_game_asks
    now = game(:snes).tap { |made| made.children << play_sound_effect(:sfx, which: 0, at_call: true) }

    assert_empty Check.new.detect(now)
  end

  # The DOS build plays the timer's wakes and the cap on effects at once: its other habits are still
  # refused.
  def test_dos_makes_the_timer_and_the_cap_and_not_the_other_habits
    assert_empty Check.new.detect(game(:dos))
    assert_empty Check.new.detect(game(:dos, per_wake: 2))
    assert_match(/on_next_tick/, messages(game(:dos, starts_on_tick: true)).join("\n"))
    assert_match(/sent_after_rows/, messages(game(:dos, rows: 30)).join("\n"))
  end

  # The Game Boy Color's build plays the timer's wakes, effects keyed on a tick, ticks that silent
  # music stops and the cap on effects at once, beside recorded sound too.
  def test_gbc_makes_the_timer_and_its_habits
    assert_empty Check.new.detect(game(:gbc))
    assert_empty Check.new.detect(game(:gbc, starts_on_tick: true))
    assert_empty Check.new.detect(game(:gbc, rows: 30))
    assert_empty Check.new.detect(game(:gbc, per_wake: 2))
    assert_match(/past the frame's last line/, messages(game(:gbc, rows: 154)).join("\n"))

    recorded = game(:gbc).tap { |made| made.children << play_sample(:shout) }

    assert_empty Check.new.detect(recorded)

    bent = recorded.tap { |made| made.children << scroll_rows(:water, row: :row, offset: int(1)) }

    assert_match(/recorded sound.*rows scrolled apart/, messages(bent).join("\n"))
  end

  # The Color changes its driver's clock between the frame's pace and the timer. A recording's
  # samples have the one timer, so a game that does both is refused in plain words.
  def test_gbc_makes_a_clock_change_but_not_beside_recorded_sound
    changing = game(:gbc).tap { |made| made.children << sound_clock(true) }

    assert_empty Check.new.detect(changing)

    recorded = changing.tap { |made| made.children << play_sample(:shout) }

    assert_match(/clock that changes.*recorded sound/, messages(recorded).join("\n"))
  end

  # The Color's timer is set for at most 16 bits of counts, so a first wake after a change of the
  # clock is held to a wait the cartridge can count: longer is refused, shorter is let through.
  def test_gbc_refuses_a_first_wake_after_a_clock_change_that_is_longer_than_its_timer_counts
    far = game(:gbc).tap { |made| made.children << sound_clock(true, first_wake_after: 100) }
    near = game(:gbc).tap { |made| made.children << sound_clock(true, first_wake_after: 2) }

    assert_empty Check.new.detect(near)
    assert_match(/waits 100 seconds for its first wake.*`first_wake_after:`.*can count is 7\.99 seconds/m, messages(far).join("\n"))
  end

  # The Super Nintendo's cartridge plays every habit in a game its sound program plays; a game of
  # those habits that nothing asks for (so the program does not play it) is refused as on any
  # console.
  def test_snes_lets_through_a_game_its_sound_program_plays_and_refuses_one_it_does_not
    assert_empty Check.new.detect(game(:snes, starts_on_tick: true, rows: 30))

    unplayed = game(:snes, starts_on_tick: true, played: false)

    assert_match(/on_next_tick/, messages(unplayed).join("\n"))
  end

  # The Super Nintendo makes each habit, so its refusal names what keeps the game off the sound
  # program and does not say the habit is not made.
  def test_snes_names_what_keeps_the_game_off_the_sound_program
    text = messages(game(:snes, starts_on_tick: true, played: false)).join("\n")

    assert_match(/never asks for a song or a sound effect/, text)
    refute_match(/does not make that yet/, text)
  end

  # The PlayStation's build plays the timer's wakes, effects keyed on a tick, ticks that silent
  # music stops, requests sent at a row and the cap on effects at once.
  def test_ps1_makes_the_timer_and_its_habits
    assert_empty Check.new.detect(game(:ps1))
    assert_empty Check.new.detect(game(:ps1, starts_on_tick: true))
    assert_empty Check.new.detect(game(:ps1, rows: 30))
    assert_empty Check.new.detect(game(:ps1, per_wake: 2))
  end

  # `effects_at_once:` is a habit of the driver's wakes too, so a console whose cartridge does not
  # start effects a few a wake refuses it by name rather than starting every effect on the wake that
  # hears it.
  def test_effects_at_once_is_refused_where_the_cartridge_does_not_make_it
    %i[gba genesis].each do |console|
      assert_match(/effects_at_once/, messages(game(console, per_wake: 2)).join("\n"), console)
    end
  end

  def test_each_habit_is_refused_by_name
    assert_match(/on_next_tick/, messages(game(:genesis, starts_on_tick: true)).join("\n"))
    assert_match(/sent_after_rows/, messages(game(:genesis, rows: 30)).join("\n"))
  end

  def test_a_game_naming_no_timer_is_quiet
    assert_empty Check.new.detect(game(:gba, timer_rate: nil, interrupt_rate: nil))
  end

  def test_a_row_with_no_wakes_is_refused
    findings = Rows.new.detect(game(:gba, rows: 30, interrupt_rate: nil))

    assert_equal 1, findings.length
    assert_match(/interrupts_per_second/, findings.first.message)
    assert_empty Rows.new.detect(game(:gba, rows: 30))
  end
  # Built as the program a computer plays (`cartridge: false`), a game on the timer builds; built as
  # the Genesis's cartridge, one that keys its effects on a tick stops naming that habit.
  def test_only_a_cartridge_build_refuses_the_timer
    chime = VBlank::Audio::Score.new(tempo: 125, length: 2, plays_once: true, parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5)])])
    build = lambda do |cartridge, err|
      VBlank.build("TIMER", console: :genesis, cartridge: cartridge, out: StringIO.new, err: err) do
        enable_sound
        sound_driver interrupts_per_second: 100, effects_start: :on_next_tick
        effects = sound_effects :sfx, { chime: chime }
        game_loop do
          effects.play :chime
          wait_vblank
        end
      end
    end

    assert_equal :program, build.(false, StringIO.new).kind
    err = StringIO.new
    assert_raises(VBlank::StoppedByChecks) { build.(true, err) }
    assert_match(/on_next_tick/, err.string)
  end
end
