# frozen_string_literal: true

require "test_helper"
require "ruby_snes_emulator"
require "stringio"
require "tmpdir"

# The console sends a pass's sound requests in turns, inside the vertical blank, and waits there
# for the sound unit to take each. With the sound program busy, that wait held the picture's copies
# up past the blank and the game lost frames. So a blank that comes while the game waits sends the
# first turn only, and the rest go once the pass's copies are made (Runtime::SoundProgram, "### A
# blank's turns, the first now"). The sound unit holds a wake whose tick falls between them, so a
# pass's requests are still heard at one wake.
class TestSNESSplitSend < Minitest::Test
  SCALE = %i[C4 D4 E4 F4 G4 A4 B4 C5].freeze

  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  LINE = 1364 # a line's master clocks
  FRAMES = 500
  SETTLING = 60 # the first passes set the screen up

  CHORDS = [%i[C4 E4 G4 C5], %i[E4 G4 C5 E5], %i[G3 B3 D4 G4], %i[C3 C3 G3 G3]].freeze

  # Four recorded parts with shapes, the busiest a wake gets, a box painted every pass, and every
  # +every+ passes two turns: an effect of each word of asks, so the blank sends one and leaves the
  # other. From pass +tall_from+, where given, the box is too big for one blank. No pass from
  # +asks_until+ on asks.
  private def game(every: 3, tall_from: nil, tall: 32, asks_until: FRAMES)
    shape = { decay: 0.1, sustain: 0.5, release: 0.05 }
    parts = CHORDS.map do |keys|
      notes = keys.each_with_index.map { |key, at| Score::Note.new(at: at * 24, key: key, length: 20) }
      Score::Part.new(plays: :pluck, envelope: shape, notes: notes)
    end
    tune = Score.new(tempo: 120, ticks_per_beat: 24, length: 96, priority: 5, parts: parts)
    effects = (0...17).to_h do |n|
      notes = [Score::Note.new(at: 0, key: SCALE[n % SCALE.size], length: 4)]
      [:"e#{n}", Score.new(tempo: 150, ticks_per_beat: 24, length: 6, plays_once: true,
                           parts: [Score::Part.new(notes: notes)])]
    end
    VBlank.game("SPLIT SEND", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 133)
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      fx = sound_effects :sfx, effects
      music = songs :music, [tune]
      count = var(:count, 0)
      side = var(:side, 0)
      game_loop do
        music.play 0 if count == 2
        if count % every == 1 % every && count < asks_until
          fx.play :e0
          fx.play :e16
        end
        side = 1 - side
        if tall_from && count >= tall_from
          fill_rect 0, 0, 240, tall, :red if side == 0
          fill_rect 0, 0, 240, tall, :blue if side == 1
        else
          fill_rect 0, 0, 240, 8, :red if side == 0
          fill_rect 0, 0, 240, 8, :blue if side == 1
        end
        count = count + 1
        wait_vblank
      end
    end
  end

  # A run's stamps and effects' wakes, read by a test.
  module SoundSends
    def sound_stamps = stamps

    # The wake that made each start of effect +name+, oldest first.
    def wakes_starting(name) = spc_entry_wakes.filter_map { |wake, entry| wake if entry == [:sound_effect, name] }
  end

  class CheckedSends < SNES::CheckedRun
    include SoundSends
  end

  class PlayedSends < SNES::HeadlessRun
    include SoundSends
  end

  private def sends(run = CheckedSends, **settings)
    run.new.tap { |played| played.run(game(**settings).program(console: :snes), frames: FRAMES) }
  end

  # The cartridge played: each blank interrupt's length in master clocks, and the passes shown
  # against the blanks that came.
  private def played
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "split.sfc")
      rom.write(path)
      core = RubySNESEmulator::Core.new(path)
      code = rom.built.code
      core.log_arrivals_at(code.fetch("rt_vblank_interrupt"), code.fetch("rt_vblank_work_done"),
                           code.fetch("rt_wait_vblank_shown"))
      core.take_arrivals
      arrivals = []
      FRAMES.times do
        core.run_frame
        arrivals.concat(core.take_arrivals[1])
      end
      core.destroy
      lengths_and_shown(arrivals)
    end
  end

  private def lengths_and_shown(arrivals)
    lengths = []
    started = nil
    arrivals.each do |arrival|
      case arrival.which
      when 0 then started = arrival.master_clocks
      when 1 then lengths << arrival.master_clocks - started if started
      end
    end
    after = arrivals.select { |arrival| arrival.which.zero? }.drop(SETTLING).first.master_clocks
    shown = arrivals.count { |arrival| arrival.which == 2 && arrival.master_clocks > after }
    blanks = arrivals.count { |arrival| arrival.which.zero? && arrival.master_clocks > after }
    [lengths.drop(SETTLING), shown, blanks]
  end

  def test_the_blank_is_not_held_by_the_later_turns_of_a_pass
    lengths, shown, blanks = played

    assert_operator lengths.max, :<=, 4 * LINE, "the longest blank interrupt, in master clocks"
    assert_operator shown, :>=, blanks - 1, "every pass is shown in its frame"
  end

  # A program that takes TURN_MORE as nothing: a wake whose tick falls between a pass's turns
  # hears only the first.
  module NoHold
    # Loads nought where the program's assembly loads whether more turns follow.
    module LoadsNought
      def mov(target, source)
        source = imm(0) if source == direct(SNES::Runtime::SoundProgram::TURN_MORE_HELD)
        super(target, source)
      end
    end

    def emit_turn_taken(spc)
      spc.singleton_class.prepend(LoadsNought) if Thread.current[:snes_no_hold]
      super
    end
  end
  SNES::Runtime::SoundProgram.singleton_class.prepend(NoHold)

  # Makes a blank land at a chosen place in rt_spc_rest, between its look at the turns left and
  # their send, by waiting there for one.
  module BlankLands
    module BeforeSend
      attr_accessor :memory

      def jsr(target)
        if @memory
          BlankLands.emit_wait(self, @memory)
          @memory = nil
        end
        super
      end
    end

    def self.emit_wait(asm, memory)
      vblank = asm.abs(memory[SNES::Runtime::Frame::VBLANK])
      asm.stz(vblank)
      asm.label("test blank lands")
      asm.lda(vblank)
      asm.beq("test blank lands")
    end

    def emit_busy(asm, memory, named = "rt_spc_free")
      place = named == "rt_spc_rest_free" && Thread.current[:snes_blank_lands]
      return super unless place

      BlankLands.emit_wait(asm, memory) if place == :before_claim
      super
      BlankLands.emit_wait(asm, memory) if place == :after_claim
      return unless place == :before_send

      asm.singleton_class.prepend(BeforeSend)
      asm.memory = memory
    end
  end
  SNES::Runtime::SoundProgram.singleton_class.prepend(BlankLands)

  ASKING_PASSES = 5 # passes that ask, one in every ASKS_APART
  ASKS_APART = 40

  private def assert_each_ask_plays_once(place)
    Thread.current[:snes_blank_lands] = place
    run = sends(PlayedSends, every: ASKS_APART, asks_until: ASKS_APART * ASKING_PASSES)
    starts = %i[sfx.e0 sfx.e16].map { |name| run.wakes_starting(name).size }

    assert_equal [ASKING_PASSES, ASKING_PASSES], starts, "how often each effect asked started"
  ensure
    Thread.current[:snes_blank_lands] = nil
  end

  def test_a_blank_before_the_rest_claims_the_mailboxes_sends_nothing_twice
    assert_each_ask_plays_once(:before_claim)
  end

  def test_a_blank_after_the_rest_claims_the_mailboxes_sends_nothing_twice
    assert_each_ask_plays_once(:after_claim)
  end

  def test_a_blank_just_before_the_rest_is_sent_sends_nothing_twice
    assert_each_ask_plays_once(:before_send)
  end

  # The logs agree with the interpreter's over a run whose blanks leave turns for after the copies.
  def test_split_sends_agree_with_the_interpreter
    run = sends(every: 1)
    stamps = run.sound_stamps

    assert_operator (1..stamps.blanks_seen).count { |blank| stamps.words_split?(blank) }, :>, 100
  end

  # A box that keeps the copies going long after the first turn: ticks fall between a pass's turns,
  # two wakes running among them. Each such wake waits for the last turn, and the two effects a
  # pass asks together start at one wake.
  def test_a_tick_between_the_turns_is_heard_at_one_wake
    run = sends(PlayedSends, every: 1, tall_from: 30, tall: 14)
    stamps = run.sound_stamps
    split = (1...stamps.blanks_seen).select { |blank| stamps.words_split?(blank) }
    held = (1..stamps.ticks_seen).select do |wake|
      at = stamps.tick_moment(wake)
      split.any? { |blank| (span = stamps.words_span(blank)) && span.first < at && at < span.last }
    end

    assert_operator held.size, :>, 10, "no tick fell between a pass's turns, so nothing was held"
    assert held.each_cons(2).any? { |first, second| second == first + 1 }, "two wakes held running: #{held.first(10)}"
    assert_equal run.wakes_starting(:"sfx.e0"), run.wakes_starting(:"sfx.e16")
  end

  # A box too big for one blank: the pass's further turns go as the first blank ends, before the
  # next blank. Played and not checked: a long pass differs from the interpreter's on its own, with
  # or without this.
  def test_turns_go_at_the_first_blanks_end_where_the_copies_take_several
    run = sends(PlayedSends, every: 1, tall_from: 30)
    stamps = run.sound_stamps
    split = (1...stamps.blanks_seen).select { |blank| stamps.words_split?(blank) }

    assert_operator split.size, :>, 10, "the game's passes send two turns"
    split.each { |blank| assert stamps.words_sent_within_blank_work?(blank), "blank #{blank}'s turns went before the next blank" }
    assert_equal run.wakes_starting(:"sfx.e0"), run.wakes_starting(:"sfx.e16")
  end

  def test_a_program_that_holds_no_wake_splits_a_passs_asks
    Thread.current[:snes_no_hold] = true
    run = sends(PlayedSends, every: 1, tall_from: 30, tall: 14)

    refute_equal run.wakes_starting(:"sfx.e0"), run.wakes_starting(:"sfx.e16")
  ensure
    Thread.current[:snes_no_hold] = nil
  end
end
