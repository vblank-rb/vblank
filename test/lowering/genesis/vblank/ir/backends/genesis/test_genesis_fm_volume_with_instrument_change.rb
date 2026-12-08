# frozen_string_literal: true

require "test_helper"
require "fm_part_tests"

# A song part that plays an FM instrument and names another for some of its notes, in a game that sets the music volume.
# The volume's attenuation must reach the operators of the instrument the note plays, both as the note starts and as the
# volume moves while it holds: a part that plays the second instrument all along is the answer key for what the
# operators' levels hold, and the checked run holds the registers to the interpreter's log after every pass.
class TestGenesisFMVolumeWithInstrumentChange < Minitest::Test
  include FMPartTests

  Genesis = VBlank::IR::Backends::Genesis
  ChipWrites = Genesis::ChipWrites

  # A game whose part +plays+ an instrument and whose notes +name+ (or not) another; the music volume goes to +volume+ on pass +at+.
  private def game(plays, instruments, volume:, at:)
    b = VBlank::Builder.new
    b.instance_eval do
      enable_sound
      song(:tune) do
        voice(:lead, plays: plays) do |v|
          instruments.each_with_index { |instrument, n| v.note [:C4, :E4, :G4][n], :quarter, instrument: instrument }
        end
      end
      play_song :tune
      pass = var :pass, 0
      game_loop do
        pass += 1
        music_volume volume if pass == at
      end
    end
    b.finalize_program
    b.program.tap { |program| program.console = :genesis }
  end

  private def run_of(program, frames) = Genesis::CheckedRun.new.run(program, frames: frames)

  # The four operators' level registers of the first FM voice, after the last pass.
  private def levels(run)
    registers = run.chip_reads.last.last.last
    ChipWrites::OPERATOR_PLACES.map { |place| registers.getbyte(ChipWrites.fm_register(ChipWrites::OPERATOR_LEVEL, 0, place)) }
  end

  def test_a_note_struck_after_an_instrument_change_is_heard_at_the_music_volume_for_its_own_instrument
    bell = bell_instrument
    organ = organ_instrument
    changed = run_of(game(bell, [nil, organ, organ], volume: 40, at: 1), 40)
    answer = run_of(game(organ, [nil, nil, nil], volume: 40, at: 1), 40)

    assert_equal levels(answer), levels(changed)
  end

  def test_a_music_volume_that_moves_while_a_note_of_another_instrument_holds_reaches_that_instruments_operators
    bell = bell_instrument
    organ = organ_instrument
    changed = run_of(game(bell, [nil, organ, organ], volume: 30, at: 30), 44)
    answer = run_of(game(organ, [nil, nil, nil], volume: 30, at: 30), 44)

    assert_equal levels(answer), levels(changed)
  end

  def test_the_part_that_goes_back_to_its_own_instrument_is_still_at_the_music_volume
    bell = bell_instrument
    organ = organ_instrument
    changed = run_of(game(bell, [organ, nil, nil], volume: 30, at: 30), 40)
    answer = run_of(game(bell, [nil, nil, nil], volume: 30, at: 30), 40)

    assert_equal levels(answer), levels(changed)
  end
end
