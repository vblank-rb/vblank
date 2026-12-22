# frozen_string_literal: true

require "test_helper"

# How deep the song player's calls (Runtime::ClockPlayer) take the Z80's stack. The stack grows
# down from ClockPlayer::STACK_TOP, and below the room it has sits the instrument copy
# (ClockPlayer::PATCH_BUFFER), so a
# call deeper than the room would overwrite it with no error anywhere. The Z80's own
# interrupt does not push: the
# driver polls the chip's timer from its main loop (Runtime::ClockDriver).
#
# The depth is measured, not counted: the stack's room is filled with bytes no push would write
# (each byte its own address, scrambled), a song with every kind of part the player plays is played,
# and the lowest byte that was changed is where the stack got to. The counted answer, from the
# instruction lengths, is the longest chain of calls the player makes (each CALL pushes two bytes):
# :song_tick, :song_frame, :part_step, :part_event, :fm_note, :fm_instrument and the write routines
# below them.
class TestGenesisZ80StackDepth < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Driver = Runtime::ClockDriver
  Player = Runtime::ClockPlayer
  Score = VBlank::Audio::Score
  FMInstrument = VBlank::Audio::FMInstrument

  WAKES = 50

  # The stack's room: from the end of the instrument copy up to its top.
  FALLS_END = Player::PATCH_BUFFER + Genesis::Z80SongTable::PATCH_BYTES
  ROOM_BYTES = Player::STACK_TOP - FALLS_END

  # The bytes the stack is measured down from the top of: the main loop's own calls (the driver is
  # inside one when the run's frame ends), which the fill leaves alone.
  MAIN_LOOP_BYTES = 8

  # The most bytes of the stack the player's calls use, as measured below (the largest call chain
  # of a tick of a song with squares, falling notes, noise and two FM voices loading instruments,
  # a swelling note and the plain one after it).
  # A change that deepens a call chain beyond it fails here, and a chain deeper than ROOM_BYTES
  # would be in the instrument copy.
  MOST_STACK_BYTES = 20

  # A headless run that fills the stack's room with a pattern while the Z80 is between wakes and
  # before any song plays, and keeps the deepest byte of it a push has changed.
  class StackWatchingRun < Genesis::HeadlessRun
    attr_reader :deepest_changed

    private

    def play_frame
      super
      return unless sound?

      watch_stack
    end

    def pattern_at(address) = ((address * 37) ^ 0x5A) & 0xFF

    def watch_stack
      from = FALLS_END
      to = Player::STACK_TOP - MAIN_LOOP_BYTES
      if @stack_filled
        ram = @core.z80_ram
        changed = (from...to).find { |address| ram.getbyte(address) != pattern_at(address) }
        @deepest_changed = [@deepest_changed, changed].compact.min if changed
      elsif @frames_played >= 2 && z80_log.arrivals.last&.kind == :wake_returns
        (from...to).each { |address| @core.z80_ram_write8(address, pattern_at(address)) }
        @stack_filled = true
      end
    end
  end

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def bell = FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                            { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                            { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                            { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])

  private def organ = FMInstrument.new(algorithm: 7, lfo_speed: 3, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 },
                                                                               { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])

  # Both falls are over before the tempo changes at tick 6, since the player does not make one
  # that runs across a change.
  FALL = { steps: 8, every: 2, after: 3 }.freeze

  # Two FM parts (one changing instrument in the middle of the song), two square parts (one of them
  # falling, one swelling in from nothing), a falling noise hit, a tempo change and a loop.
  private def every_kind_of_part
    Score.new(tempo: [[0, 60], [6, 120]], ticks_per_beat: 24, length: 12, loop_from: 4,
              parts: [Score::Part.new(plays: bell, notes: [note(0, :C4, 3), note(4, :E4, 2, instrument: organ), note(8, :G4, 3, volume: 8)]),
                      Score::Part.new(plays: organ, notes: [note(0, :C3, 6, volume: 8), note(6, :G3, 3, volume: 0), note(9, :A3, 3)]),
                      Score::Part.new(notes: [note(1, :A4, 8, volume: 15, fall: { steps: 8, every: 2, after: 3 })]),
                      Score::Part.new(notes: [note(2, :G4, 3, swell: :fast, volume: 0), note(7, :A4, 1)]),
                      Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5, 6, volume: 15, fall: FALL), note(8, :A5, 1, volume: 9)])])
  end

  private def program
    scores = [every_kind_of_part]
    game = VBlank.game("Z80 STACK", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, scores
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def deepest_stack_bytes
    run = Driver.with_clock_driver_built(plays_songs: true) { StackWatchingRun.new.run(program, frames: 150) }
    run.deepest_changed ? Player::STACK_TOP - run.deepest_changed : 0
  end

  def test_the_song_player_reaches_into_the_stack_no_deeper_than_its_pinned_depth_and_inside_its_room
    used = deepest_stack_bytes

    assert_operator used, :>, MAIN_LOOP_BYTES, "the song's calls reached below the main loop's"
    assert_operator used, :<=, MOST_STACK_BYTES
    assert_operator MOST_STACK_BYTES, :<, ROOM_BYTES
  end
end
