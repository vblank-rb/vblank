# frozen_string_literal: true

# A song whose parts play FM instruments, on every console with an FM chip: only the Sega Genesis. The
# games and what the interpreter's sound log says of them are here once; test/console/genesis/ plays
# them on each run that plays as the Genesis, and test/lowering/genesis/ reads the chip's registers.
#
# The log names each FM part's voice by a channel: the first FM part is channel 5 and the others follow in
# the order written (IR::Tunes::FM_CHANNEL). A note loads its instrument as [:instrument, channel,
# instrument] before its [:voice ...], when the voice does not hold that instrument already.
module FMPartTests
  FMInstrument = VBlank::Audio::FMInstrument

  private def bell_instrument
    FMInstrument.new(algorithm: 4, feedback: 3, operators: [
                       { multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                       { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                       { multiple: 1, attack: 31, decay: 6, release: 7 },
                       { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }
                     ])
  end

  private def organ_instrument
    FMInstrument.new(algorithm: 7, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 }, { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])
  end

  # A game that plays a song of the parts +parts+ writes, a quarter note being 24 frames.
  private def song_game(&parts)
    b = VBlank::Builder.new
    b.instance_eval do
      enable_sound
      song(:tune) do
        tempo 150
        instance_eval(&parts)
      end
      play_song :tune
      game_loop { nil }
    end
    b.finalize_program
    b.program
  end

  private def log_of(program, frames:) = game_player.run(program, frames: frames).audio

  # The [:instrument ...] entries of a log, as [channel, instrument].
  private def instruments_loaded(log) = log.filter_map { |kind, channel, instrument| [channel, instrument] if kind == :instrument }

  # The [:voice ...] entries of notes that sound, as [channel, pitch].
  private def notes_struck(log) = log.filter_map { |kind, channel, _who, pitch| [channel, pitch] if kind == :voice && pitch.positive? }
end
