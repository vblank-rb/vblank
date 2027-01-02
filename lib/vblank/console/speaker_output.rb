# frozen_string_literal: true

module VBlank
  module Console
    # How a computer's build puts a console's sound on its speaker, where the runtime makes the
    # voices itself (ir/backends/native/runtime/rg_sound.c): +voice_step+ is how far one step of a
    # voice's loudness moves a sample, +recording_step+ how far one step of the mixer's byte does,
    # and +charge_kept+ and +charge_hz+ the capacitor each speaker is heard through, or nil for
    # none.
    #
    # ### The capacitor
    #
    # A Game Boy's chip makes each voice as a level of 0 to 15, all on one side of nought, and a
    # capacitor after the mixer and the main volume pulls each speaker back to the middle: a
    # high-pass filter (Pan Docs, "Audio details"). Each sample that leaves it is the level less the
    # capacitor's charge, and the charge then becomes the level less +charge_kept+ of that
    # difference, +charge_hz+ times a second. Everything the chip plays goes through it, a
    # recording too, since the Color plays one on its wave voice. A console with none here has each
    # voice centred by itself instead.
    SpeakerOutput = Data.define(:voice_step, :recording_step, :charge_kept, :charge_hz) do
      def initialize(voice_step:, recording_step:, charge_kept: nil, charge_hz: nil) = super

      def capacitor? = !charge_kept.nil?

      # The share of the difference kept over one sample of a speaker played at +rate+ a second, in
      # 65536ths, or 0 with no capacitor.
      def charge_kept_at(rate)
        return 0 unless capacitor?

        ((charge_kept.to_f**charge_hz.fdiv(rate)) * 65_536).round
      end
    end

    # Two voices at their loudest swing through half of what a sample holds, and so does the mixer.
    CENTRED_SPEAKER = SpeakerOutput.new(voice_step: 1092, recording_step: 128)

    # The Color's, as the emulator its cartridges are checked in makes it (mGBA 0.10.5,
    # src/gb/audio.c), so a game is as loud here as there:
    #
    # - a step of a voice is 8 (GBAudioSamplePSG), times 8 at the loudest main volume, times
    #   256 * 6 / 128 (GBAudioSample): 768;
    # - a recording is the wave voice at 15 for its highest sample and 0 for its lowest
    #   (GBC::Runtime::Clips), so the 256 steps of a byte cross those fifteen: 45;
    # - the charge keeps FILTER, 65368 of 65536, at each sample the emulator takes, every 32 cycles of a
    #   4,194,304 a second clock (SAMPLE_INTERVAL).
    #
    # Pan Docs gives the Color's own capacitor as quicker, 0.998943 kept a cycle, and the first Game
    # Boy's as 0.999958. The emulator has one figure for both, and it is the one followed here.
    COLOR_SPEAKER = SpeakerOutput.new(voice_step: 768, recording_step: 45, charge_kept: Rational(65_368, 65_536),
                                      charge_hz: 4_194_304 / 32)
  end
end
