# frozen_string_literal: true

require "differential"
require "native_comparison"
require "emulator_blip"

# Is the sound the desktop build makes the sound the cartridge makes? For any game:
#
#   include SoundComparison
#   assert_native_sounds_like_the_console(program, frames: 300, buttons: { 3 => [:a], 4 => [:a] })
#
# The console's own voices never pass through memory — its sound chip makes each wave itself — so
# there are no bytes to compare. The answer key is what comes out of the emulator, one voice at a
# time (two voices added together have no one pitch to measure; the emulator can leave voices out of
# its mix, and so can the desktop build). Diagnostics::SoundMatch judges the two recordings: it
# lines them up, then compares where each note starts and ends, its loudness, its pitch over time
# and its tone, in windows of a fixed length. Its header says what each tolerance is and where it
# comes from; nothing here widens one.
#
# What is allowed for here is only what the console's recording has and the desktop build's does
# not, each with whose it is (below the module's constants): the emulator's own filter and
# resampler, and how much louder the desktop plays a full note.
#
# It is deterministic: the emulator and the desktop build each play the same run the same way every
# time, so a comparison that passes once passes always.
#
# It refuses to pass on nothing. Every voice it is asked about has to be heard on the console, and
# has to hold a note long enough for its start to be compared at least once; a run where that never
# happens fails and says so, rather than passing because there was nothing to differ.
module SoundComparison
  include NativeComparison

  Recording = VBlank::Diagnostics::SoundRecording
  CONSOLE_RATE = Recording::CARTRIDGE_RATES.fetch(:gba) # what the emulator hands its sound over at

  # A frame of the console: this many ticks of a clock of 2^CLOCK_BITS a second.
  FRAME_TICKS = 280_896
  CLOCK_BITS = 24

  # The emulator's name for each voice the desktop build makes, and the build's number for it —
  # which is the console's own count of its voices.
  VOICES = Recording::VOICES

  # The voices a comparison listens to when it is not told which.
  SQUARE_VOICES = %i[square1 square2].freeze

  FULL_VOLUME = 15

  # What the console's recording has that the desktop build does not, and the desktop's voice is
  # played through first (through_the_emulators_output), each with whose it is:
  #
  # - The emulator's own high-pass filter, in its resampler: it takes a 512th of what it holds off
  #   each sample it hands over, at 44,100 a second (blip_buf.c, bass_shift), so a note that stops
  #   leaves a tick that dies away in about 12 ms, and a slow hiss comes out as a tick at each of
  #   its steps. The tail of a stopped note in the console's recording is that one filter alone
  #   (one pole of 11.6 ms, measured). The desktop build has none, so its sound is put through
  #   the same filter here (through_the_emulators_output). Pan Docs says the hardware has a
  #   filter of its own too, which this emulator's output for the Advance does not show.
  # - The hand-over of every voice at 32,768 a second: the Advance reads each voice's level at that
  #   rate (mGBA gba/audio.c, GBAAudioSample, which calls GBAudioRun at each sample's moment), so a
  #   wave's edges fall on that grid and its harmonics above 16 kHz fold back down, and blip_buf
  #   (EmulatorBlip) then band-limits each change. The desktop makes a square at its own rate, so it
  #   is read at the same 32,768 a second and put through EmulatorBlip, as the console's is. Without
  #   it the console's square voices read 6 dB lower from 4 kHz than the desktop's, which was once
  #   put down to the resampler and left out of the comparison.
  LOUDNESS_SLACK = 1.5  # steps of FULL_VOLUME
  HELD_LOUDNESS = 3.0   # a voice quieter than this is too quiet to measure the pitch of
  WAVE_SLACK = 0.03     # how much one wave may differ in length from the usual one and be the same note
  SAME_NOTE_SHARE = 0.8 # how many of the waves have to be that length for it to be one note
  HEARD = 0.75          # a voice at least this loud is sounding...
  JUMP_SAMPLES = 6      # as many samples as one edge of the wave is spread over, and one to spare
  # How fast the emulator lets its sound drift back to nought: every sample it hands over has
  # lost one part in this many of where the sound stood (see #without_drift).
  DRIFT_SAMPLES = 512
  # How many frames apart the two may start, either way. The console has a cartridge to start up
  # before the game's first frame, and where a button press sets the sound off, the two can pick
  # the press up a frame or two apart. The whole run is then compared from where each starts.
  MOST_FRAMES_APART = 3

  # A note a voice is holding: its pitch in Hz, and how much of each wave is spent high.
  Note = Data.define(:pitch, :high_share)

  # One voice over a run: which kind of voice it is (:square, :wave or :noise), its samples, how
  # many a second, and how far a square wave jumps on a note at full volume — which is what turns
  # a jump, or a wave's height, into one of the voice's fifteen steps.
  #
  # +kept+ is what has been read off it so far. A comparison asks the same thing of the same
  # frame many times over — each frame's loudness for the frame either side as well, and all of
  # it again for each way of lining the two runs up — and reading it is most of the work.
  Heard = Data.define(:kind, :samples, :rate, :full_jump, :kept) do
    def initialize(kind:, samples:, rate:, full_jump:, kept: {}) = super

    # Which sample frame +index+ starts at. A frame is not a whole number of samples; this is
    # where the desktop build itself cuts them (rg_sound_render_frame), in whole numbers so it
    # never drifts.
    def frame_start(index) = (index * rate * FRAME_TICKS) >> CLOCK_BITS

    # How many whole frames there are.
    def frame_count = (samples.length << CLOCK_BITS) / (rate * FRAME_TICKS)

    # The samples of frames +first+ to +last+, or none where the run does not reach.
    def frames(first, last)
      return [] if first.negative? || last >= frame_count

      samples[frame_start(first)...frame_start(last + 1)]
    end

    # How far the wave jumps in a frame: the biggest change over a few samples, which is one
    # edge of the wave from low to high or back.
    #
    # Not the highest sample less the lowest, which is what it looks like it should be. As a note
    # starts the emulator's filter pushes the whole wave to one side and lets it drift back over
    # the next frame or so, and the highest and lowest samples of that frame are then further
    # apart than the wave is tall. An edge is over in a few samples, in which the drift has gone
    # nowhere.
    def jump(index) = frames(index, index).each_cons(JUMP_SAMPLES).map { |few| (few.last - few.first).abs }.max || 0

    # How tall the wave voice's wave stands in a frame: from its lowest sample to its highest.
    #
    # That is the very thing #jump says not to trust, and it can be trusted here only because the
    # emulator's drift has been taken back out of the wave voice's samples first
    # (SoundComparison#without_drift). A frame holds a whole wave of any note from 60 Hz up, which
    # is every note with a name; one lower than that reads shorter than it is.
    def height(index) = frames(index, index).minmax.then { |low, high| low ? high - low : 0 }

    # How loud the voice is in a frame, in its own steps: 0 is silent, 15 its loudest.
    def loudness(index)
      kept[[:loudness, index]] ||= (kind == :wave ? height(index) : jump(index)) * FULL_VOLUME.to_f / full_jump
    end

    # The first frame the voice is heard in, or nil for a voice that is never heard.
    def first_heard = (0...frame_count).find { |index| loudness(index) >= HEARD }

    # The note the voice holds through frame +index+ and the one either side, or nil when it is
    # too quiet there or is not one note throughout.
    #
    # The pitch is read from how far apart the wave's rises are, each placed between the two
    # samples it falls between — not from how many rises there are, which can only be a whole
    # number and so only says the pitch to the nearest sixty Hz or so. It is one note when nearly
    # every wave is the length of the middle one: a voice told to sound its note again (the
    # music turned down) starts the wave over, which leaves one wave short, and that is still the
    # same note.
    #
    # +every_wave+ asks for more: every wave that length, with none starting over, and the frames
    # as loud as each other. That is what says a note is being held and nothing at all is
    # happening to it, which is when another player of the same game has to be holding it too.
    # (The loudness matters to the reading itself: where a loud note gives way to a quiet one,
    # the quiet one never reaches the middle of the loud one's wave, and its rises go unseen.)
    def held_note(index, every_wave: false)
      kept.fetch([:note, index, every_wave]) { |asked| kept[asked] = note_read_at(index, every_wave) }
    end

    def note_read_at(index, every_wave)
      return nil unless [index - 1, index, index + 1].all? { |near| loudness(near) >= HELD_LOUDNESS }
      return nil if every_wave && [index - 1, index + 1].any? { |near| (loudness(near) - loudness(index)).abs > LOUDNESS_SLACK }

      part = frames(index - 1, index + 1)
      middle = (part.max + part.min) / 2.0
      rises = (0...(part.length - 1)).filter_map do |at|
        at + ((middle - part[at]) / (part[at + 1] - part[at])) if part[at] < middle && part[at + 1] >= middle
      end
      waves = rises.each_cons(2).map { |from, to| to - from }
      return nil if waves.length < 2

      usual = waves.sort[waves.length / 2]
      alike = waves.select { |wave| (wave - usual).abs <= usual * WAVE_SLACK }
      return nil if alike.length < waves.length * (every_wave ? 1 : SAME_NOTE_SHARE)

      whole_waves = part[rises.first.ceil...rises.last.ceil]
      Note.new(pitch: rate * alike.length / alike.sum, high_share: whole_waves.count { |sample| sample >= middle }.to_f / whole_waves.length)
    end

    # How long the voice stays one way before each of its first +count+ changes, counted from
    # the first: the run of steps it is high for, then low, then high. A step is +step_seconds+
    # long, so this is the pattern of a hiss itself, for one slow enough that every step shows.
    # The first change is the voice starting up out of silence, a quarter of the way across what
    # the voice swings (so a hiss that begins high is seen to begin).
    def runs(step_seconds, count)
      edges = []
      at = 0
      while at < samples.length - JUMP_SAMPLES && edges.length <= count
        if (samples[at + JUMP_SAMPLES - 1] - samples[at]).abs > full_jump / 4
          edges << at
          at += JUMP_SAMPLES
        else
          at += 1
        end
      end
      edges.each_cons(2).map { |from, to| ((to - from) / (rate * step_seconds)).round }
    end
  end

  # The desktop build's sound matches the console's, voice by voice, over +frames+ frames of
  # +program+ (Diagnostics::SoundMatch says what matching is). +buttons+ maps a frame (from 1) to
  # the buttons held in it; the console starts a frame or two apart from the desktop build, so hold
  # a button for a few frames rather than one. +voices+ is the two square voices unless it is said,
  # and every one of them has to be heard on the console: name the voices the run uses, and leave
  # out one it never does. +side+ is the speaker both are heard from, the left unless it says the
  # right.
  #
  # +dac_pop+ lists the frames of the desktop build's run at which a voice's DAC is switched off
  # after its volume ran down to 0, which pops on the console: a DAC at volume 0 holds the output
  # at the top of its range, and switched off it falls to the middle (Pan Docs, "Audio details":
  # "digital 0 maps to analog 1", and a DAC that is disabled "fades to an analog value of 0"; "All
  # of these actions cause a change in DC offset ... but still creates a pop"). The desktop build
  # holds a silent voice at nought and has no pop, so SoundMatch leaves out a click within one
  # window of each of those moments (+pops+). It is a gap in the desktop build, tracked as its own
  # work, and a run that names no frame hears every pop.
  #
  # For the same reason a button reaches the two on different passes of the game, which matters
  # where the game is racing something of its own; "The console starts its game a frame or two
  # after the desktop build" in .claude/testing/native-sound.md says how to hold one so it does not.
  def assert_native_sounds_like_the_console(program, frames:, buttons: {}, voices: SQUARE_VOICES, side: :left, dac_pop: [])
    gain = native_gain_db(program)
    voices.each do |voice|
      console = console_voice(program, voice, frames: frames + MOST_FRAMES_APART, buttons: buttons, side: side)
      native = through_the_emulators_output(native_voice(program, voice, frames: frames, buttons: buttons, side: side),
                                            hand_hz: program.described_console.voice_output_hz)
      match = VBlank::Diagnostics::SoundMatch.compare(console, native, gain_db: gain, hiss: voice == :noise,
                                                      pops: dac_pop.map { |frame| frame * FRAME_TICKS.fdiv(1 << CLOCK_BITS) })

      flunk "the console never plays #{voice} in this run, so there is nothing to compare it with" if match.notes.zero?
      assert_predicate match, :match?, "the desktop build's #{voice} does not sound like the console's: #{match.report}"
    end
  end

  # One voice of the cartridge's sound in the emulator, with the other voices left out of the mix,
  # from the speaker on +side+.
  def console_voice(program, voice, frames:, buttons: {}, side: :left)
    samples = console_samples(program, frames: frames, buttons: buttons, only: voice, side: side)
    Heard.new(kind: kind_of(voice), samples: voice == :wave ? without_drift(samples) : samples,
              rate: CONSOLE_RATE, full_jump: full_jump(:console, program))
  end

  # The emulator's samples with its drift taken back out: the sound as the voice made it, before
  # the emulator's filter.
  #
  # The filter is there to do what a real speaker's wiring does. A voice's sound is all on one
  # side of nought, and the filter lets the whole of it sink back towards nought, a five-hundred-
  # and-twelfth of the way each sample. So a note that starts or stops drags the next frame or two
  # with it. A square wave and a hiss are read from their edges, which are over before the drift
  # has gone anywhere, and are left as they come. The wave voice has no edge: its loudness is how
  # tall its wave stands and its tone how much of the wave lies above its middle, and both are
  # moved by a wave that is sinking as it is measured. What the filter took away, sample by
  # sample, is put back: each sample gets back that share of everything handed over before it.
  def without_drift(samples)
    handed_over = 0
    samples.map do |sample|
      restored = sample + (handed_over / DRIFT_SAMPLES.to_f)
      handed_over += sample
      restored
    end
  end

  # The same voice of the desktop build's sound.
  def native_voice(program, voice, frames:, buttons: {}, side: :left)
    Heard.new(kind: kind_of(voice), samples: native_samples(program, frames: frames, buttons: buttons, only: voice,
                                                                     side: side),
              rate: Native::HeadlessRun::SOUND_RATE, full_jump: full_jump(:native, program))
  end

  private

  # Which kind of voice a name is: both square voices are one kind.
  def kind_of(voice) = SQUARE_VOICES.include?(voice) ? :square : voice

  # The cartridge's sound in the emulator: its left speaker unless +side+ says the right, every
  # voice or +only+ one. Asked of the emulator directly, because here it is the answer key and not
  # the thing under test (`require_emulator!` skips on a native run, for a test that is about the
  # cartridge).
  def console_samples(program, frames:, buttons: {}, only: nil, side: :left)
    Recording.of(program, on: :cartridge, frames: frames, buttons: buttons, only: only, side: side).samples
  end

  def native_samples(program, frames:, buttons: {}, only: nil, side: :left)
    desktop_samples(program, frames: frames, buttons: buttons, only: only, side: side,
                             first_tick: console_sequencer_first_tick(program, frames: frames, buttons: buttons))
  end

  def desktop_samples(program, frames:, buttons:, only:, side:, first_tick:)
    Recording.of(program, on: :native, frames: frames, buttons: buttons, only: only, side: side,
                         sequencer_first_tick: first_tick).samples
  end

  # Where the console's volume sequencer first ticks against the notes of a run of +program+, in
  # the desktop build's samples, so the desktop run is handed it and the two are compared at the
  # same beat. A console whose phase is not read (the Super Nintendo, the Genesis, the
  # PlayStation) plays at the default.
  #
  # ### Counted from the first note
  #
  # What a player hears is where the sequencer's ticks fall against the notes. SoundPhase.of gives
  # the tick against the game's first pass, which is how long the cartridge took to turn its sound
  # on, and a note does not fall the same way against that pass on both. So the tick is moved on by
  # how much later the desktop's first note falls than the cartridge's, each read from its own
  # run: the cartridge's from the register write that strikes it, the desktop's from the first
  # sample of that voice. It is read, never fitted to what the recordings sound like.
  #
  # One sequencer steps every voice, on the console and on the desktop, so there is one move for
  # the whole run: every voice is held to the beat of the first note of the first voice that
  # sounds, and a later note a sequencer step out against it still fails.
  #
  # A note's own start is compared apart from this (Diagnostics::SoundMatch), so a desktop note
  # that is late is still late, though its envelope goes with it.
  def console_sequencer_first_tick(program, frames:, buttons:)
    rate = Native::HeadlessRun::SOUND_RATE
    tick = VBlank::Diagnostics::SoundPhase.of(program, sample_rate: rate)
    first = VBlank::Diagnostics::SoundPhase.first_note(program, frames: frames + MOST_FRAMES_APART, sample_rate: rate,
                                                                buttons: buttons)
    return tick unless first

    onset = desktop_samples(program, frames: frames, buttons: buttons, only: first.voice, side: :left, first_tick: nil)
              .index { |sample| !sample.zero? }
    return tick unless onset

    period = VBlank::Diagnostics::SoundPhase.period_samples(program, sample_rate: rate)
    moved = (tick + onset - first.samples) % period
    moved.zero? ? period : moved
  end

  # A square note held at full volume, as +console_name+ plays it. Build it before asking for a
  # number kept by store_if_absent: a build calls store_if_absent itself, which cannot be nested.
  def full_note_as(console_name)
    program = program_of do
      song(:full) { volume FULL_VOLUME; note :A4, :whole }
      play_song :full
      game_loop {}
    end
    program.tap { |full| full.console = console_name }
  end

  # How far the wave jumps on a square note at full volume, on the console or the desktop build:
  # found by playing one, once, and kept. Each has its own, since how loud "full" comes out is a
  # setting of whatever plays it and not something the two have to agree on. Every voice is
  # measured in it: the console mixes its four voices on one scale, and so does the desktop build.
  # It is played as +compared+'s console, since each console has a scale of its own.
  def full_jump(side, compared)
    program = full_note_as(compared.described_console.name)
    Ractor.store_if_absent(:"sound_comparison_full_jump_#{side}_#{compared.described_console.name}") do
      samples = side == :console ? console_samples(program, frames: 30) : native_samples(program, frames: 30)
      voice = Heard.new(kind: :square, samples: samples, rate: side == :console ? CONSOLE_RATE : Native::HeadlessRun::SOUND_RATE,
                        full_jump: 1)
      jumps = (0...voice.frame_count).map { |index| voice.jump(index) }.select(&:positive?)
      jumps.sort[jumps.length / 2] # the middle one of the frames it sounds in
    end
  end

  # The desktop build's voice as the emulator hands it over. The emulator's output is not the
  # chip's: it drifts back to nought through a high-pass filter, and, since the Advance hands over
  # each voice +hand_hz+ times a second, it also band-limits each change of level
  # (EmulatorBlip, which says how). The desktop build has neither, so the comparison plays its voice
  # through them. +hand_hz+ is how many times a second the console hands over each voice
  # (Console::Description#voice_output_hz); it is left out only for a voice that is not read at one.
  def through_the_emulators_output(heard, hand_hz: nil)
    return through_the_high_pass(heard) unless hand_hz

    held = (1..(heard.samples.size * hand_hz / heard.rate)).map do |hand_over|
      heard.samples.fetch([((hand_over * heard.rate) / hand_hz.to_f).ceil - 1, heard.samples.size - 1].min)
    end
    heard.with(samples: EmulatorBlip.output(held, hand_hz: hand_hz, out_hz: CONSOLE_RATE), rate: CONSOLE_RATE)
  end

  # Through the high-pass filter of the emulator's resampler, which takes a 512th of what it holds
  # off each sample at 44,100 a second (blip_buf.c, bass_shift; ruby-gba-emulator's output rate). A
  # one-pole filter: the sound less a level that moves toward it by a share of the gap each sample,
  # the share worked out for the rate of the samples.
  def through_the_high_pass(heard)
    share = 1 - ((1 - (1 / 512.0))**(CONSOLE_RATE.to_f / heard.rate))
    level = 0.0
    samples = heard.samples.map do |sample|
      out = sample - level
      level += share * (sample - level)
      out
    end
    heard.with(samples: samples)
  end

  # How much louder the desktop build plays a full note than the console, in decibels: found by
  # playing one, once, on each and kept. How loud "full" comes out is a setting of whatever plays
  # it and not something the two have to agree on, so the comparison allows for the one difference
  # measured (SoundMatch.compare, +gain_db+). Every voice is read by it: the console mixes its four
  # voices on one scale, and so does the desktop build. It is played as +compared+'s console: the
  # desktop plays the Color as loud as its cartridge, and the Advance louder
  # (Console::SpeakerOutput).
  def native_gain_db(compared)
    program = full_note_as(compared.described_console.name)
    Ractor.store_if_absent(:"sound_comparison_native_gain_db_#{compared.described_console.name}") do
      levels = [[:console, CONSOLE_RATE], [:native, Native::HeadlessRun::SOUND_RATE]].map do |side, rate|
        samples = side == :console ? console_samples(program, frames: 30) : native_samples(program, frames: 30)
        VBlank::Diagnostics::SoundMatch.loudness_db(Heard.new(kind: :square, samples: samples, rate: rate, full_jump: 1),
                                                    from: 0.2, to: 0.45)
      end
      levels[1] - levels[0]
    end
  end
end
