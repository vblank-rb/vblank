# frozen_string_literal: true

# How the emulator the cartridge sound is recorded in turns what the sound chip hands it into the
# samples a test reads: blip_buf (Shay Green, version 1.1.0, carried by mGBA in
# src/third-party/blip_buf and set to 44,100 samples a second by ruby-gba-emulator).
#
# The Advance hands its chip voices to the speaker as a stream of samples at the rate its
# SOUNDBIAS register names, 32,768 a second at power-on (mGBA gba/audio.c, GBAAudioSample). The
# emulator does not hold each sample for a sample of its own: it adds each change in level to the
# output as a band-limited step, a sinc 16 output samples wide cut at 0.9 of half the output rate,
# worked out for the exact moment of the change (blip_add_delta, with the table bl_step, which says
# "Sinc_Generator( 0.9, 0.55, 4.5 )"), and then leaks the sum a 512th of itself each output sample
# (bass_shift 9) so that it settles back to nought.
#
# The desktop build plays a hiss held at those 32,768 a second at its own rate and has no such
# band-limit, so the voice it makes of a hiss differs from the emulator's above about 16 kHz, by an
# amount that depends on the hiss. A test that compares the two plays the desktop build's hiss
# through this first, so the difference it reads is the voice's and not the emulator's.
module EmulatorBlip
  HALF_WIDTH = 8
  PHASES = 32
  # The scale of one step: the 16 numbers of a phase add up to this (blip_buf.c, delta_bits).
  UNIT = 32_768.0
  LEAK = 1.0 / 512

  # blip_buf.c, bl_step: for each of 33 positions of a step between two output samples, the first
  # half of its band-limited shape; the second half is the mirror of the position's opposite.
  STEP = [
    [   43,  -115,   350,  -488,  1136,  -914,  5861, 21022],
    [   44,  -118,   348,  -473,  1076,  -799,  5274, 21001],
    [   45,  -121,   344,  -454,  1011,  -677,  4706, 20936],
    [   46,  -122,   336,  -431,   942,  -549,  4156, 20829],
    [   47,  -123,   327,  -404,   868,  -418,  3629, 20679],
    [   47,  -122,   316,  -375,   792,  -285,  3124, 20488],
    [   47,  -120,   303,  -344,   714,  -151,  2644, 20256],
    [   46,  -117,   289,  -310,   634,   -17,  2188, 19985],
    [   46,  -114,   273,  -275,   553,   117,  1758, 19675],
    [   44,  -108,   255,  -237,   471,   247,  1356, 19327],
    [   43,  -103,   237,  -199,   390,   373,   981, 18944],
    [   42,   -98,   218,  -160,   310,   495,   633, 18527],
    [   40,   -91,   198,  -121,   231,   611,   314, 18078],
    [   38,   -84,   178,   -81,   153,   722,    22, 17599],
    [   36,   -76,   157,   -43,    80,   824,  -241, 17092],
    [   34,   -68,   135,    -3,     8,   919,  -476, 16558],
    [   32,   -61,   115,    34,   -60,  1006,  -683, 16001],
    [   29,   -52,    94,    70,  -123,  1083,  -862, 15422],
    [   27,   -44,    73,   106,  -184,  1152, -1015, 14824],
    [   25,   -36,    53,   139,  -239,  1211, -1142, 14210],
    [   22,   -27,    34,   170,  -290,  1261, -1244, 13582],
    [   20,   -20,    16,   199,  -335,  1301, -1322, 12942],
    [   18,   -12,    -3,   226,  -375,  1331, -1376, 12293],
    [   15,    -4,   -19,   250,  -410,  1351, -1408, 11638],
    [   13,     3,   -35,   272,  -439,  1361, -1419, 10979],
    [   11,     9,   -49,   292,  -464,  1362, -1410, 10319],
    [    9,    16,   -63,   309,  -483,  1354, -1383,  9660],
    [    7,    22,   -75,   322,  -496,  1337, -1339,  9005],
    [    6,    26,   -85,   333,  -504,  1312, -1280,  8355],
    [    4,    31,   -94,   341,  -507,  1278, -1205,  7713],
    [    3,    35,  -102,   347,  -506,  1238, -1119,  7082],
    [    1,    40,  -110,   350,  -499,  1190, -1021,  6464],
    [    0,    43,  -115,   350,  -488,  1136,  -914,  5861],
  ].freeze

  # +held+ is the sound handed over +hand_hz+ times a second, one number each (the value held from
  # one hand-over to the next); the result is the emulator's output at +out_hz+ samples a second.
  def self.output(held, hand_hz:, out_hz:)
    count = (held.size * out_hz.to_f / hand_hz).ceil + (2 * HALF_WIDTH)
    sums = Array.new(count, 0.0)
    scale = out_hz.to_f / hand_hz
    previous = 0.0
    held.each_with_index do |level, at|
      change = level - previous
      previous = level
      next if change.zero?

      add_step(sums, at * scale, change)
    end
    leaked(sums)
  end

  # One change of +delta+ at +moment+, in output samples: blip_add_delta.
  def self.add_step(sums, moment, delta)
    position = moment.floor
    where = (moment - position) * PHASES
    phase = where.floor
    fraction = where - phase
    near = STEP.fetch(phase)
    far = STEP.fetch(phase + 1)
    mirror = STEP.fetch(PHASES - phase)
    mirror_far = STEP.fetch(PHASES - phase - 1)
    HALF_WIDTH.times do |at|
      sums[position + at] += ((near[at] * (1 - fraction)) + (far[at] * fraction)) * delta
      sums[position + HALF_WIDTH + at] += ((mirror[HALF_WIDTH - 1 - at] * (1 - fraction)) +
                                           (mirror_far[HALF_WIDTH - 1 - at] * fraction)) * delta
    end
  end

  # blip_read_samples: the running sum of the steps, a 512th of it let go each sample.
  def self.leaked(sums)
    total = 0.0
    sums.map do |step|
      out = total / UNIT
      total += step
      total -= out * UNIT * LEAK
      out
    end
  end
end
