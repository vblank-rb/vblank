# frozen_string_literal: true

require "test_helper"
require "stringio"

# What the sound program (SNES::Runtime::SoundProgram) costs on the Super Nintendo, measured in bsnes.
#
# A retail driver runs on the SPC700 and hears the game only through the four mailboxes, so the
# main processor's share of the sound is a write of a few bytes to them for what the pass asked
# (fullsnes, "SNES APU Main CPU Communication Port"). The budget is the design's (sound on the sound
# program's own clock, section 4.3): at most one line a frame with nothing asked (the frame mark),
# and one more mailbox turn for each turn the pass's asks take. The asks of eight effects take one
# turn, and a game on the program has at most eight (Lowering::Sound::PROGRAM_EFFECTS_MOST).
#
# On the sound unit, a note's key-on is written within 149 samples of its wake, the latest the
# retail driver the design was measured against took, whatever the effects asked at that wake.
class TestSNESSoundProgramCost < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  LINE_CLOCKS = 1364
  FRAME_CLOCKS = 262 * LINE_CLOCKS
  MARK_BUDGET = LINE_CLOCKS # the frame mark, with nothing asked
  TURN_BUDGET = LINE_CLOCKS # each mailbox turn of the asks, the sound unit answering at once
  KEY_ON_SAMPLES = 149
  KEY_ON = 0x4C
  PORT_ZERO = 0x2140

  def test_the_frame_mark_costs_at_most_a_line_a_frame
    assert_operator sound_clocks(0, 0), :<=, MARK_BUDGET, "with nothing asked"
  end

  # The pass's end makes its requests the next mark's (rt_spc_publish), a copy of a few words: at most
  # a line with nothing asked, and a turn's budget more for the word of asks of a pass that asked.
  def test_the_pass_end_publishes_its_requests_in_at_most_a_line_and_a_turn
    { [0, 0] => 0, [4, 4] => 1 }.each do |(plain, grouped), turns|
      cost = sound_clocks(plain, grouped, /\Art_spc_publish/)
      assert_operator cost, :<=, LINE_CLOCKS + (turns * TURN_BUDGET),
                      "#{plain} of no group and #{grouped} in groups asked a pass: #{cost.round} master clocks"
    end
  end

  # Asked every pass, [of no group, in groups of two priorities] => the mailbox turns they take: one
  # effect, eight of no group, eight in four groups, and four of each.
  ASKED = { [1, 0] => 1, [8, 0] => 1, [0, 8] => 1, [4, 4] => 1 }.freeze

  def test_the_asks_cost_a_mailbox_turn_for_each_eight_effects
    ASKED.each do |(plain, grouped), turns|
      cost = sound_clocks(plain, grouped)
      assert_operator cost, :<=, MARK_BUDGET + (turns * TURN_BUDGET),
                      "#{plain} of no group and #{grouped} in groups asked a pass cost #{cost.round} master clocks"
    end
  end

  # Every effect of a game of eight asked in one pass, all started in the one wake, and the song's
  # notes beside them: each key-on of a wake within KEY_ON_SAMPLES of the console's first word to the
  # sound unit at that blank.
  def test_a_key_on_is_written_soon_after_its_wake_with_every_effect_asked
    rom = game(8, 0, every: 4).build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    lateness = VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      Array.new(60) { key_on_lateness(probe.step.sound_writes) }.compact
    end

    refute_empty lateness, "the wakes key notes on"
    assert_operator lateness.max, :<=, KEY_ON_SAMPLES, "samples from each blank's first word to its last key-on: #{lateness.map(&:to_i).inspect}"
  end

  private

  # One note of +key+, as an effect with +settings+.
  def one(key, **settings) = Score.new(tempo: 150, **settings, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key)])])

  # A song, +plain+ effects of no group and +grouped+ in groups of two priorities, all of them asked
  # every +every+ passes; with none, one effect never asked.
  def game(plain, grouped, every: 1)
    effects = (0...plain).to_h { |n| [:"e#{n}", one(:C5)] }
    grouped.times { |n| effects[:"g#{n}"] = one(:E5, group: :"grp#{n / 2}", priority: 1 + (n % 2), length: 12) }
    asked = effects.keys
    effects[:quiet] = one(:G5) if effects.empty?
    VBlank.game("ASK COST", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 900
        voice(:lead) { 8.times { |i| note(i.even? ? :C5 : :E5, :sixteenth) } }
      end
      sfx = sound_effects :sfx, effects
      play_song :tune
      pass = var :pass, 0
      game_loop do
        pass += 1
        asked.each { |name| sfx.play name } if pass % every == 0
      end
    end
  end

  # The master clocks a frame the blank's sound work takes: the frame mark, with the asks it sends
  # (SNESProfiler, each routine's share of the frames measured); or the routines +named+ match.
  def sound_clocks(plain, grouped, named = /\Art_spc_(frame_mark|mark|asks_sent)/)
    rom = game(plain, grouped).build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    assert rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    readings = rom.profile(out: StringIO.new, settle: 10, frames: 120).runtime
    readings.select { |row| row.routine.to_s.match?(named) }.sum { |row| row.share * FRAME_CLOCKS }
  end

  # The samples from the first write to a mailbox in one frame's writes to the last key-on after it,
  # or nil for a frame that keys nothing on.
  def key_on_lateness(writes)
    first = writes.find { |write| write.chip == :port && write.address == PORT_ZERO }
    return unless first

    keyed = writes.select { |write| write.chip == :dsp && write.address == KEY_ON && write.value.positive? && write.sample >= first.sample }
    keyed.map { |write| write.sample - first.sample }.max
  end
end
