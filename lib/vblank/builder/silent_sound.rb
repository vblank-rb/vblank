# frozen_string_literal: true

module VBlank
  class Builder
    # Sound, left out
    #
    # A build with sound left out (the slice `silent`) builds every
    # sound verb as nothing, so a game can be worked on without waiting for its sound. A declaration
    # stores nothing and hands back a stand-in; a play records no statement; a question about sound
    # answers that nothing is playing. No lowering sees a sound node, so none adds its sound
    # runtime, and the interpreter's sound log stays empty.
    #
    # The music's loudness is the exception: `music_volume` is a number the game keeps and reads,
    # as the fades do, so it is kept in a silent build and reads as it does with sound. It is a
    # variable, not a sound node.
    #
    # The Builder extends itself with this module when its options leave sound out, so it answers
    # before the verbs of Sound, Music, SampledAudio and ChipSounds do. A game's own lines that run
    # before they hand data to a verb still run (rendering AdLib to samples is one). A verb that
    # takes data also takes it as a block, which a build with sound runs and a silent build never
    # does.
    #
    # Must answer every public verb of Sound, Music, SampledAudio and ChipSounds, or a silent build
    # makes sound.
    #--
    # The arguments are taken whole and not checked, since nothing is built from them: a game that
    # gives a verb a wrong argument is told so in a build with sound.
    #++
    module SilentSound
      def enable_sound(*, **) = super # :nodoc: refused in a silent build as in any other
      def define_sound(name, *, **) = name
      def beep(*, **) = nil
      def noise(*, **) = nil
      def wave(*, **) = nil
      def stop_wave = nil
      def song(name, *) = name
      def play_song(*, **) = nil
      def stop_music = nil
      def hold_music = nil
      def release_music = nil
      def sound_driver(**) = nil
      def legacy_sound = nil
      def sound_driver_clock(*, **) = nil
      def play_sound_effect(*, **) = nil # :nodoc:
      def play_from_list(*, **) = nil # :nodoc:

      # The music's level is kept as it is with sound, a variable of the game, so a game that
      # reads it (a slider, a wait for a fade) reads what it reads with sound; the fades move it.
      def music_volume(amount = nil) = super

      # The lists keep their keys, so `count`, `number_of` and a name a game gets wrong answer as
      # they do with sound; they play nothing, as the hooks they call record nothing.
      def songs(name, scores = nil, &) = DSL::SongList.new(self, name, silent_keys(scores))
      def sound_effects(name, scores = nil, &) = DSL::SoundEffectList.new(self, name, silent_keys(scores))
      def sample(name, **) = DSL::Silence.new(name)
      def instrument(name, **) = DSL::Silence.new(name)
      def chip_song(name, **) = DSL::Silence.new(name)
      def chip_effect(name, **) = DSL::Silence.new(name)

      # The keys of +scores+ as a list keeps them (a Hash's names, an Array's numbers), or nil for
      # data that only a block makes, which a silent build never runs.
      private def silent_keys(scores)
        case scores
        when Hash then scores.keys
        when Array then (0...scores.size).to_a
        end
      end
    end
  end
end
