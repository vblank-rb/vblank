# frozen_string_literal: true

module VBlank
  class Builder
    # Sound, left out
    #
    # A build with sound left out (the slice `silent`; Cartridge::Options#left_out) builds every
    # sound verb as nothing, so a game can be worked on without waiting for its sound. A declaration
    # stores nothing and hands back a stand-in (DSL::Silence); a play records no statement; a
    # question about sound answers that nothing is playing. No lowering sees a sound node, so none
    # adds its sound runtime, and the interpreter's sound log stays empty.
    #The Builder extends itself with this module when its options leave sound out, so it answers
    #before the verbs of Sound, Music and SampledAudio do. A game's own lines run before they hand
    #data to a verb still run (rendering AdLib to samples is one). A verb that takes data also takes
    # it as a block, which a build with sound runs and a silent build never does.
    #Must have an answer for every public verb of Sound, Music and SampledAudio: a verb missing here
    # would build sound in a silent build, and a test fails for it.
    #--
    # The arguments are taken whole and not checked, since nothing is built from them: a game that
    # gives a verb a wrong argument is told so in a build with sound.
    #++
    module SilentSound
      def enable_sound(**) = nil
      def define_sound(*, **) = nil
      def beep(*, **) = nil
      def noise(*, **) = nil
      def wave(*, **) = nil
      def stop_wave = nil
      def song(*) = nil
      def play_song(*, **) = nil
      def stop_music = nil
      def hold_music = nil
      def release_music = nil
      def sound_driver(**) = nil
      def play_sound_effect(*, **) = nil # :nodoc:
      def play_from_list(*, **) = nil # :nodoc:

      # Nothing is playing, so the music is as loud as nothing is: 0.
      def music_volume(amount = nil) = amount.nil? ? 0 : nil

      def songs(name, _scores = nil) = DSL::Silence.new(name)
      def sound_effects(name, _scores = nil) = DSL::Silence.new(name)
      def sample(name, **) = DSL::Silence.new(name)
      def instrument(name, **) = DSL::Silence.new(name)
      def adlib_song(name, **) = DSL::Silence.new(name)
      def adlib_effect(name, **) = DSL::Silence.new(name)
    end
  end
end
